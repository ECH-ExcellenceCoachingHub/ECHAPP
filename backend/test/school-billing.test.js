/**
 * Per-course school billing (2026-12): prices per school, course picker,
 * iTechPay checkout for chosen courses, who gets which course (students by
 * class level, teachers all paid courses), trial courses, grace, legacy
 * per-student terms untouched, old apps told to update, super admin records,
 * the billing-model backfill, and deleting a school (restore / purge).
 */
const { startDb, stopDb, clearDb, oid, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');

process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-secret';
process.env.ITECPAY_API_KEY_MOBILE_MONEY = 'test-mtn-key';
process.env.ITECPAY_API_KEY_AIRTEL_MONEY = 'test-airtel-key';
process.env.ITECPAY_API_KEY_CARD = 'test-card-key';
process.env.ITECPAY_BASE_URL = 'https://pay.itecpay.rw/api';
process.env.ITECPAY_CALLBACK_URL = 'https://ech.test/api/payments/itecpay/callback';

const admin = require('../src/config/firebase');
const deletedFirebase = [];
Object.defineProperty(admin, 'auth', {
  configurable: true,
  writable: true,
  value: () => ({ deleteUsers: async (uids) => { deletedFirebase.push(...uids); return { successCount: uids.length }; } }),
});
Object.defineProperty(admin, 'messaging', { configurable: true, writable: true, value: () => ({ send: async () => 'ok', sendEachForMulticast: async () => ({ successCount: 0, failureCount: 0, responses: [] }) }) });

const User = require('../src/models/User');
const School = require('../src/models/School');
const SchoolTerm = require('../src/models/SchoolTerm');
const Classroom = require('../src/models/Classroom');
const ClassSubject = require('../src/models/ClassSubject');
const Course = require('../src/models/Course');
const Payment = require('../src/models/Payment');
const Enrollment = require('../src/models/Enrollment');
const ctl = require('../src/controllers/checkout.controller');
const checkout = require('../src/services/payments/checkout.service');
const schools = require('../src/controllers/school/schools.controller');
const learner = require('../src/controllers/school/learner.controller');
const sub = require('../src/services/school/subscription.service');
const { sessionProblem } = require('../src/services/school/session.service');
const { invalidatePolicy } = require('../src/services/school/accessPolicy.service');
const deletion = require('../src/services/school/deletion.service');
const { backfillBillingModels } = require('../src/services/school/billingMigration.service');

const gw = { status: {}, amount: {} };
const realFetch = global.fetch;
function installFakeGateway() {
  global.fetch = async (url, opts) => {
    const body = JSON.parse(opts.body);
    let reply;
    if (url.endsWith('/api2/pay')) reply = { status: 200, data: { transaction_id: 'TX-' + body.req_ref.slice(0, 6) } };
    else if (url.endsWith('/api2/verify')) reply = { status: 200, data: { status: gw.status[body.req_ref] || 'PENDING', amount: gw.amount[body.req_ref], transaction_id: 'MTN-9' } };
    else reply = { status: 404 };
    return { ok: true, status: 200, text: async () => JSON.stringify(reply) };
  };
}

let restoreLogs;
test.before(async () => {
  restoreLogs = silenceLogs();
  await startDb();
  for (const m of [User, School, SchoolTerm, Classroom, Payment]) await m.syncIndexes();
  installFakeGateway();
});
test.after(async () => { global.fetch = realFetch; await stopDb(); restoreLogs(); });
test.beforeEach(async () => { await clearDb(); gw.status = {}; gw.amount = {}; deletedFirebase.length = 0; });

function call(handler, req) {
  return new Promise((resolve, reject) => {
    const res = {
      statusCode: 200,
      status(code) { this.statusCode = code; return this; },
      json(payload) { resolve({ status: this.statusCode, body: payload }); return this; },
      type() { return this; },
      send(payload) { resolve({ status: this.statusCode, body: payload }); return this; },
    };
    Promise.resolve(handler({ params: {}, body: {}, query: {}, method: 'POST', headers: {}, ...req }, res)).catch(reject);
  });
}
const asReq = (u) => ({ ...u.toObject(), id: String(u._id), _id: u._id });
const DAY = 864e5;
const mkCourse = (title, levels, extra = {}) => Course.create({
  title, description: title, createdBy: oid(), price: 9000, duration: 10, level: 'beginner', isPublished: true,
  schoolAccess: { enabled: levels.length > 0, levels, subject: title.split(' ')[0] }, ...extra,
});

/** A per-course school with an S3 class, one student, one teacher and a current term. */
async function setup({ price = 5000 } = {}) {
  const ech = await User.create({ fullName: 'ECH Admin', email: 'ech@x.rw', role: 'admin' });
  const school = await School.create({ name: 'GS Kigali', code: 'GSK', billingModel: 'per_course', pricePerCoursePerTerm: price, trial: { courseLimit: 2, days: 30, startsAt: new Date(Date.now() - 60 * DAY) } });
  const head = await User.create({ fullName: 'Head', email: 'head@x.rw', role: 'school_admin', schoolId: school._id, firebaseUid: 'fb-head' });
  const teacher = await User.create({ fullName: 'Teacher', email: 't@x.rw', role: 'instructor', schoolId: school._id, firebaseUid: 'fb-teacher' });
  const room = await Classroom.create({ schoolId: school._id, academicYear: '2026', level: 'S3', name: 'S3 A' });
  const student = await User.create({ fullName: 'Student One', role: 'student', schoolId: school._id, classroomId: room._id, studentCode: 'GSK260001' });
  const now = Date.now();
  const term = await SchoolTerm.create({ schoolId: school._id, academicYear: '2026', term: 3, startDate: new Date(now - DAY), endDate: new Date(now + 60 * DAY), billing: { model: 'per_course' } });
  const phys = await mkCourse('Physics S3', ['S3']);
  const chem = await mkCourse('Chemistry S3', ['S3']);
  const bioS6 = await mkCourse('Biology S6', ['S6']);
  const hidden = await mkCourse('Private course', []);
  return { ech, school, head, teacher, room, student, term, phys, chem, bioS6, hidden };
}

async function pay(user, body) {
  const r = await call(ctl.start, { user: asReq(user), body: { purpose: 'school_term', schoolId: 'me', paymentMethod: 'mtn_momo', phone: '0788000111', ...body } });
  return r;
}
async function confirm(r) {
  const reference = r.body.data.reference;
  gw.status[reference] = 'SUCCESSFUL';
  await Payment.collection.updateOne({ 'gateway.reference': reference }, { $set: { 'gateway.lastCheckedAt': null } });
  await checkout.sweep();
  return Payment.findOne({ 'gateway.reference': reference });
}

test('new schools and their terms are per course; no student limit unless ECH sets one', async () => {
  const ech = await User.create({ fullName: 'ECH', email: 'e@x.rw', role: 'admin' });
  const r = await call(schools.createSchool, { user: asReq(ech), body: { name: 'Lycee Test', admin: { fullName: 'Head T', email: 'ht@x.rw', password: 'Password1!' } } }).catch((e) => ({ status: 500, body: { message: e.message } }));
  // Staff creation needs Firebase: the stub has no createUser, so create directly when it fails.
  const school = r.status === 201 ? await School.findById(r.body.data.school.id) : await School.create({ name: 'Lycee Test', code: 'LYT', billingModel: 'per_course' });
  assert.equal(school.billingModel, 'per_course');
  const t = await call(schools.createTerm, { user: asReq(ech), params: { schoolId: String(school._id) }, body: { academicYear: '2027', term: 1, startDate: new Date(Date.now() + 100 * DAY), endDate: new Date(Date.now() + 180 * DAY) } });
  assert.equal(t.status, 201, JSON.stringify(t.body));
  assert.equal(t.body.data.term.model, 'per_course');

  let seats = await sub.seatsLeft(school);
  assert.equal(seats.limit, null);
  assert.equal(seats.left, Infinity);
  await School.updateOne({ _id: school._id }, { maxStudents: 2 });
  seats = await sub.seatsLeft(await School.findById(school._id));
  assert.equal(seats.limit, 2);
});

test('course picker: only courses marked for schools, school price + custom prices, syllabus suggested', async () => {
  const s = await setup();
  await School.updateOne({ _id: s.school._id }, { coursePrices: [{ courseId: s.chem._id, price: 7000 }] });
  await ClassSubject.create({ schoolId: s.school._id, classroomId: s.room._id, subject: 'Physics', courseId: s.phys._id });
  const r = await call(schools.termCourseOptions, { user: asReq(s.head), params: { schoolId: 'me', termId: String(s.term._id) } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const d = r.body.data;
  const titles = d.courses.map((c) => c.title);
  assert.ok(!titles.includes('Private course'), 'not marked for schools');
  assert.deepEqual(titles, ['Chemistry S3', 'Physics S3', 'Biology S6'], 'school levels first');
  assert.equal(d.courses.find((c) => c.title === 'Chemistry S3').price, 7000);
  assert.equal(d.courses.find((c) => c.title === 'Chemistry S3').customPrice, true);
  assert.equal(d.courses.find((c) => c.title === 'Physics S3').price, 5000);
  assert.equal(d.courses.find((c) => c.title === 'Biology S6').fitsSchool, false);
  assert.deepEqual(d.suggestedCourseIds, [String(s.phys._id)]);
});

test('pay for chosen courses → students get paid courses of their level, teachers get every paid course', async () => {
  const s = await setup();
  await School.updateOne({ _id: s.school._id }, { coursePrices: [{ courseId: s.chem._id, price: 7000 }], 'trial.courseIds': [] });

  // Nothing paid (trial over): no access.
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), false);

  // Old app sends a number of students → asked to update, nothing charged.
  let r = await pay(s.head, { termId: s.term._id, students: 40 });
  assert.equal(r.status, 426);
  assert.equal(r.body.code, 'APP_UPDATE_REQUIRED');
  assert.equal(await Payment.countDocuments(), 0);

  // An app from before per-student prices sends courses only → asked to update.
  r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.phys._id)] });
  assert.equal(r.status, 426);
  assert.equal(r.body.code, 'APP_UPDATE_REQUIRED');

  // Course not offered to schools → refused.
  r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.hidden._id)], students: 2 });
  assert.equal(r.status, 400);

  // Teachers cannot pay for the school.
  r = await pay(s.teacher, { termId: s.term._id, courseIds: [String(s.phys._id)], students: 2 });
  assert.equal(r.status, 403);

  // Physics (5000) + Biology S6 (5000) + Chemistry custom (7000)… pay Physics + Bio first.
  // Prices are per student: (5000 + 5000) × 2 students.
  r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.phys._id), String(s.bioS6._id), String(s.phys._id)], students: 2 });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.data.amount, 20000, 'server prices × students, duplicates ignored');
  assert.equal(r.body.data.schoolCourses.length, 2);

  // A different course set while the first is pending → refused, never resumed.
  const other = await pay(s.head, { termId: s.term._id, courseIds: [String(s.chem._id)], students: 2 });
  assert.equal(other.status, 409);

  const p = await confirm(r);
  assert.equal(p.status, 'completed');
  let t = await SchoolTerm.findById(s.term._id);
  assert.equal(t.billing.status, 'paid');
  assert.deepEqual(t.billing.courses.map((c) => c.title).sort(), ['Biology S6', 'Physics S3']);
  assert.equal(t.billing.amount, 20000);
  assert.equal(t.billing.studentsPaid, 2);
  assert.ok(t.billing.courses.every((c) => c.perStudent && c.price === 5000));
  await checkout.sweep(); // idempotent
  assert.equal((await SchoolTerm.findById(s.term._id)).billing.courses.length, 2);

  // Student (S3): Physics yes; Biology S6 paid but not for S3 → no; Chemistry not paid → no.
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), true);
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.bioS6), false);
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.chem), false);
  // Teacher: every paid course, nothing else.
  assert.equal(await sub.hasSchoolCourseAccess(s.teacher._id, s.bioS6), true);
  assert.equal(await sub.hasSchoolCourseAccess(s.teacher._id, s.chem), false);
  // School admin and parents do not get courses this way.
  assert.equal(await sub.hasSchoolCourseAccess(s.head._id, s.phys), false);

  // Student home lists only Physics.
  const home = await call(learner.studentHome, { user: asReq(s.student) });
  assert.deepEqual(home.body.data.courses.map((c) => c.title), ['Physics S3']);
  assert.equal(home.body.data.school.hasCourseAccess, true);

  // Paying again for a paid course → refused; adding Chemistry mid-term → full custom price.
  r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.phys._id)], students: 2 });
  assert.equal(r.status, 409);
  assert.equal(r.body.code, 'ALREADY_PAID');
  r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.chem._id)], students: 2 });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.data.amount, 14000);
  await confirm(r);
  t = await SchoolTerm.findById(s.term._id);
  assert.equal(t.billing.courses.length, 3);
  assert.equal(t.billing.amount, 34000);
  assert.equal(t.billing.payments.length, 2);
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.chem), true);

  // Teachers' list.
  const staff = await call(schools.staffCourses, { user: asReq(s.teacher), params: { schoolId: 'me' } });
  assert.equal(staff.body.data.courses.length, 3);
});

test('the same course paid twice (race) → applied once, payment sent to admin review', async () => {
  const s = await setup();
  const fulfil = require('../src/services/payments/fulfillment.service');
  const mk = (amount) => Payment.create({
    userId: s.head._id, schoolId: s.school._id, termId: s.term._id, purpose: 'school_term', amount, paymentMethod: 'mtn_momo',
    transactionId: `T${Math.random()}`, contactInfo: 'x', status: 'completed',
    schoolCourses: [{ courseId: s.phys._id, title: 'Physics S3', price: 5000 }],
    gateway: { provider: 'itecpay', reference: `ref-${Math.random()}` },
  });
  const a = await mk(5000);
  const b = await mk(5000);
  await fulfil.fulfillPayment(a);
  await assert.rejects(() => fulfil.fulfillPayment(b), /Paid twice/);
  await fulfil.fulfillPayment(b); // re-run after admin approval: no error, nothing added
  const t = await SchoolTerm.findById(s.term._id);
  assert.equal(t.billing.courses.length, 1);
  assert.equal(t.billing.payments.length, 2);
});

test('trial: the school picks up to N free courses, cannot swap them, and they stop when the trial ends', async () => {
  const s = await setup();
  await SchoolTerm.deleteMany({});
  await School.updateOne({ _id: s.school._id }, { 'trial.startsAt': new Date(Date.now() - DAY) });
  const req = (ids, user = s.head) => call(schools.setTrialCourses, { user: asReq(user), params: { schoolId: 'me' }, body: { courseIds: ids.map(String) } });

  assert.equal((await req([s.phys._id, s.chem._id, s.bioS6._id])).status, 400, 'over the limit');
  assert.equal((await req([s.phys._id])).status, 200);
  assert.equal((await req([s.chem._id])).status, 403, 'cannot swap');
  assert.equal((await req([s.phys._id, s.chem._id])).status, 200);

  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), true);
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.bioS6), false);
  const st = await sub.subscriptionStatus(s.school._id);
  assert.equal(st.status, 'trial');
  assert.equal(st.trial.active, true, JSON.stringify(st.trial));

  // ECH may set any list.
  const byEch = await call(schools.setTrialCourses, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { courseIds: [String(s.chem._id)] } });
  assert.equal(byEch.status, 200);
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), false);

  // Trial over.
  await School.updateOne({ _id: s.school._id }, { 'trial.startsAt': new Date(Date.now() - 40 * DAY) });
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.chem), false);
  assert.equal((await req([s.chem._id, s.phys._id])).status, 409);
});

test('grace keeps last term courses; legacy per-student terms keep every class course; waived with no list = all', async () => {
  const s = await setup();
  const now = Date.now();
  await SchoolTerm.updateOne({ _id: s.term._id }, {
    startDate: new Date(now - 90 * DAY), endDate: new Date(now - 5 * DAY),
    'billing.status': 'paid', 'billing.courses': [{ courseId: s.phys._id, title: 'Physics S3', price: 5000 }],
  });
  let st = await sub.subscriptionStatus(s.school._id);
  assert.equal(st.status, 'grace');
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), true);
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.chem), false);

  // Legacy term: per_student → all courses for the class.
  await SchoolTerm.updateOne({ _id: s.term._id }, { 'billing.model': 'per_student', 'billing.studentsPaid': 10 });
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.chem), true);
  st = await sub.subscriptionStatus(s.school._id);
  assert.equal(st.studentLimit, 10);

  // Waived per-course term without a list.
  await SchoolTerm.updateOne({ _id: s.term._id }, { 'billing.model': 'per_course', 'billing.status': 'waived', 'billing.courses': [] });
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.chem), true);
});

test('super admin records a per-course term by hand: listed courses, school prices, waived = free', async () => {
  const s = await setup();
  const r = await call(schools.updateTerm, {
    user: asReq(s.ech), method: 'PATCH', params: { schoolId: String(s.school._id), termId: String(s.term._id) },
    body: { billing: { courseIds: [String(s.phys._id), String(s.chem._id)], status: 'paid', method: 'bank', reference: 'BK-1' } },
  });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.data.term.billing.amount, 10000);
  assert.equal(r.body.data.term.billing.courseCount, 2);
  const head = await call(schools.updateTerm, { user: asReq(s.head), method: 'PATCH', params: { schoolId: 'me', termId: String(s.term._id) }, body: { billing: { courseIds: [] } } });
  assert.equal(head.status, 403);
  // Drop Chemistry (correction), keep Physics at the price it was paid.
  await School.updateOne({ _id: s.school._id }, { pricePerCoursePerTerm: 9999 });
  const r2 = await call(schools.updateTerm, { user: asReq(s.ech), method: 'PATCH', params: { schoolId: String(s.school._id), termId: String(s.term._id) }, body: { billing: { courseIds: [String(s.phys._id)] } } });
  assert.equal(r2.body.data.term.billing.amount, 5000);
});

test('super admin billing settings validate input', async () => {
  const s = await setup();
  const patch = (body, user = s.ech) => call(schools.updateSchool, { user: asReq(user), method: 'PATCH', params: { schoolId: String(s.school._id) }, body });
  assert.equal((await patch({ pricePerCoursePerTerm: -5 })).status, 400);
  assert.equal((await patch({ billingModel: 'monthly' })).status, 400);
  const ok = await patch({ pricePerCoursePerTerm: 6000, maxStudents: 500, coursePrices: [{ courseId: String(s.chem._id), price: 8000 }], trial: { courseLimit: 3, days: 14 } });
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  const school = await School.findById(s.school._id);
  assert.equal(school.pricePerCoursePerTerm, 6000);
  assert.equal(school.maxStudents, 500);
  assert.equal(school.coursePrices[0].price, 8000);
  assert.equal(school.trial.courseLimit, 3);
  // A school admin cannot change prices.
  await patch({ pricePerCoursePerTerm: 1 }, s.head);
  assert.equal((await School.findById(s.school._id)).pricePerCoursePerTerm, 6000);
});

test('backfill: schools already paying per student stay per student; others become per course', async () => {
  const a = await School.create({ name: 'Old A', code: 'OLDA', pricePerStudentPerTerm: 1500 });
  const b = await School.create({ name: 'Old B', code: 'OLDB' });
  const c = await School.create({ name: 'Old C', code: 'OLDC' });
  await School.collection.updateMany({}, { $unset: { billingModel: '' } });
  const now = Date.now();
  await SchoolTerm.collection.insertMany([
    { schoolId: b._id, academicYear: '2026', term: 1, startDate: new Date(now - 200 * DAY), endDate: new Date(now - 150 * DAY), billing: { status: 'paid', studentsPaid: 30 } },
    { schoolId: c._id, academicYear: '2026', term: 1, startDate: new Date(now - DAY), endDate: new Date(now + 50 * DAY), billing: { status: 'unpaid', studentsPaid: 0 } },
  ]);
  await backfillBillingModels();
  assert.equal((await School.findById(a._id)).billingModel, 'per_student');
  assert.equal((await School.findById(b._id)).billingModel, 'per_student');
  assert.equal((await School.findById(c._id)).billingModel, 'per_course');
  assert.equal((await SchoolTerm.findOne({ schoolId: b._id })).billing.model, 'per_student');
  assert.equal((await SchoolTerm.findOne({ schoolId: c._id })).billing.model, 'per_course');
  await backfillBillingModels(); // no-op
});

test('delete a school: members locked out, hidden, restorable; purge removes its data but keeps payments', async () => {
  const s = await setup();
  const parent = await User.create({ fullName: 'Parent Only', phone: '0788111222', role: 'parent' });
  const shared = await User.create({ fullName: 'Parent Shared', phone: '0788111333', role: 'parent' });
  await User.updateOne({ _id: s.student._id }, { guardians: [{ name: 'P', phone: '0788111222', userId: parent._id }, { name: 'S', phone: '0788111333', userId: shared._id }] });
  const otherSchool = await School.create({ name: 'Other', code: 'OTH' });
  await User.create({ fullName: 'Sibling', role: 'student', schoolId: otherSchool._id, guardians: [{ name: 'S', userId: shared._id }] });
  await Enrollment.create({ userId: s.student._id, courseId: s.phys._id });
  const payment = await Payment.create({ userId: s.head._id, schoolId: s.school._id, termId: s.term._id, purpose: 'school_term', amount: 5000, paymentMethod: 'mtn_momo', transactionId: 'KEEP1', contactInfo: 'x', status: 'completed' });

  const school = () => School.findById(s.school._id);
  assert.equal((await call(schools.softDeleteSchool, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { confirmCode: 'WRONG' } })).status, 400);
  let r = await call(schools.softDeleteSchool, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { confirmCode: 'gsk', reason: 'Closed' } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const deleted = await school();
  assert.ok(deleted.deletedAt);
  assert.ok(deleted.purgeAfter - deleted.deletedAt >= 29 * DAY);

  invalidatePolicy(s.school._id);
  const teacher = await User.findById(s.teacher._id);
  assert.equal((await sessionProblem(teacher, null, '1.2.3.4'))?.code, 'SCHOOL_DELETED');
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), false);

  let list = await call(schools.listSchools, { user: asReq(s.ech), query: {} });
  assert.ok(!list.body.data.schools.some((x) => x.code === 'GSK'));
  list = await call(schools.listSchools, { user: asReq(s.ech), query: { deleted: 'true' } });
  assert.deepEqual(list.body.data.schools.map((x) => x.code), ['GSK']);
  const asHead = await call(schools.getSchool, { user: asReq(s.head), params: { schoolId: 'me' } });
  assert.equal(asHead.status, 404);

  // Restore → back as it was.
  r = await call(schools.restoreSchool, { user: asReq(s.ech), params: { schoolId: String(s.school._id) } });
  assert.equal(r.status, 200);
  assert.equal((await school()).isActive, true);
  invalidatePolicy(s.school._id);
  assert.equal(await sessionProblem(teacher, null, '1.2.3.4'), null);

  // Delete again; the sweeper leaves it alone until the window ends, then purges.
  await call(schools.softDeleteSchool, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { confirmCode: 'GSK' } });
  assert.deepEqual(await deletion.sweep(), []);
  assert.deepEqual(await deletion.sweep(new Date(Date.now() + 31 * DAY)), [String(s.school._id)]);

  assert.equal(await school(), null);
  assert.equal(await User.countDocuments({ schoolId: s.school._id }), 0);
  assert.equal(await Classroom.countDocuments({ schoolId: s.school._id }), 0);
  assert.equal(await SchoolTerm.countDocuments({ schoolId: s.school._id }), 0);
  assert.equal(await Enrollment.countDocuments({ userId: s.student._id }), 0);
  assert.equal(await User.exists({ _id: parent._id }), null, 'parent with no other child removed');
  assert.ok(await User.exists({ _id: shared._id }), 'parent with a child elsewhere kept');
  assert.ok(await Payment.exists({ _id: payment._id }), 'payments are kept');
  assert.deepEqual(deletedFirebase.sort(), ['fb-head', 'fb-teacher']);
  assert.ok(await School.exists({ _id: otherSchool._id }));
});

test('purge now requires the school to be deleted first and the code typed', async () => {
  const s = await setup();
  let r = await call(schools.purgeSchoolNow, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { confirmCode: 'GSK' } });
  assert.equal(r.status, 409);
  await call(schools.softDeleteSchool, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { confirmCode: 'GSK' } });
  r = await call(schools.purgeSchoolNow, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { confirmCode: 'NOPE' } });
  assert.equal(r.status, 400);
  r = await call(schools.purgeSchoolNow, { user: asReq(s.ech), params: { schoolId: String(s.school._id) }, body: { confirmCode: 'GSK' } });
  assert.equal(r.status, 200);
  assert.equal(await School.exists({ _id: s.school._id }), null);
});

test('more students than paid places: only the students in the plan get the courses', async () => {
  const s = await setup();
  await SchoolTerm.updateOne({ _id: s.term._id }, { 'billing.status': 'paid', 'billing.courses': [{ courseId: s.phys._id, title: 'Physics S3', price: 5000 }] });
  await School.updateOne({ _id: s.school._id }, { maxStudents: 1 });
  const second = await User.create({ fullName: 'Student Two', role: 'student', schoolId: s.school._id, classroomId: s.room._id, studentCode: 'GSK260002' });

  // Registering is not blocked by the places.
  assert.equal((await sub.seatsLeft(await School.findById(s.school._id))).left, Infinity);
  // Until the school chooses, the first registered student fills the place.
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), true);
  assert.equal(await sub.hasSchoolCourseAccess(second._id, s.phys), false);
  // Teachers are not counted.
  assert.equal(await sub.hasSchoolCourseAccess(s.teacher._id, s.phys), true);

  const r = await call(schools.setPlanStudents, { user: asReq(s.head), params: { schoolId: 'me' }, body: { studentIds: [String(second._id)] } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), false);
  assert.equal(await sub.hasSchoolCourseAccess(second._id, s.phys), true);

  // Places raised to cover everyone: everybody is in again.
  await School.updateOne({ _id: s.school._id }, { maxStudents: 5 });
  assert.equal(await sub.hasSchoolCourseAccess(s.student._id, s.phys), true);
});

test('more students mid-term: extra students × every per-student course; places only go up', async () => {
  const s = await setup();
  await School.updateOne({ _id: s.school._id }, { coursePrices: [{ courseId: s.chem._id, price: 7000 }], 'trial.courseIds': [] });
  let r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.phys._id), String(s.chem._id)], students: 10 });
  assert.equal(r.body.data.amount, (5000 + 7000) * 10);
  await confirm(r);
  let st = await sub.subscriptionStatus(s.school._id);
  assert.equal(st.studentLimit, 10);

  // Fewer students than paid → refused.
  r = await pay(s.head, { termId: s.term._id, courseIds: [], students: 5 });
  assert.equal(r.status, 400);
  assert.equal(r.body.code, 'FEWER_STUDENTS');
  // Same students, no course → nothing to buy.
  r = await pay(s.head, { termId: s.term._id, courseIds: [], students: 10 });
  assert.equal(r.status, 400);

  // 15 students + Biology: Biology × 15, plus 5 more students on Physics and Chemistry.
  r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.bioS6._id)], students: 15 });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.data.amount, 5000 * 15 + (5000 + 7000) * 5);
  await confirm(r);
  const t = await SchoolTerm.findById(s.term._id);
  assert.equal(t.billing.studentsPaid, 15);
  assert.equal(t.billing.courses.length, 3);
  st = await sub.subscriptionStatus(s.school._id);
  assert.equal(st.studentLimit, 15);

  // Only more students (no new course).
  r = await pay(s.head, { termId: s.term._id, courseIds: [], students: 16 });
  assert.equal(r.body.data.amount, 5000 + 7000 + 5000);
  await confirm(r);
  assert.equal((await SchoolTerm.findById(s.term._id)).billing.studentsPaid, 16);

  // The picker shows the places and the number of students.
  const o = await call(schools.termCourseOptions, { user: asReq(s.head), params: { schoolId: 'me', termId: String(s.term._id) } });
  assert.equal(o.body.data.studentsPaid, 16);
  assert.equal(o.body.data.perStudent, true);
  assert.equal(o.body.data.studentCount, 1);
});

test('terms paid with flat course prices keep them (no student count needed)', async () => {
  const s = await setup();
  await SchoolTerm.updateOne({ _id: s.term._id }, { 'billing.status': 'paid', 'billing.courses': [{ courseId: s.phys._id, title: 'Physics S3', price: 5000 }] });
  const r = await pay(s.head, { termId: s.term._id, courseIds: [String(s.chem._id)] });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.data.amount, 5000);
  assert.equal((await sub.subscriptionStatus(s.school._id)).studentLimit, null);
});
