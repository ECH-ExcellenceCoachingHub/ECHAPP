/**
 * Per-course school billing: prices and the course catalog a school picks from.
 *
 * The price of a course for a school is School.coursePrices[courseId] when ECH
 * set one, else School.pricePerCoursePerTerm. Course list prices are never used.
 * The price is PER STUDENT for the term: the school chooses how many students
 * get the courses (the term's places, billing.studentsPaid) and pays
 * price × students for each course. Terms paid before this (courses without
 * perStudent, no places) keep one flat price per course.
 * Only courses ECH marked for schools (Course.schoolAccess.enabled, published)
 * can be bought.
 */
const mongoose = require('mongoose');
const Course = require('../../models/Course');
const Classroom = require('../../models/Classroom');
const ClassSubject = require('../../models/ClassSubject');
const SchoolTerm = require('../../models/SchoolTerm');
const { termModel, trialOf } = require('./subscription.service');

class BillingError extends Error {
  constructor(message, status = 400, extra = {}) {
    super(message);
    this.status = status;
    this.extra = extra;
    this.expose = true;
  }
}

const idStr = (v) => String(v?._id || v || '');
const MAX_COURSES = 200;

/** Price of one course for one term at this school: { price, custom }. */
function coursePrice(school, courseId) {
  const o = (school?.coursePrices || []).find((p) => idStr(p.courseId) === idStr(courseId));
  if (o) return { price: o.price, custom: true };
  return { price: school?.pricePerCoursePerTerm || 0, custom: false };
}

/** Unique valid ids, or a readable error. */
function cleanCourseIds(list, { max = MAX_COURSES } = {}) {
  if (!Array.isArray(list)) throw new BillingError('Choose the courses.');
  const ids = [...new Set(list.map(idStr).filter(Boolean))];
  if (ids.some((id) => !mongoose.isValidObjectId(id))) throw new BillingError('One of the chosen courses was not found.', 404);
  if (ids.length > max) throw new BillingError(`Choose at most ${max} courses at a time.`);
  return ids;
}

/** Loads the chosen courses; each must be published and offered to schools. */
async function loadOfferedCourses(ids) {
  if (!ids.length) return [];
  const courses = await Course.find({ _id: { $in: ids } }).select('title isPublished schoolAccess').lean();
  const byId = new Map(courses.map((c) => [idStr(c._id), c]));
  const missing = ids.filter((id) => !byId.has(id));
  if (missing.length) throw new BillingError('One of the chosen courses no longer exists.', 404);
  const notOffered = ids.map((id) => byId.get(id)).filter((c) => !c.schoolAccess?.enabled || c.isPublished === false);
  if (notOffered.length) {
    throw new BillingError(`Not offered to schools: ${notOffered.map((c) => c.title).join(', ')}.`, 400, { code: 'COURSE_NOT_OFFERED' });
  }
  return ids.map((id) => byId.get(id));
}

/** Levels the school teaches: its active classes, else its profile levels. */
async function schoolLevels(school) {
  const fromClasses = await Classroom.find({ schoolId: school._id, isActive: true }).distinct('level');
  const all = fromClasses.length ? fromClasses : (school.levels || []);
  return [...new Set(all.map((l) => String(l).toUpperCase()))];
}

/** Courses of the most recent per-course term paid before `term` (for "same as last term"). */
async function previousTermCourseIds(school, term) {
  const before = term ? { startDate: { $lt: term.startDate } } : {};
  const prev = await SchoolTerm.findOne({
    schoolId: school._id,
    ...before,
    'billing.model': 'per_course',
    'billing.status': { $in: ['paid', 'waived'] },
    'billing.courses.0': { $exists: true },
    ...(term ? { _id: { $ne: term._id } } : {}),
  }).sort({ startDate: -1 }).lean();
  if (prev) return { ids: prev.billing.courses.map((c) => idStr(c.courseId)), from: `${prev.academicYear} Term ${prev.term}` };
  const trial = trialOf(school);
  if (trial.courseIds.length) return { ids: trial.courseIds, from: 'trial' };
  return { ids: [], from: null };
}

/**
 * Everything the school admin's course picker needs for one term (or for the
 * trial when term is null).
 */
async function courseOptions(school, term = null) {
  const [courses, levels, syllabusIds, previous] = await Promise.all([
    Course.find({ 'schoolAccess.enabled': true, isPublished: { $ne: false } })
      .select('title description thumbnail schoolAccess').sort({ title: 1 }).limit(500).lean(),
    schoolLevels(school),
    ClassSubject.find({ schoolId: school._id, isActive: true, courseId: { $ne: null } }).distinct('courseId'),
    previousTermCourseIds(school, term),
  ]);
  const syllabus = new Set(syllabusIds.map(idStr));
  const paid = new Map((term?.billing?.courses || []).map((c) => [idStr(c.courseId), c]));
  const offered = new Set(courses.map((c) => idStr(c._id)));
  const trial = trialOf(school);

  const items = courses.map((c) => {
    const id = idStr(c._id);
    const lv = (c.schoolAccess?.levels || []).map((l) => String(l).toUpperCase());
    const { price, custom } = coursePrice(school, id);
    const p = paid.get(id);
    return {
      id,
      title: c.title,
      description: c.description ? String(c.description).slice(0, 200) : '',
      thumbnail: c.thumbnail || null,
      subject: c.schoolAccess?.subject || '',
      levels: lv,
      price,
      customPrice: custom,
      fitsSchool: !levels.length || lv.some((l) => levels.includes(l)),
      inSyllabus: syllabus.has(id),
      paid: !!p,
      paidPrice: p ? p.price : null,
      paidPerStudent: p ? !!p.perStudent : null,
      inTrial: trial.courseIds.includes(id),
    };
  });
  // Fitting courses first, then the rest; alphabetical inside each group.
  items.sort((a, b) => (Number(b.fitsSchool) - Number(a.fitsSchool)) || a.title.localeCompare(b.title));

  const User = require('../../models/User');
  const studentCount = await User.countDocuments({ schoolId: school._id, role: 'student', isActive: true });
  return {
    pricePerCourse: school.pricePerCoursePerTerm || 0,
    // Prices are per student for the term (× the students chosen).
    perStudent: !isFlatTerm(term),
    studentsPaid: term ? termPlaces(term) : 0,
    studentCount,
    currency: school.currency || 'RWF',
    schoolLevels: levels,
    courses: items,
    paidCourseIds: [...paid.keys()],
    // Paid on the term but no longer offered (kept; shown read-only).
    paidNotOffered: [...paid.values()].filter((c) => !offered.has(idStr(c.courseId))).map((c) => ({ id: idStr(c.courseId), title: c.title, price: c.price })),
    previous: { courseIds: previous.ids.filter((id) => offered.has(id) && !paid.has(id)), from: previous.from },
    // Syllabus courses the school still has to choose (ticked in advance by the app).
    suggestedCourseIds: items.filter((i) => i.inSyllabus && !i.paid).map((i) => i.id),
  };
}

/** Places (students) already paid for on a per-course term; 0 = none yet. */
function termPlaces(term) {
  return ['paid', 'waived'].includes(term?.billing?.status) ? (term.billing.studentsPaid || 0) : 0;
}

/** A per-course term paid with one flat price per course (before per-student pricing). */
function isFlatTerm(term) {
  const courses = term?.billing?.courses || [];
  return ['paid', 'waived'].includes(term?.billing?.status) && courses.length > 0 && !(term.billing.studentsPaid > 0);
}

/**
 * Price list for buying `courseIds` on `term` for `students` students:
 *   new courses        — price per student × students
 *   more students      — when students > the places already paid: each course
 *                        already on the term, price per student × the extra students
 * Places can only go up during a term. Rejects courses already paid and
 * courses without a price. Returns { lines, amount, students }.
 */
async function quoteCourses(school, term, courseIds, students) {
  const ids = cleanCourseIds(courseIds || []);
  const paid = new Set((term.billing?.courses || []).map((c) => idStr(c.courseId)));
  const already = ids.filter((id) => paid.has(id));
  const courses = await loadOfferedCourses(ids);
  if (already.length) {
    const names = courses.filter((c) => already.includes(idStr(c._id))).map((c) => c.title);
    throw new BillingError(`Already paid for this term: ${names.join(', ')}.`, 409, { code: 'ALREADY_PAID', courseIds: already });
  }
  const checkPrices = (lines) => {
    const noPrice = lines.filter((l) => !(l.price > 0));
    if (noPrice.length) {
      throw new BillingError('ECH has not set a price for your school yet. Please contact ECH.', 400, { code: 'NO_PRICE', courseIds: noPrice.map((l) => idStr(l.courseId)) });
    }
  };

  // Older term paid one flat price per course: more courses at the flat price.
  if (isFlatTerm(term)) {
    if (!ids.length) throw new BillingError('Choose at least one course.');
    const lines = courses.map((c) => ({ courseId: c._id, title: c.title, price: coursePrice(school, c._id).price }));
    checkPrices(lines);
    return { lines, amount: lines.reduce((n, l) => n + l.price, 0), students: 0 };
  }

  if (students === undefined || students === null || students === '') {
    // An app from before per-student pricing sends only the courses.
    throw new BillingError('Courses are now paid per student. Please update the ECH app to choose how many students get the courses.', 426, { code: 'APP_UPDATE_REQUIRED' });
  }
  const n = parseInt(students, 10);
  if (!(n >= 1 && n <= 100000)) throw new BillingError('Enter how many students will get the courses (at least 1).', 400, { code: 'STUDENTS_REQUIRED' });
  const places = termPlaces(term);
  if (n < places) {
    throw new BillingError(`You already paid for ${places} students this term. You can add students, not remove them.`, 400, { code: 'FEWER_STUDENTS', places });
  }
  const extra = places > 0 ? n - places : 0;
  if (!ids.length && extra <= 0) throw new BillingError(places > 0 ? 'Choose more courses or more students.' : 'Choose at least one course.');

  const lines = courses.map((c) => {
    const unitPrice = coursePrice(school, c._id).price;
    return { courseId: c._id, title: c.title, unitPrice, students: n, price: unitPrice * n };
  });
  checkPrices(lines);
  if (extra > 0) {
    for (const c of term.billing?.courses || []) {
      if (!c.perStudent || !(c.price > 0)) continue; // waived / flat courses: nothing to add
      lines.push({ courseId: c.courseId, title: c.title, unitPrice: c.price, students: extra, price: c.price * extra, extraPlaces: true });
    }
  }
  return { lines, amount: lines.reduce((sum, l) => sum + l.price, 0), students: n };
}

/** Is this term billed per course? */
const isPerCourse = (term) => termModel(term) === 'per_course';

module.exports = {
  BillingError,
  coursePrice,
  cleanCourseIds,
  loadOfferedCourses,
  schoolLevels,
  courseOptions,
  quoteCourses,
  termPlaces,
  isFlatTerm,
  previousTermCourseIds,
  isPerCourse,
};
