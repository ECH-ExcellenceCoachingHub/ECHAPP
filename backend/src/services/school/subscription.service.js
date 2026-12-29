/**
 * School subscription and school course access.
 *
 * Two billing models (School.billingModel, SchoolTerm.billing.model):
 *   per_course  — the school picks courses (from those ECH marked for schools)
 *                 and pays a price per course per term. Students get the paid
 *                 courses that fit their class; teachers get every paid course.
 *   per_student — legacy: the school pays student places per term and students
 *                 get every course marked for their class level + syllabus.
 *
 * Status:
 *   active  — a paid (or waived) term covers today
 *   grace   — the last paid term ended less than school.graceDays ago,
 *             or the next term is already paid (holidays between terms)
 *   trial   — nothing paid yet. per_student: up to trialStudentLimit students,
 *             no courses. per_course: the trial courses while the trial lasts.
 *   expired — paid before, but the grace period is over
 *   inactive — the school was deactivated or deleted by ECH
 *
 * Every "may this school member open this course?" question goes through
 * schoolCourseScope() so the answer is the same on every screen.
 */
const mongoose = require('mongoose');
const School = require('../../models/School');
const SchoolTerm = require('../../models/SchoolTerm');
const User = require('../../models/User');

const DAY = 24 * 3600 * 1000;
const PAID = ['paid', 'waived'];

const idStr = (v) => String(v?._id || v || '');

/** Billing model of the school for NEW terms. */
function billingModelOf(school) {
  if (school?.billingModel) return school.billingModel;
  return school?.pricePerStudentPerTerm > 0 ? 'per_student' : 'per_course';
}

/** Billing model of one term (terms from before per-course billing are per_student). */
function termModel(term) {
  return term?.billing?.model || 'per_student';
}

/** The per-course trial of a school: { active, startsAt, endsAt, courseLimit, courseIds }. */
function trialOf(school, now = new Date()) {
  const t = school?.trial || {};
  const startsAt = t.startsAt || school?.createdAt || null;
  const days = t.days ?? 30;
  const endsAt = startsAt ? new Date(new Date(startsAt).getTime() + days * DAY) : null;
  const courseLimit = t.courseLimit ?? 2;
  return {
    startsAt,
    endsAt,
    days,
    courseLimit,
    courseIds: (t.courseIds || []).map(idStr),
    active: billingModelOf(school) === 'per_course' && courseLimit > 0 && !!endsAt && now < endsAt,
  };
}

/** A school document, or loads it from an id (an ObjectId also has `_id`, so check for a real document). */
async function loadSchool(schoolOrId) {
  if (!schoolOrId) return null;
  const isDoc = typeof schoolOrId === 'object' && !(schoolOrId instanceof mongoose.Types.ObjectId) && schoolOrId._id && 'name' in schoolOrId;
  return isDoc ? schoolOrId : School.findById(schoolOrId).lean();
}

async function subscriptionStatus(schoolOrId, now = new Date()) {
  const school = await loadSchool(schoolOrId);
  if (!school) return { status: 'inactive', hasAccess: false, studentLimit: 0, billingModel: 'per_course' };

  const terms = await SchoolTerm.find({ schoolId: school._id }).sort({ startDate: 1 }).lean();
  const currentTerm = terms.find((t) => t.startDate <= now && now <= t.endDate) || null;
  const paidTerms = terms.filter((t) => PAID.includes(t.billing?.status));
  const paidNow = paidTerms.find((t) => t.startDate <= now && now <= t.endDate) || null;
  const lastPaidEnded = paidTerms.filter((t) => t.endDate < now).pop() || null;
  const nextPaid = paidTerms.find((t) => t.startDate > now) || null;
  const graceMs = (school.graceDays ?? 21) * DAY;
  const model = billingModelOf(school);

  let status;
  let coveringTerm = null;
  if (school.isActive === false || school.deletedAt) status = 'inactive';
  else if (paidNow) { status = 'active'; coveringTerm = paidNow; }
  else if (lastPaidEnded && (now - lastPaidEnded.endDate <= graceMs || nextPaid)) { status = 'grace'; coveringTerm = lastPaidEnded; }
  else if (nextPaid && !lastPaidEnded) { status = 'grace'; coveringTerm = nextPaid; }
  else if (paidTerms.length === 0) status = 'trial';
  else status = 'expired';

  // Student limit: null = no limit.
  //   per-student terms: the places paid (trial: trialStudentLimit)
  //   per-course: no limit unless ECH set School.maxStudents
  let studentLimit;
  if (status === 'inactive') studentLimit = 0;
  else if (coveringTerm && termModel(coveringTerm) === 'per_student') studentLimit = coveringTerm.billing.studentsPaid || 0;
  else if (!coveringTerm && model === 'per_student') studentLimit = status === 'trial' ? (school.trialStudentLimit ?? 30) : 0;
  else if (coveringTerm && coveringTerm.billing?.studentsPaid > 0) studentLimit = coveringTerm.billing.studentsPaid; // per-course, priced per student
  else studentLimit = school.maxStudents > 0 ? school.maxStudents : null;

  let graceEndsAt = null;
  if (status === 'grace' && coveringTerm && coveringTerm.endDate < now) {
    graceEndsAt = new Date(coveringTerm.endDate.getTime() + graceMs);
  }

  const trial = trialOf(school, now);

  return {
    status,
    hasAccess: status === 'active' || status === 'grace',
    billingModel: model,
    studentLimit,
    currentTerm,
    coveringTerm,
    nextPaidTerm: nextPaid,
    graceEndsAt,
    trial: status === 'trial' ? trial : { ...trial, active: false },
    daysLeft: coveringTerm && coveringTerm.endDate >= now
      ? Math.ceil((coveringTerm.endDate - now) / DAY)
      : graceEndsAt ? Math.max(0, Math.ceil((graceEndsAt - now) / DAY)) : 0,
  };
}

/**
 * Which courses the school's members may open right now:
 *   { scope: 'all' }            legacy per-student term (or a waived per-course term with no course list)
 *   { scope: 'list', ids:Set }  per-course: the paid courses of the covering term, or the trial courses
 *   { scope: 'none' }           nothing
 */
async function schoolCourseScope(schoolOrId, now = new Date()) {
  const sub = await subscriptionStatus(schoolOrId, now);
  const none = { scope: 'none', ids: new Set(), sub };
  if (sub.status === 'inactive') return none;
  const t = sub.coveringTerm;
  if (sub.hasAccess && t) {
    if (termModel(t) === 'per_student') return { scope: 'all', ids: new Set(), sub };
    const courses = t.billing?.courses || [];
    const packs = (t.billing?.bundles || []).map((b) => b.bundleId);
    if (t.billing?.status === 'waived' && !courses.length && !packs.length) return { scope: 'all', ids: new Set(), sub };
    const ids = new Set(courses.map((c) => idStr(c.courseId)));
    // Course packs: every course the pack holds now (courses added later included).
    if (packs.length) for (const id of await require('../bundles.service').courseIdsOfBundles(packs, { schools: true })) ids.add(id);
    return { scope: 'list', ids, sub };
  }
  if (sub.status === 'trial' && sub.trial.active) return { scope: 'list', ids: new Set(sub.trial.courseIds), sub };
  return none;
}

const levelsOf = (course) => (course?.schoolAccess?.levels || []).map((l) => String(l).toUpperCase());

/** True when `course` is one the school offers to `classroom` (marked for its level, or a class syllabus). */
async function courseFitsClass(course, classroom) {
  if (!course || !classroom) return false;
  const sa = course.schoolAccess || {};
  if (sa.enabled && levelsOf(course).includes(String(classroom.level).toUpperCase())) return true;
  const ClassSubject = require('../../models/ClassSubject');
  return !!(await ClassSubject.exists({ classroomId: classroom._id, courseId: course._id, isActive: true }));
}

/** Course allowed for a class under a scope (see schoolCourseScope). */
async function courseAllowedForClass(course, classroom, scope) {
  if (!course || !classroom || scope.scope === 'none') return false;
  if (scope.scope === 'list' && !scope.ids.has(idStr(course._id))) return false;
  return courseFitsClass(course, classroom);
}

/**
 * A school member gets `course` free through their school:
 *   students — a paid course (or, on legacy billing, any course) meant for their class
 *   teachers — any course the school paid for (legacy: any course marked for schools)
 *   parents  — a course one of their linked children gets (children study at home on the parent's phone)
 * Teacher's guides are NOT included: they stay a separate purchase.
 */
async function hasSchoolCourseAccess(userId, course) {
  try {
    if (!course) return false;
    const user = await User.findById(userId).select('schoolId role isActive classroomId').lean();
    if (!user || user.isActive === false) return false;
    if (user.role === 'parent') {
      const children = await User.find({ role: 'student', isActive: true, 'guardians.userId': user._id }).select('_id').limit(20).lean();
      for (const child of children) {
        if (await hasSchoolCourseAccess(child._id, course)) return true;
      }
      return false;
    }
    if (!user.schoolId) return false;
    if (!['student', 'instructor'].includes(user.role)) return false;
    const school = await School.findById(user.schoolId).lean();
    if (!school) return false;
    const scope = await schoolCourseScope(school);
    if (scope.scope === 'none') return false;

    if (user.role === 'instructor') {
      if (scope.scope === 'list') return scope.ids.has(idStr(course._id));
      return !!course.schoolAccess?.enabled;
    }

    if (!user.classroomId) return false;
    if (!(await inPlan(school, scope.sub, user._id))) return false;
    const Classroom = require('../../models/Classroom');
    const classroom = await Classroom.findById(user.classroomId).select('_id level').lean();
    return courseAllowedForClass(course, classroom, scope);
  } catch (error) {
    console.error('hasSchoolCourseAccess failed:', error.message);
    return false;
  }
}

const COURSE_FIELDS = 'title description thumbnail level schoolAccess duration durationUnit';

/** Courses a class gets for free right now (published only). */
async function coursesForClass(classroom, schoolOrId = null) {
  if (!classroom) return [];
  const Course = require('../../models/Course');
  const ClassSubject = require('../../models/ClassSubject');
  const scope = await schoolCourseScope(schoolOrId || classroom.schoolId);
  if (scope.scope === 'none') return [];
  const syllabusIds = await ClassSubject.find({ classroomId: classroom._id, isActive: true, courseId: { $ne: null } }).distinct('courseId');
  const filter = {
    isPublished: true,
    $or: [{ 'schoolAccess.enabled': true, 'schoolAccess.levels': String(classroom.level).toUpperCase() }, { _id: { $in: syllabusIds } }],
  };
  if (scope.scope === 'list') filter._id = { $in: [...scope.ids] };
  return Course.find(filter).select(COURSE_FIELDS).sort({ title: 1 }).limit(60).lean();
}

/** Courses the school's teachers get for free right now (published only). */
async function coursesForSchoolStaff(schoolOrId) {
  const Course = require('../../models/Course');
  const scope = await schoolCourseScope(schoolOrId);
  if (scope.scope === 'none') return [];
  const filter = scope.scope === 'list'
    ? { isPublished: true, _id: { $in: [...scope.ids] } }
    : { isPublished: true, 'schoolAccess.enabled': true };
  return Course.find(filter).select(COURSE_FIELDS).sort({ title: 1 }).limit(200).lean();
}

async function activeStudentCount(schoolId) {
  return User.countDocuments({ schoolId, role: 'student', isActive: true });
}

/**
 * Who is in the school's plan (gets the school's courses) when the school has a
 * student limit (paid places, trial places or ECH's maxStudents):
 *   { limit: null } — no limit, every active student is in
 *   { limit, total, chosen, everyone: true } — fewer students than places
 *   { limit, total, chosen, everyone: false, ids:Set } — the students in the plan:
 *       the ones the school admin picked (School.planStudents), or, until they
 *       pick, the students registered first.
 */
async function planCoverage(school, sub = null) {
  sub = sub || await subscriptionStatus(school);
  const limit = sub.studentLimit;
  if (limit == null) return { limit: null, everyone: true, chosen: !!school.planStudentsChosen };
  const total = await activeStudentCount(school._id);
  const base = { limit, total, chosen: !!school.planStudentsChosen };
  if (total <= limit) return { ...base, everyone: true };
  let ids;
  if (school.planStudentsChosen) {
    const picked = (school.planStudents || []).map(idStr);
    const active = await User.find({ _id: { $in: picked }, schoolId: school._id, role: 'student', isActive: true }).select('_id').lean();
    const ok = new Set(active.map((u) => idStr(u._id)));
    ids = new Set(picked.filter((id) => ok.has(id)).slice(0, limit));
  } else {
    const first = await User.find({ schoolId: school._id, role: 'student', isActive: true })
      .sort({ createdAt: 1, _id: 1 }).limit(limit).select('_id').lean();
    ids = new Set(first.map((u) => idStr(u._id)));
  }
  return { ...base, everyone: false, ids };
}

/** True when the student is in the plan (see planCoverage). */
async function inPlan(school, sub, studentId) {
  const c = await planCoverage(school, sub);
  return c.everyone || c.ids.has(idStr(studentId));
}

/**
 * Places left for new students. Registering is no longer capped by the paid
 * places (the places limit who is in the plan instead, see planCoverage); only
 * a school ECH deactivated cannot add students.
 */
async function seatsLeft(school) {
  const sub = await subscriptionStatus(school);
  const used = await activeStudentCount(school._id);
  const limit = sub.studentLimit ?? null;
  if (sub.status === 'inactive') return { left: 0, used, limit: 0, subscription: sub };
  return { left: Infinity, used, limit, subscription: sub };
}

module.exports = {
  subscriptionStatus,
  schoolCourseScope,
  hasSchoolCourseAccess,
  courseFitsClass,
  courseAllowedForClass,
  coursesForClass,
  coursesForSchoolStaff,
  activeStudentCount,
  seatsLeft,
  planCoverage,
  inPlan,
  billingModelOf,
  termModel,
  trialOf,
};
