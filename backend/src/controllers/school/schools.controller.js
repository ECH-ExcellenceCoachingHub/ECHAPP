/**
 * Schools (super admin) + school profile, terms and billing.
 */
const mongoose = require('mongoose');
const School = require('../../models/School');
const SchoolTerm = require('../../models/SchoolTerm');
const User = require('../../models/User');
const Classroom = require('../../models/Classroom');
const cred = require('../../services/school/credentials.service');
const people = require('../../services/school/people.service');
const { subscriptionStatus, activeStudentCount, billingModelOf, termModel, trialOf, planCoverage } = require('../../services/school/subscription.service');
const billing = require('../../services/school/billing.service');
const { HttpError, ok, wrap, requireId, schoolFor, paging, pageResult } = require('./helpers');
const access = require('../../services/school/accessPolicy.service');
const { isValidIpRule } = require('../../utils/clientIp');

const SCHOOL_FIELDS = ['name', 'description', 'type', 'ownership', 'phone', 'email', 'website', 'logo', 'headTeacherName'];
const ADMIN_ONLY_FIELDS = ['pricePerStudentPerTerm', 'currency', 'graceDays', 'trialStudentLimit', 'isActive'];

const money = (v, what) => {
  const n = Number(v);
  if (!Number.isFinite(n) || n < 0) throw new HttpError(`${what} must be 0 or more`);
  return Math.round(n);
};

/** Super admin billing settings for per-course billing. */
function applyCourseBilling(school, b) {
  if (b.billingModel !== undefined) {
    if (!['per_student', 'per_course'].includes(b.billingModel)) throw new HttpError('Billing must be per course or per student');
    school.billingModel = b.billingModel;
  }
  if (b.pricePerCoursePerTerm !== undefined) school.pricePerCoursePerTerm = money(b.pricePerCoursePerTerm, 'Price per course');
  if (b.maxStudents !== undefined) {
    const n = parseInt(b.maxStudents, 10);
    if (!(n >= 0)) throw new HttpError('Student limit must be 0 (no limit) or more');
    school.maxStudents = n;
  }
  if (b.coursePrices !== undefined) {
    if (!Array.isArray(b.coursePrices)) throw new HttpError('coursePrices must be a list');
    const seen = new Set();
    const list = [];
    for (const p of b.coursePrices) {
      const id = String(p?.courseId || '');
      if (!id || seen.has(id)) continue;
      billing.cleanCourseIds([id]);
      seen.add(id);
      list.push({ courseId: id, price: money(p.price, 'Course price') });
    }
    school.coursePrices = list.slice(0, 500);
  }
  if (b.trial !== undefined && b.trial && typeof b.trial === 'object') {
    const t = b.trial;
    const cur = school.trial?.toObject ? school.trial.toObject() : (school.trial || {});
    if (t.courseLimit !== undefined) {
      const n = parseInt(t.courseLimit, 10);
      if (!(n >= 0 && n <= 50)) throw new HttpError('Trial courses must be 0 to 50');
      cur.courseLimit = n;
    }
    if (t.days !== undefined) {
      const n = parseInt(t.days, 10);
      if (!(n >= 0 && n <= 365)) throw new HttpError('Trial length must be 0 to 365 days');
      cur.days = n;
    }
    if (t.startsAt !== undefined) {
      const d = t.startsAt ? new Date(t.startsAt) : null;
      if (d && Number.isNaN(+d)) throw new HttpError('Invalid trial start date');
      cur.startsAt = d;
    }
    if (t.courseIds !== undefined) cur.courseIds = billing.cleanCourseIds(t.courseIds, { max: 50 });
    school.trial = cur;
  }
}

/** Validates and applies School.studentAccess (where/when students may sign in). */
function applyStudentAccess(school, sa) {
  if (!sa || typeof sa !== 'object') return;
  const cur = { ...access.policyOf(school) };
  delete cur.schoolActive;
  if (sa.mode !== undefined) {
    if (!['anywhere', 'code', 'network'].includes(sa.mode)) throw new HttpError('Invalid sign-in mode');
    cur.mode = sa.mode;
  }
  if (sa.codeMinutes !== undefined) {
    const n = parseInt(sa.codeMinutes, 10);
    if (![30, 45, 60, 90].includes(n)) throw new HttpError('Code duration must be 30, 45, 60 or 90 minutes');
    cur.codeMinutes = n;
  }
  if (sa.dayStartsAt !== undefined) {
    if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(String(sa.dayStartsAt))) throw new HttpError('Start of school day must look like 06:30');
    cur.dayStartsAt = String(sa.dayStartsAt);
  }
  if (sa.dayEndsAt !== undefined) {
    if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(String(sa.dayEndsAt))) throw new HttpError('End of school day must look like 17:00');
    cur.dayEndsAt = String(sa.dayEndsAt);
  }
  if (sa.maxSessionHours !== undefined) {
    const n = parseInt(sa.maxSessionHours, 10);
    if (!(n >= 1 && n <= 16)) throw new HttpError('Session length must be 1 to 16 hours');
    cur.maxSessionHours = n;
  }
  if (sa.allowedIps !== undefined) {
    if (!Array.isArray(sa.allowedIps)) throw new HttpError('allowedIps must be a list');
    const list = [...new Set(sa.allowedIps.map((x) => String(x).trim()).filter(Boolean))].slice(0, 30);
    const bad = list.find((x) => !isValidIpRule(x));
    if (bad) throw new HttpError(`"${bad}" is not a valid internet address`);
    cur.allowedIps = list;
  }
  if (sa.pinlessLevels !== undefined) {
    if (!Array.isArray(sa.pinlessLevels)) throw new HttpError('pinlessLevels must be a list');
    cur.pinlessLevels = [...new Set(sa.pinlessLevels.map((x) => String(x).trim().toUpperCase()).filter(Boolean))];
  }
  const mins = (t) => { const [h, m] = String(t).split(':').map(Number); return h * 60 + m; };
  if (mins(cur.dayStartsAt || '06:00') >= mins(cur.dayEndsAt || '17:00')) {
    throw new HttpError('The school day must start before it ends.');
  }
  if (cur.mode === 'network' && !cur.allowedIps.length) {
    throw new HttpError("Add the school's internet address first, otherwise no student could sign in.");
  }
  cur.reviewedAt = new Date();
  school.studentAccess = cur;
  access.invalidatePolicy(school._id);
}

function applySchoolFields(school, body, { superAdmin }) {
  if (body.studentAccess !== undefined) applyStudentAccess(school, body.studentAccess);
  for (const f of SCHOOL_FIELDS) {
    if (body[f] !== undefined) school[f] = typeof body[f] === 'string' ? body[f].trim() : body[f];
  }
  if (body.address !== undefined) school.address = { ...(school.address?.toObject?.() || school.address || {}), ...people.cleanAddress(body.address) };
  if (Array.isArray(body.levels)) school.levels = [...new Set(body.levels.map((l) => String(l).trim().toUpperCase()).filter(Boolean))];
  if (Array.isArray(body.combinations)) school.combinations = [...new Set(body.combinations.map((l) => String(l).trim().toUpperCase()).filter(Boolean))];
  if (superAdmin) {
    for (const f of ADMIN_ONLY_FIELDS) if (body[f] !== undefined) school[f] = body[f];
    applyCourseBilling(school, body);
  }
}

async function schoolSummary(school) {
  const s = school.toObject ? school.toObject() : school;
  const [studentCount, teacherCount, classCount, sub] = await Promise.all([
    activeStudentCount(s._id),
    User.countDocuments({ schoolId: s._id, role: 'instructor', isActive: true }),
    Classroom.countDocuments({ schoolId: s._id, isActive: true }),
    subscriptionStatus(s),
  ]);
  return {
    ...s,
    id: String(s._id),
    billingModel: billingModelOf(s),
    studentCount,
    teacherCount,
    classCount,
    subscription: subscriptionView(sub),
    // Students who get the school's courses: everyone, or the chosen/first N when
    // there are more students than paid places.
    inPlanCount: await (async () => {
      const cov = await planCoverage(s, sub);
      return cov.everyone ? studentCount : cov.ids.size;
    })(),
    studentAccess: (() => { const p = access.policyOf(s); delete p.schoolActive; return p; })(),
    deletion: s.deletedAt ? { deletedAt: s.deletedAt, purgeAfter: s.purgeAfter, reason: s.deleteReason || '' } : null,
    // Legacy fields read by older app versions (null = no limit reads as 0 there).
    studentLimit: sub.studentLimit ?? 0,
    plan: sub.hasAccess ? 'premium' : 'free',
  };
}

function subscriptionView(sub) {
  const t = sub.trial || {};
  return {
    status: sub.status,
    hasAccess: sub.hasAccess,
    billingModel: sub.billingModel,
    // null = no student limit
    studentLimit: sub.studentLimit,
    daysLeft: sub.daysLeft,
    graceEndsAt: sub.graceEndsAt,
    currentTerm: sub.currentTerm ? termView(sub.currentTerm) : null,
    coveringTerm: sub.coveringTerm ? termView(sub.coveringTerm) : null,
    paidCourseCount: sub.hasAccess && sub.coveringTerm && termModel(sub.coveringTerm) === 'per_course'
      ? (sub.coveringTerm.billing?.courses || []).length : null,
    trial: { active: !!t.active, endsAt: t.endsAt || null, courseLimit: t.courseLimit ?? 0, courseIds: t.courseIds || [], days: t.days ?? 0 },
  };
}

function termView(t) {
  const b = t.billing?.toObject ? t.billing.toObject() : (t.billing || {});
  const model = termModel(t);
  return {
    id: String(t._id),
    academicYear: t.academicYear,
    term: t.term,
    label: `${t.academicYear} Term ${t.term}`,
    startDate: t.startDate,
    endDate: t.endDate,
    model,
    billing: {
      ...b,
      model,
      courses: (b.courses || []).map((c) => ({ ...c, courseId: String(c.courseId), paymentId: c.paymentId ? String(c.paymentId) : null })),
      bundles: (b.bundles || []).map((x) => ({ ...x, bundleId: String(x.bundleId), paymentId: x.paymentId ? String(x.paymentId) : null })),
      payments: undefined,
      courseCount: (b.courses || []).length,
      bundleCount: (b.bundles || []).length,
    },
  };
}

/** POST /schools — creates the school and its first school admin. */
const createSchool = wrap(async (req, res) => {
  const b = req.body || {};
  if (!b.name || !String(b.name).trim()) throw new HttpError('School name is required');
  const adminData = b.admin || { fullName: b.adminFullName, email: b.adminEmail, phone: b.adminPhone, password: b.adminPassword };
  if (!adminData.fullName || !adminData.email) throw new HttpError('The school admin\'s full name and email are required');

  const code = await cred.uniqueSchoolCode(b.name, b.code);
  // New schools pay per course (unless ECH chooses per student).
  const school = new School({ name: String(b.name).trim(), code, billingModel: 'per_course', trial: { startsAt: new Date() } });
  applySchoolFields(school, b, { superAdmin: true });
  await school.save();

  let created;
  try {
    created = await people.createStaff({ school, actor: req.user, role: 'school_admin', data: adminData });
  } catch (err) {
    await School.deleteOne({ _id: school._id }); // no half-created school
    throw err;
  }
  school.admin = created.user.id;
  await school.save();

  ok(res, { school: await schoolSummary(school), schoolAdmin: created.user, credentials: created.credentials }, 'School created', 201);
});

/** GET /schools — all schools with counts and subscription status. */
const listSchools = wrap(async (req, res) => {
  const pg = paging(req.query);
  const filter = {};
  if (req.query.search) {
    const rx = { $regex: people.escapeRegex(req.query.search), $options: 'i' };
    filter.$or = [{ name: rx }, { code: rx }, { 'address.district': rx }];
  }
  if (req.query.active === 'true') filter.isActive = true;
  if (req.query.active === 'false') filter.isActive = false;
  // Deleted schools live in the "recently deleted" list until purged.
  filter.deletedAt = req.query.deleted === 'true' ? { $ne: null } : null;
  const [schools, total] = await Promise.all([
    School.find(filter).populate('admin', 'fullName email phone isActive').sort({ createdAt: -1 }).skip(pg.skip).limit(pg.limit),
    School.countDocuments(filter),
  ]);
  const items = await Promise.all(schools.map(schoolSummary));
  ok(res, pageResult(items, total, pg, 'schools'));
});

/** GET /schools/:schoolId ('me' = own school) — any member may read the profile. */
const getSchool = wrap(async (req, res) => {
  const school = await schoolFor(req, { manage: false });
  await school.populate('admin', 'fullName email phone isActive');
  ok(res, { school: await schoolSummary(school) });
});

/** PATCH /schools/:schoolId — profile (school admin) + billing settings (super admin). */
const updateSchool = wrap(async (req, res) => {
  const school = await schoolFor(req);
  const superAdmin = req.user.role === 'admin';
  if (req.body.name !== undefined && !String(req.body.name).trim()) throw new HttpError('School name is required');
  if (superAdmin && req.body.code) {
    const code = cred.normalizeCode(req.body.code);
    if (code !== school.code) {
      if (await User.exists({ schoolId: school._id, studentCode: { $ne: null } })) {
        throw new HttpError('The school code cannot change after student codes were issued.');
      }
      if (await School.exists({ code, _id: { $ne: school._id } })) throw new HttpError('This school code is already used.', 409);
      school.code = code;
    }
  }
  applySchoolFields(school, req.body || {}, { superAdmin });
  await school.save();
  ok(res, { school: await schoolSummary(school) }, 'School updated');
});

/** DELETE /schools/:schoolId — deactivates (keeps history); ?hard=true deletes an empty school. */
const deleteSchool = wrap(async (req, res) => {
  const school = await schoolFor(req);
  if (req.query.hard === 'true') {
    if (await User.exists({ schoolId: school._id })) throw new HttpError('Deactivate instead: this school still has members.');
    await Promise.all([School.deleteOne({ _id: school._id }), SchoolTerm.deleteMany({ schoolId: school._id }), Classroom.deleteMany({ schoolId: school._id })]);
    return ok(res, { id: String(school._id) }, 'School deleted');
  }
  school.isActive = false;
  await school.save();
  ok(res, { id: String(school._id), isActive: false }, 'School deactivated');
});

const deletion = require('../../services/school/deletion.service');

/** POST /schools/:schoolId/delete { confirmCode, reason } — super admin; restorable for 30 days. */
const softDeleteSchool = wrap(async (req, res) => {
  requireId(req.params.schoolId, 'school id');
  const school = await School.findById(req.params.schoolId);
  if (!school) throw new HttpError('School not found', 404);
  if (school.deletedAt) throw new HttpError('This school is already deleted.', 409);
  const typed = String(req.body?.confirmCode || '').trim().toUpperCase();
  if (!typed || typed !== String(school.code || '').toUpperCase()) {
    throw new HttpError(`Type the school code (${school.code}) to confirm.`, 400, { code: 'CONFIRM_CODE' });
  }
  const r = await deletion.softDelete(school, { actor: req.user, reason: req.body?.reason });
  ok(res, { school: await schoolSummary(r) }, `School deleted. It can be restored until ${r.purgeAfter.toISOString().slice(0, 10)}.`);
});

/** POST /schools/:schoolId/restore — super admin. */
const restoreSchool = wrap(async (req, res) => {
  requireId(req.params.schoolId, 'school id');
  const school = await School.findById(req.params.schoolId);
  if (!school) throw new HttpError('This school was already removed for good.', 404);
  if (!school.deletedAt) throw new HttpError('This school is not deleted.', 409);
  const r = await deletion.restore(school, { actor: req.user });
  ok(res, { school: await schoolSummary(r) }, 'School restored');
});

/** DELETE /schools/:schoolId/permanent { confirmCode } — super admin; only a school already in the bin. */
const purgeSchoolNow = wrap(async (req, res) => {
  requireId(req.params.schoolId, 'school id');
  const school = await School.findById(req.params.schoolId);
  if (!school) throw new HttpError('School not found', 404);
  if (!school.deletedAt) throw new HttpError('Delete the school first. It is removed for good only from the deleted list.', 409);
  const typed = String(req.body?.confirmCode || req.query.confirmCode || '').trim().toUpperCase();
  if (typed !== String(school.code || '').toUpperCase()) throw new HttpError(`Type the school code (${school.code}) to confirm.`, 400, { code: 'CONFIRM_CODE' });
  const summary = await deletion.purge(school._id);
  ok(res, { id: String(school._id), removed: summary }, 'School removed for good');
});

// ── Terms & billing ───────────────────────────────────────────────────────

const listTerms = wrap(async (req, res) => {
  const school = await schoolFor(req, { manage: false });
  const terms = await SchoolTerm.find({ schoolId: school._id }).sort({ startDate: -1 }).lean();
  const sub = await subscriptionStatus(school);
  ok(res, {
    terms: terms.map(termView),
    subscription: subscriptionView(sub),
    billingModel: billingModelOf(school),
    pricePerStudentPerTerm: school.pricePerStudentPerTerm,
    pricePerCoursePerTerm: school.pricePerCoursePerTerm || 0,
    customPriceCount: (school.coursePrices || []).length,
    maxStudents: school.maxStudents || 0,
    currency: school.currency,
  });
});

/** GET /schools/:schoolId/terms/:termId/course-options — the course picker for one term. */
const termCourseOptions = wrap(async (req, res) => {
  const school = await schoolFor(req);
  requireId(req.params.termId, 'term id');
  const term = await SchoolTerm.findOne({ _id: req.params.termId, schoolId: school._id }).lean();
  if (!term) throw new HttpError('Term not found', 404);
  if (termModel(term) !== 'per_course') throw new HttpError('This term is paid per student.', 409, { code: 'PER_STUDENT_TERM' });
  ok(res, { term: termView(term), ...(await billing.courseOptions(school, term)) });
});

/** GET /schools/:schoolId/courses — courses the school's teachers get through the school now. */
const staffCourses = wrap(async (req, res) => {
  const school = await schoolFor(req, { manage: false });
  if (req.user.role === 'student' || req.user.role === 'parent') throw new HttpError('Staff only', 403);
  const { coursesForSchoolStaff } = require('../../services/school/subscription.service');
  const list = await coursesForSchoolStaff(school);
  ok(res, {
    courses: list.map((c) => ({
      id: String(c._id),
      title: c.title,
      description: c.description ? String(c.description).slice(0, 160) : '',
      thumbnail: c.thumbnail || null,
      subject: c.schoolAccess?.subject || '',
      levels: c.schoolAccess?.levels || [],
    })),
  });
});

/** GET /schools/:schoolId/trial — trial courses and what can still be picked. */
const getTrial = wrap(async (req, res) => {
  const school = await schoolFor(req);
  const trial = trialOf(school);
  const sub = await subscriptionStatus(school);
  const options = await billing.courseOptions(school, null);
  ok(res, { trial: { ...trial, active: sub.status === 'trial' && trial.active }, status: sub.status, courses: options.courses, schoolLevels: options.schoolLevels });
});

/**
 * PUT /schools/:schoolId/trial { courseIds } — picks the free trial courses.
 * The school admin may only ADD up to the limit (no swapping courses to see
 * everything for free); ECH can set any list.
 */
const setTrialCourses = wrap(async (req, res) => {
  const school = await schoolFor(req);
  const superAdmin = req.user.role === 'admin';
  const sub = await subscriptionStatus(school);
  const trial = trialOf(school);
  if (!superAdmin) {
    if (sub.status !== 'trial') throw new HttpError('The free trial is over once a term is paid.', 409);
    if (!trial.active) throw new HttpError('Your free trial has ended. Pay for a term to continue.', 409, { code: 'TRIAL_ENDED' });
  }
  const ids = billing.cleanCourseIds(req.body?.courseIds || [], { max: 50 });
  await billing.loadOfferedCourses(ids);
  if (!superAdmin) {
    const removed = trial.courseIds.filter((id) => !ids.includes(id));
    if (removed.length) throw new HttpError('Trial courses cannot be changed once chosen. Ask ECH if you need a different course.', 403);
    if (ids.length > trial.courseLimit) throw new HttpError(`Your trial includes ${trial.courseLimit} course${trial.courseLimit === 1 ? '' : 's'}.`);
  }
  const cur = school.trial?.toObject ? school.trial.toObject() : (school.trial || {});
  school.trial = { ...cur, courseIds: ids };
  await school.save();
  ok(res, { trial: trialOf(school) }, 'Trial courses saved');
});

function readTermDates(body, term) {
  const start = body.startDate !== undefined ? new Date(body.startDate) : term?.startDate;
  const end = body.endDate !== undefined ? new Date(body.endDate) : term?.endDate;
  if (!start || !end || Number.isNaN(+start) || Number.isNaN(+end)) throw new HttpError('Start and end dates are required');
  if (end <= start) throw new HttpError('The term must end after it starts');
  return { start, end };
}

async function assertNoOverlap(schoolId, start, end, exceptId) {
  const clash = await SchoolTerm.findOne({ schoolId, _id: { $ne: exceptId }, startDate: { $lt: end }, endDate: { $gt: start } }).lean();
  if (clash) throw new HttpError(`These dates overlap ${clash.academicYear} Term ${clash.term}.`, 409);
}

/** POST /schools/:schoolId/terms — school admin or super admin defines the calendar. */
const createTerm = wrap(async (req, res) => {
  const school = await schoolFor(req);
  const b = req.body || {};
  const termNo = parseInt(b.term, 10);
  if (!b.academicYear || !(termNo >= 1 && termNo <= 4)) throw new HttpError('Academic year and term number (1-4) are required');
  const { start, end } = readTermDates(b);
  await assertNoOverlap(school._id, start, end);
  const term = await SchoolTerm.create({
    schoolId: school._id,
    academicYear: String(b.academicYear).trim(),
    term: termNo,
    startDate: start,
    endDate: end,
    billing: billingModelOf(school) === 'per_course'
      ? { model: 'per_course' }
      : { model: 'per_student', pricePerStudent: school.pricePerStudentPerTerm || 0 },
  });
  ok(res, { term: termView(term) }, 'Term created', 201);
});

/**
 * Super admin records a per-course term by hand (bank transfer, cash, waived…).
 * billing.courseIds is the full list of courses the term should cover: new
 * courses get the school's current price (0 when waived); courses already on
 * the term keep the price they were paid at; courses left out are removed.
 */
async function recordCoursePayment(school, term, bl, actor) {
  if (bl.status !== undefined && !['unpaid', 'pending', 'paid', 'waived'].includes(bl.status)) throw new HttpError('Invalid payment status');
  const status = bl.status ?? term.billing.status;
  // Students paid for (places): course prices are per student. 0 = no limit (flat prices, old terms).
  if (bl.studentsPaid !== undefined) {
    const n = parseInt(bl.studentsPaid, 10);
    if (!(n >= 0 && n <= 100000)) throw new HttpError('Number of students must be 0 or more');
    term.billing.studentsPaid = n;
  }
  const perStudent = (term.billing.studentsPaid || 0) > 0;
  if (bl.courseIds !== undefined) {
    const ids = billing.cleanCourseIds(bl.courseIds);
    const current = new Map((term.billing.courses || []).map((c) => [String(c.courseId), c]));
    const newIds = ids.filter((id) => !current.has(id));
    const added = await billing.loadOfferedCourses(newIds);
    const next = ids.filter((id) => current.has(id)).map((id) => current.get(id));
    for (const c of added) {
      next.push({
        courseId: c._id,
        title: c.title,
        price: status === 'waived' ? 0 : billing.coursePrice(school, c._id).price,
        perStudent,
        source: status === 'waived' ? 'waived' : 'manual',
        addedAt: new Date(),
      });
    }
    term.billing.courses = next;
  }
  // billing.bundleIds: the full list of course packs on the term (same rules as courseIds).
  if (bl.bundleIds !== undefined) {
    if (!Array.isArray(bl.bundleIds)) throw new HttpError('Choose the course packs');
    const ids = [...new Set(bl.bundleIds.map(String))];
    if (ids.some((id) => !mongoose.isValidObjectId(id))) throw new HttpError('One of the chosen course packs was not found', 404);
    const current = new Map((term.billing.bundles || []).map((x) => [String(x.bundleId), x]));
    const CourseBundle = require('../../models/CourseBundle');
    const found = await CourseBundle.find({ _id: { $in: ids.filter((id) => !current.has(id)) } }).lean();
    if (found.length !== ids.filter((id) => !current.has(id)).length) throw new HttpError('One of the chosen course packs was not found', 404);
    term.billing.bundles = [
      ...ids.filter((id) => current.has(id)).map((id) => current.get(id)),
      ...found.map((x) => ({ bundleId: x._id, title: x.title, price: status === 'waived' ? 0 : x.schoolPricePerStudent || 0, source: status === 'waived' ? 'waived' : 'manual', addedAt: new Date() })),
    ];
  }
  if (bl.status !== undefined) {
    if (bl.status === 'paid' && term.billing.status !== 'paid') term.billing.paidAt = bl.paidAt ? new Date(bl.paidAt) : new Date();
    term.billing.status = bl.status;
  }
  for (const f of ['method', 'reference', 'notes']) if (bl[f] !== undefined) term.billing[f] = String(bl[f]).trim();
  term.billing.amount = bl.amount !== undefined
    ? money(bl.amount, 'Amount')
    : (term.billing.courses || []).reduce((n, c) => n + (c.price || 0) * (c.perStudent ? term.billing.studentsPaid || 0 : 1), 0)
      + (term.billing.bundles || []).reduce((n, x) => n + (x.price || 0) * (term.billing.studentsPaid || 0), 0);
  term.billing.recordedBy = actor._id;
}

/** PATCH /schools/:schoolId/terms/:termId — dates (school admin) and billing (super admin only). */
const updateTerm = wrap(async (req, res) => {
  const school = await schoolFor(req);
  requireId(req.params.termId, 'term id');
  const term = await SchoolTerm.findOne({ _id: req.params.termId, schoolId: school._id });
  if (!term) throw new HttpError('Term not found', 404);
  const b = req.body || {};
  if (b.startDate !== undefined || b.endDate !== undefined) {
    const { start, end } = readTermDates(b, term);
    await assertNoOverlap(school._id, start, end, term._id);
    term.startDate = start;
    term.endDate = end;
  }
  if (b.billing) {
    if (req.user.role !== 'admin') throw new HttpError('Only ECH can record payments.', 403);
    const bl = b.billing;
    if (termModel(term) === 'per_course') {
      await recordCoursePayment(school, term, bl, req.user);
      await term.save();
      return ok(res, { term: termView(term) }, 'Term updated');
    }
    if (bl.studentsPaid !== undefined) {
      const n = parseInt(bl.studentsPaid, 10);
      if (!(n >= 0)) throw new HttpError('Number of students must be 0 or more');
      term.billing.studentsPaid = n;
    }
    if (bl.pricePerStudent !== undefined) term.billing.pricePerStudent = Math.max(0, +bl.pricePerStudent || 0);
    if (bl.status !== undefined) {
      if (!['unpaid', 'pending', 'paid', 'waived'].includes(bl.status)) throw new HttpError('Invalid payment status');
      if (bl.status === 'paid' && term.billing.status !== 'paid') term.billing.paidAt = bl.paidAt ? new Date(bl.paidAt) : new Date();
      term.billing.status = bl.status;
    }
    for (const f of ['method', 'reference', 'notes']) if (bl[f] !== undefined) term.billing[f] = String(bl[f]).trim();
    term.billing.amount = bl.amount !== undefined ? Math.max(0, +bl.amount || 0) : term.billing.studentsPaid * term.billing.pricePerStudent;
    term.billing.recordedBy = req.user._id;
  }
  await term.save();
  ok(res, { term: termView(term) }, 'Term updated');
});

const deleteTerm = wrap(async (req, res) => {
  const school = await schoolFor(req);
  requireId(req.params.termId, 'term id');
  const term = await SchoolTerm.findOne({ _id: req.params.termId, schoolId: school._id });
  if (!term) throw new HttpError('Term not found', 404);
  if (['paid', 'waived'].includes(term.billing?.status) && req.user.role !== 'admin') throw new HttpError('A paid term can only be removed by ECH.', 403);
  await term.deleteOne();
  ok(res, { id: String(term._id) }, 'Term removed');
});

// ── Students in the plan ─────────────────────────────────────────────────

/**
 * GET /schools/:schoolId/plan-students — paid places and every active student,
 * with `inPlan` (gets the school's courses). When the school has more students
 * than places, the school admin chooses who is in.
 */
const getPlanStudents = wrap(async (req, res) => {
  const school = await schoolFor(req);
  const sub = await subscriptionStatus(school);
  const cov = await planCoverage(school, sub);
  const students = await User.find({ schoolId: school._id, role: 'student', isActive: true })
    .select('fullName studentCode classroomId createdAt').populate('classroomId', 'name level')
    .sort({ fullName: 1 }).lean();
  const picked = new Set((school.planStudents || []).map(String));
  ok(res, {
    limit: cov.limit,
    total: students.length,
    everyone: cov.everyone,
    chosen: cov.chosen,
    inPlanCount: cov.everyone ? students.length : cov.ids.size,
    status: sub.status,
    students: students.map((st) => ({
      id: String(st._id),
      fullName: st.fullName,
      studentCode: st.studentCode || '',
      classroom: st.classroomId ? { id: String(st.classroomId._id), name: st.classroomId.name, level: st.classroomId.level } : null,
      inPlan: cov.everyone || cov.ids.has(String(st._id)),
      picked: picked.has(String(st._id)),
    })),
  });
});

/** PUT /schools/:schoolId/plan-students { studentIds } — who is in the plan (at most the paid places). */
const setPlanStudents = wrap(async (req, res) => {
  const school = await schoolFor(req);
  const raw = Array.isArray(req.body?.studentIds) ? req.body.studentIds : null;
  if (!raw) throw new HttpError('Send the list of students in the plan.');
  const ids = [...new Set(raw.map(String))].filter((x) => /^[a-f0-9]{24}$/i.test(x));
  const sub = await subscriptionStatus(school);
  const limit = sub.studentLimit;
  if (limit != null && ids.length > limit) {
    throw new HttpError(`Your school has ${limit} paid place${limit === 1 ? '' : 's'}: choose at most ${limit} students.`, 400, { code: 'TOO_MANY_STUDENTS', limit });
  }
  const found = await User.find({ _id: { $in: ids }, schoolId: school._id, role: 'student', isActive: true }).select('_id').lean();
  if (found.length !== ids.length) throw new HttpError('Some of these students are not active students of this school.', 400);
  school.planStudents = ids;
  school.planStudentsChosen = true;
  await school.save();
  const cov = await planCoverage(school, sub);
  ok(res, { limit: cov.limit, inPlanCount: cov.everyone ? cov.total ?? ids.length : cov.ids.size, everyone: cov.everyone }, `${ids.length} student${ids.length === 1 ? '' : 's'} in the plan`);
});

module.exports = {
  getPlanStudents,
  setPlanStudents,
  createSchool, listSchools, getSchool, updateSchool, deleteSchool, softDeleteSchool, restoreSchool, purgeSchoolNow,
  listTerms, createTerm, updateTerm, deleteTerm, termCourseOptions, getTrial, setTrialCourses, staffCourses,
  schoolSummary, termView, subscriptionView,
};
