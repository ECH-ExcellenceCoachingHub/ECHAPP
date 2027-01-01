/**
 * Admin gives a learner several courses at once: free trial (no payment),
 * paid outside the app (approved payment), or a payment request.
 */
const { startDb, stopDb, clearDb, oid, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');

const Enrollment = require('../src/models/Enrollment');
const Course = require('../src/models/Course');
const Payment = require('../src/models/Payment');
const User = require('../src/models/User');
const { assignCourses } = require('../src/controllers/admin/courseGrant.controller');
const { fulfillPayment } = require('../src/services/payments/fulfillment.service');

let restoreLogs;
test.before(async () => {
  restoreLogs = silenceLogs();
  await startDb();
  await Enrollment.syncIndexes();
});
test.after(async () => { await stopDb(); restoreLogs(); });
test.beforeEach(clearDb);

function call(handler, { user, params = {}, body = {} }) {
  return new Promise((resolve, reject) => {
    const res = {
      statusCode: 200,
      status(code) { this.statusCode = code; return this; },
      json(payload) { resolve({ status: this.statusCode, body: payload }); return this; },
    };
    Promise.resolve(handler({ user, params, body, query: {} }, res)).catch(reject);
  });
}

const DAY = 864e5;

async function seed() {
  const admin = await User.create({ fullName: 'ECH Admin', email: 'a@x.rw', role: 'admin' });
  const learner = await User.create({ fullName: 'Private Learner', email: 'l@x.rw', phone: '+250788000111', role: 'student' });
  const mk = (title, price) => Course.create({ title, description: title, createdBy: admin._id, price, duration: 10, level: 'beginner', isPublished: true });
  const [maths, physics, chem] = await Promise.all([mk('Maths', 5000), mk('Physics', 7000), mk('Chemistry', 6000)]);
  return { admin: { id: String(admin._id), _id: admin._id, role: 'admin' }, learner, maths, physics, chem };
}

test('trial: several courses at once, no payment, ends after the chosen days', async () => {
  const s = await seed();
  const r = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'trial', trialDays: 7, courseIds: [String(s.maths._id), String(s.physics._id)] } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual(r.body.data.results.map((x) => x.ok), [true, true]);
  assert.equal(await Payment.countDocuments({}), 0);
  const es = await Enrollment.find({ userId: s.learner._id });
  assert.equal(es.length, 2);
  for (const e of es) {
    assert.equal(e.accessGrant.kind, 'trial');
    assert.equal(e.accessGrant.days, 7);
    const left = e.accessExpirationDate - Date.now();
    assert.ok(left > 6.9 * DAY && left <= 7 * DAY, `ends in 7 days, got ${left / DAY}`);
  }
});

test('paid: records one approved payment per course and opens it with no end date', async () => {
  const s = await seed();
  const r = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'paid', paymentMethod: 'mtn_momo', reference: 'MOMO123', courseIds: [String(s.maths._id), String(s.chem._id)] } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const pays = await Payment.find({ userId: s.learner._id }).sort({ amount: 1 });
  assert.deepEqual(pays.map((p) => [p.status, p.amount]), [['approved', 5000], ['approved', 6000]]);
  assert.match(pays[0].adminApproval.adminNotes, /MOMO123/);
  const es = await Enrollment.find({ userId: s.learner._id });
  assert.equal(es.length, 2);
  assert.ok(es.every((e) => e.paymentId && !e.accessExpirationDate && e.accessGrant.kind === 'paid'));

  // Same course again: refused for that course only.
  const again = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'paid', paymentMethod: 'mtn_momo', courseIds: [String(s.maths._id), String(s.physics._id)] } });
  assert.deepEqual(again.body.data.results.map((x) => x.ok), [false, true]);
  assert.equal(await Payment.countDocuments({ userId: s.learner._id }), 3);
});

test('a trial that is paid later loses its end date', async () => {
  const s = await seed();
  await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'trial', trialDays: 3, courseIds: [String(s.maths._id)] } });
  const paid = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'paid', paymentMethod: 'airtel_money', courseIds: [String(s.maths._id)] } });
  assert.equal(paid.body.data.results[0].ok, true, JSON.stringify(paid.body));
  const e = await Enrollment.findOne({ userId: s.learner._id, courseId: s.maths._id });
  assert.equal(e.accessExpirationDate, null);
  assert.equal(e.accessGrant.kind, 'paid');

  // Through the normal approval path too.
  await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'trial', trialDays: 3, courseIds: [String(s.physics._id)] } });
  const p = await Payment.create({ userId: s.learner._id, courseId: s.physics._id, amount: 7000, paymentMethod: 'mtn_momo', transactionId: 'T1', contactInfo: 'x', status: 'approved' });
  await fulfillPayment(p, { actorId: s.admin._id });
  const e2 = await Enrollment.findOne({ userId: s.learner._id, courseId: s.physics._id });
  assert.equal(e2.accessExpirationDate, null);
});

test('request: pending payments, no enrollment yet; validation', async () => {
  const s = await seed();
  const r = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'request', paymentMethod: 'mtn_momo', courseIds: [String(s.maths._id), String(s.physics._id)] } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(await Payment.countDocuments({ status: 'pending' }), 2);
  assert.equal(await Enrollment.countDocuments({ userId: s.learner._id }), 0);

  const noDays = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'trial', courseIds: [String(s.maths._id)] } });
  assert.equal(noDays.status, 400);
  const noMethod = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'paid', courseIds: [String(s.maths._id)] } });
  assert.equal(noMethod.status, 400);
  const none = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'trial', trialDays: 5, courseIds: [] } });
  assert.equal(none.status, 400);
  const missing = await call(assignCourses, { user: s.admin, params: { id: String(oid()) }, body: { mode: 'trial', trialDays: 5, courseIds: [String(s.maths._id)] } });
  assert.equal(missing.status, 404);
});

// ── Course packs (2027-01-01) ───────────────────────────────────────────────
const CourseBundle = require('../src/models/CourseBundle');
const BundlePass = require('../src/models/BundlePass');

async function seedPack(s) {
  // Maths and Physics are P6; Chemistry stays outside the pack.
  await Course.updateMany({ _id: { $in: [s.maths._id, s.physics._id] } }, { $set: { 'schoolAccess.levels': ['P6'] } });
  return CourseBundle.create({
    title: 'Upper primary (P4–P6)', levels: ['P4', 'P5', 'P6'], forPrivate: true, isActive: true,
    pricingPlans: [
      { label: 'Term', price: 5000, durationValue: 3, durationUnit: 'months', isActive: true },
      { label: 'Monthly', price: 2500, durationValue: 1, durationUnit: 'months', isActive: true },
    ],
  });
}

test('pack, paid: one pack payment for the chosen option; its courses open; a course in the pack is not charged again', async () => {
  const s = await seed();
  const pack = await seedPack(s);
  const monthly = pack.pricingPlans.find((p) => p.label === 'Monthly');
  const r = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: {
    mode: 'paid', paymentMethod: 'mtn_momo', reference: 'MOMO9',
    bundles: [{ bundleId: String(pack._id), planId: String(monthly._id) }],
    courseIds: [String(s.maths._id), String(s.chem._id)],
  } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const res = r.body.data.results;
  assert.equal(res[0].bundleId, String(pack._id));
  assert.match(res[0].message, /Monthly · RWF 2,500/);
  assert.ok(res.find((x) => x.title === 'Maths').message === 'Included in the pack');
  assert.ok(res.every((x) => x.ok));

  const pays = await Payment.find({ userId: s.learner._id }).sort({ amount: 1 });
  assert.deepEqual(pays.map((p) => [p.purpose, p.amount]), [['course_bundle', 2500], ['course', 6000]], 'Maths is not charged: it is in the pack');
  const pass = await BundlePass.findOne({ userId: s.learner._id });
  const left = pass.endsAt - Date.now();
  assert.ok(left > 27 * DAY && left < 32 * DAY, 'one month');
  const viaPack = await Enrollment.find({ userId: s.learner._id, viaBundle: pack._id });
  assert.equal(viaPack.length, 2, 'Maths and Physics');

  // Paid again: the month is added after the current end.
  const again = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'paid', paymentMethod: 'mtn_momo', bundles: [{ bundleId: String(pack._id), planId: String(monthly._id) }] } });
  assert.equal(again.body.data.results[0].ok, true);
  const later = await BundlePass.findOne({ userId: s.learner._id });
  assert.ok(later.endsAt - pass.endsAt > 27 * DAY);
});

test('pack, trial and request', async () => {
  const s = await seed();
  const pack = await seedPack(s);
  const t = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'trial', trialDays: 3, bundles: [{ bundleId: String(pack._id) }] } });
  assert.equal(t.status, 200, JSON.stringify(t.body));
  assert.match(t.body.data.results[0].message, /Free trial of 2 courses/);
  assert.equal(await Payment.countDocuments({}), 0);
  assert.equal(await Enrollment.countDocuments({ userId: s.learner._id, 'accessGrant.kind': 'trial' }), 2);

  const q = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'request', paymentMethod: 'airtel_money', bundles: [{ bundleId: String(pack._id) }] } });
  assert.equal(q.body.data.results[0].ok, true);
  const pending = await Payment.findOne({ status: 'pending' });
  assert.equal(pending.purpose, 'course_bundle');
  assert.equal(pending.amount, 2500, 'no option chosen: the cheapest');
  const twice = await call(assignCourses, { user: s.admin, params: { id: String(s.learner._id) }, body: { mode: 'request', paymentMethod: 'airtel_money', bundles: [{ bundleId: String(pack._id) }] } });
  assert.match(twice.body.data.results[0].message, /already open/);

  // Approving the request opens the pack.
  pending.status = 'approved';
  await pending.save();
  await fulfillPayment(pending, { actorId: s.admin._id });
  assert.ok(await BundlePass.exists({ userId: s.learner._id, bundleId: pack._id }));
});
