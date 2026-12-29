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
