/**
 * Course packs (2026-12-29): several courses at one price.
 *   admin    creates packs by class level (+ hand-picked courses), validation, preview
 *   private  buys a pack option → every course of the pack until the end date;
 *            courses added later join running passes; renewal extends; access
 *            the learner already has is never shortened; one reminder per pack
 *   schools  buy a pack per student per term → every pack course covered for
 *            students of matching classes; more students later adds the pack price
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
Object.defineProperty(admin, 'messaging', { configurable: true, writable: true, value: () => ({ send: async () => 'ok', sendEachForMulticast: async () => ({ successCount: 0, failureCount: 0, responses: [] }) }) });

const User = require('../src/models/User');
const School = require('../src/models/School');
const SchoolTerm = require('../src/models/SchoolTerm');
const Classroom = require('../src/models/Classroom');
const Course = require('../src/models/Course');
const Payment = require('../src/models/Payment');
const Enrollment = require('../src/models/Enrollment');
const Notification = require('../src/models/Notification');
const CourseBundle = require('../src/models/CourseBundle');
const BundlePass = require('../src/models/BundlePass');
const bundleCtl = require('../src/controllers/bundle.controller');
const ctl = require('../src/controllers/checkout.controller');
const checkout = require('../src/services/payments/checkout.service');
const schools = require('../src/controllers/school/schools.controller');
const sub = require('../src/services/school/subscription.service');
const bundles = require('../src/services/bundles.service');
const expiry = require('../src/services/course-expiration.service');

const gw = { status: {} };
const realFetch = global.fetch;
let restoreLogs;
test.before(async () => {
  restoreLogs = process.env.DEBUG_LOGS ? () => {} : silenceLogs();
  await startDb();
  for (const m of [User, Payment, BundlePass, Enrollment]) await m.syncIndexes();
  global.fetch = async (url, opts) => {
    const body = JSON.parse(opts.body);
    let reply;
    if (url.endsWith('/api2/pay')) reply = { status: 200, data: { transaction_id: 'TX-' + body.req_ref.slice(0, 6) } };
    else if (url.endsWith('/api2/verify')) reply = { status: 200, data: { status: gw.status[body.req_ref] || 'PENDING', transaction_id: 'MTN-9' } };
    else reply = { status: 404 };
    return { ok: true, status: 200, text: async () => JSON.stringify(reply) };
  };
});
test.after(async () => { global.fetch = realFetch; await stopDb(); restoreLogs(); });
test.beforeEach(async () => { await clearDb(); gw.status = {}; });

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
const PLANS = [{ label: 'Monthly', price: 10000, durationValue: 1, durationUnit: 'months' }, { label: 'Lifetime', price: 60000, durationValue: null }];

async function seed() {
  const ech = await User.create({ fullName: 'ECH Admin', email: 'ech@x.rw', role: 'admin' });
  const learner = await User.create({ fullName: 'Learner', email: 'l@x.rw', role: 'student', phone: '0788000111' });
  const p4 = await mkCourse('Maths P4', ['P4']);
  const p5 = await mkCourse('English P5', ['P5']);
  const s1 = await mkCourse('Physics S1', ['S1']);
  const extra = await mkCourse('Coding for kids', []);
  return { ech, learner, p4, p5, s1, extra };
}

async function makePack(s, body = {}) {
  const r = await call(bundleCtl.create, { user: asReq(s.ech), body: { title: 'Upper primary', levels: ['p4', 'P5', 'P6'], courseIds: [String(s.extra._id)], pricingPlans: PLANS, forPrivate: true, forSchools: true, schoolPricePerStudent: 3000, ...body } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.data;
}

async function buy(user, body) {
  const r = await call(ctl.start, { user: asReq(user), body: { purpose: 'course_bundle', paymentMethod: 'mtn_momo', phone: '0788000111', ...body } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  const reference = r.body.data.reference;
  gw.status[reference] = 'SUCCESSFUL';
  await Payment.collection.updateOne({ 'gateway.reference': reference }, { $set: { 'gateway.lastCheckedAt': null } });
  await checkout.sweep();
  return Payment.findOne({ 'gateway.reference': reference });
}

test('admin creates a pack by class level; it holds the level courses plus hand-picked ones', async () => {
  const s = await seed();
  let r = await call(bundleCtl.create, { user: asReq(s.ech), body: { title: 'Empty', pricingPlans: PLANS } });
  assert.equal(r.status, 400);
  assert.match(r.body.message, /levels or courses/);
  r = await call(bundleCtl.create, { user: asReq(s.ech), body: { title: 'No price', levels: ['P4'], forSchools: true } });
  assert.equal(r.status, 400);

  const pack = await makePack(s);
  assert.deepEqual(pack.levels, ['P4', 'P5', 'P6']);
  assert.equal(pack.courseCount, 3);
  assert.equal(pack.price, 10000, 'from the cheapest option');

  r = await call(bundleCtl.preview, { user: asReq(s.ech), body: { levels: ['S1'] } });
  assert.equal(r.body.data.courseCount, 1);

  r = await call(bundleCtl.getOne, { user: asReq(s.learner), params: { id: pack.id } });
  assert.deepEqual(r.body.data.courses.map((c) => c.title).sort(), ['Coding for kids', 'English P5', 'Maths P4']);
  assert.equal(r.body.data.separatePrice, 27000);
  assert.deepEqual(r.body.data.levelCounts, { P4: 1, P5: 1, P6: 0 }, 'courses of each class, for "All P6 courses"');
  r = await call(bundleCtl.list, { user: asReq(s.learner), query: {} });
  assert.deepEqual(r.body.data.bundles.find((b) => b.id === pack.id).levelCounts, { P4: 1, P5: 1, P6: 0 });

  r = await call(bundleCtl.list, { user: asReq(s.learner), query: { courseId: String(s.p4._id) } });
  assert.deepEqual(r.body.data.bundles.map((b) => b.title), ['Upper primary']);
  r = await call(bundleCtl.list, { user: asReq(s.learner), query: { courseId: String(s.s1._id) } });
  assert.equal(r.body.data.bundles.length, 0);
});

test('a learner buys a pack: every course opens until the end; later courses join; renewal extends', async () => {
  const s = await seed();
  const pack = await makePack(s);
  // Already owns one course for life: never shortened.
  await Enrollment.create({ userId: s.learner._id, courseId: s.p5._id, completionStatus: 'in-progress', paymentId: oid() });

  const monthly = pack.pricingPlans.find((p) => p.label === 'Monthly');
  const pay = await buy(s.learner, { bundleId: pack.id, planId: monthly.id });
  assert.equal(pay.status, 'completed');
  assert.equal(pay.amount, 10000);
  const pass = await BundlePass.findOne({ userId: s.learner._id });
  assert.ok(pass.endsAt > new Date(Date.now() + 27 * DAY));

  const e4 = await Enrollment.findOne({ userId: s.learner._id, courseId: s.p4._id });
  assert.equal(e4.accessExpirationDate.getTime(), pass.endsAt.getTime());
  assert.equal(String(e4.viaBundle), pack.id);
  const e5 = await Enrollment.findOne({ userId: s.learner._id, courseId: s.p5._id });
  assert.equal(e5.accessExpirationDate, null, 'lifetime access kept');
  assert.ok(await Enrollment.exists({ userId: s.learner._id, courseId: s.extra._id }));
  assert.ok(!(await Enrollment.exists({ userId: s.learner._id, courseId: s.s1._id })));

  // A new P6 course joins the running pass.
  const p6 = await mkCourse('Science P6', ['P6']);
  const synced = await bundles.syncCourse(p6._id);
  assert.equal(synced, 1, 'synced');
  const e6 = await Enrollment.findOne({ userId: s.learner._id, courseId: p6._id });
  assert.equal(e6.accessExpirationDate.getTime(), pass.endsAt.getTime());

  // Renewing before the end adds a month to the end, for every course.
  const before = pass.endsAt;
  await buy(s.learner, { bundleId: pack.id, planId: monthly.id });
  const renewed = await BundlePass.findOne({ userId: s.learner._id });
  assert.ok(renewed.endsAt > new Date(before.getTime() + 27 * DAY));
  const e4b = await Enrollment.findOne({ userId: s.learner._id, courseId: s.p4._id });
  assert.equal(e4b.accessExpirationDate.getTime(), renewed.endsAt.getTime());

  // Lifetime option: then nothing more to buy.
  const life = pack.pricingPlans.find((p) => p.label === 'Lifetime');
  await buy(s.learner, { bundleId: pack.id, planId: life.id });
  assert.equal((await BundlePass.findOne({ userId: s.learner._id })).endsAt, null);
  assert.equal((await Enrollment.findOne({ userId: s.learner._id, courseId: s.p4._id })).accessExpirationDate, null);
  const again = await call(ctl.start, { user: asReq(s.learner), body: { purpose: 'course_bundle', bundleId: pack.id, paymentMethod: 'mtn_momo', phone: '0788000111' } });
  assert.equal(again.status, 400);
});

test('one reminder for the whole pack, not one per course', async () => {
  const s = await seed();
  const pack = await makePack(s);
  await buy(s.learner, { bundleId: pack.id, planId: pack.pricingPlans[0].id });
  const soon = new Date(Date.now() + 3 * DAY);
  await BundlePass.updateOne({}, { endsAt: soon });
  await Enrollment.updateMany({ viaBundle: { $ne: null } }, { accessExpirationDate: soon });
  await Notification.deleteMany({});
  const r = await expiry.checkExpiredEnrollments();
  assert.equal(r.warned, 1);
  const n = await Notification.find({ userId: s.learner._id });
  assert.equal(n.length, 1);
  assert.match(n[0].message, /Upper primary \(course pack\)/);
  assert.equal((await expiry.checkExpiredEnrollments()).warned, 0, 'not twice');
});

test('a school pays a pack per student for the term: every pack course is covered for matching classes', async () => {
  const s = await seed();
  const pack = await makePack(s);
  const school = await School.create({ name: 'EP Kigali', code: 'EPK', billingModel: 'per_course', pricePerCoursePerTerm: 2000, trial: { courseLimit: 0, days: 0, startsAt: new Date(Date.now() - 90 * DAY) } });
  const head = await User.create({ fullName: 'Head', email: 'h@x.rw', role: 'school_admin', schoolId: school._id });
  const room = await Classroom.create({ schoolId: school._id, academicYear: '2026', level: 'P4', name: 'P4 A' });
  const kid = await User.create({ fullName: 'Kid', role: 'student', schoolId: school._id, classroomId: room._id, studentCode: 'EPK260001' });
  const term = await SchoolTerm.create({ schoolId: school._id, academicYear: '2026', term: 1, startDate: new Date(Date.now() - DAY), endDate: new Date(Date.now() + 60 * DAY), billing: { model: 'per_course' } });

  let r = await call(schools.termCourseOptions, { user: asReq(head), params: { schoolId: 'me', termId: String(term._id) } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const offered = r.body.data.bundles.find((b) => b.id === pack.id);
  assert.equal(offered.price, 3000);
  assert.equal(offered.courseCount, 2, 'only courses offered to schools (not the hand-picked private one)');
  assert.equal(offered.fitsSchool, true);

  // Pack + a course inside it: the course is not charged twice.
  r = await call(ctl.start, { user: asReq(head), body: { purpose: 'school_term', schoolId: 'me', termId: String(term._id), bundleIds: [pack.id], courseIds: [String(s.p4._id)], students: 10, paymentMethod: 'mtn_momo', phone: '0788000111' } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.data.amount, 30000);
  const reference = r.body.data.reference;
  gw.status[reference] = 'SUCCESSFUL';
  await Payment.collection.updateOne({ 'gateway.reference': reference }, { $set: { 'gateway.lastCheckedAt': null } });
  await checkout.sweep();
  assert.equal((await Payment.findOne({ 'gateway.reference': reference })).status, 'completed');

  const t = await SchoolTerm.findById(term._id);
  assert.equal(t.billing.bundles.length, 1);
  assert.equal(t.billing.studentsPaid, 10);
  assert.equal(await sub.hasSchoolCourseAccess(kid._id, await Course.findById(s.p4._id).lean()), true);
  assert.equal(await sub.hasSchoolCourseAccess(kid._id, await Course.findById(s.s1._id).lean()), false);

  // A new P4 course is covered without paying again.
  const later = await mkCourse('Kinyarwanda P4', ['P4']);
  assert.equal(await sub.hasSchoolCourseAccess(kid._id, later.toObject()), true);

  r = await call(schools.termCourseOptions, { user: asReq(head), params: { schoolId: 'me', termId: String(term._id) } });
  assert.equal(r.body.data.bundles.find((b) => b.id === pack.id).paid, true);
  assert.equal(r.body.data.courses.find((c) => c.id === String(s.p4._id)).paidInPack, 'Upper primary');

  // Buying the same pack again is refused; more students later pay the pack for the extra ones.
  r = await call(ctl.start, { user: asReq(head), body: { purpose: 'school_term', schoolId: 'me', termId: String(term._id), bundleIds: [pack.id], courseIds: [], students: 10, paymentMethod: 'mtn_momo', phone: '0788000111' } });
  assert.equal(r.status, 409);
  r = await call(ctl.start, { user: asReq(head), body: { purpose: 'school_term', schoolId: 'me', termId: String(term._id), courseIds: [], students: 15, paymentMethod: 'mtn_momo', phone: '0788000111' } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  assert.equal(r.body.data.amount, 15000, '5 more students × 3000');
});

test('a pack already sold is switched off, not deleted', async () => {
  const s = await seed();
  const pack = await makePack(s);
  await buy(s.learner, { bundleId: pack.id, planId: pack.pricingPlans[0].id });
  const r = await call(bundleCtl.remove, { user: asReq(s.ech), params: { id: pack.id } });
  assert.equal(r.body.data.removed, false);
  assert.equal((await CourseBundle.findById(pack.id)).isActive, false);
  assert.ok(await Enrollment.exists({ userId: s.learner._id, courseId: s.p4._id }), 'learners keep what they paid for');
});
