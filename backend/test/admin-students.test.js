/**
 * Admin Students list: MongoDB is the only source (no 1000-user Firebase
 * ceiling), school/private filters, student-code search, the analytics total
 * no longer double counts, and toggle/delete reach the Firebase account by its
 * uid when the list hands over a MongoDB id.
 */
const { startDb, stopDb, clearDb, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');

const fb = { calls: [], users: [] };
const fakeAuth = {
  updateUser: async (uid, update) => { fb.calls.push(['updateUser', uid, update]); },
  deleteUser: async (uid) => { fb.calls.push(['deleteUser', uid]); },
  // Pages of 1000, like the real SDK.
  listUsers: async (max = 1000, token) => {
    const start = token ? Number(token) : 0;
    const users = fb.users.slice(start, start + max);
    const next = start + max < fb.users.length ? String(start + max) : undefined;
    return { users, pageToken: next };
  },
};
const fbPath = require.resolve('../src/config/firebase');
require.cache[fbPath] = { id: fbPath, filename: fbPath, loaded: true, exports: { auth: () => fakeAuth } };

const mongoose = require('mongoose');
const User = require('../src/models/User');
const School = require('../src/models/School');
const adminCtl = require('../src/controllers/admin.controller');

let restoreLogs;
test.before(async () => {
  restoreLogs = silenceLogs();
  await startDb();
  await User.syncIndexes();
});
test.after(async () => { delete require.cache[fbPath]; await stopDb(); restoreLogs(); });
test.beforeEach(async () => { await clearDb(); fb.calls = []; fb.users = []; });

function call(handler, req) {
  return new Promise((resolve, reject) => {
    const res = {
      statusCode: 200,
      status(code) { this.statusCode = code; return this; },
      json(payload) { resolve({ status: this.statusCode, body: payload }); return this; },
    };
    Promise.resolve(handler({ params: {}, body: {}, query: {}, ...req }, res)).catch(reject);
  });
}

async function seed() {
  const schoolId = new mongoose.Types.ObjectId();
  await School.collection.insertOne({ _id: schoolId, name: 'Green Hills', code: 'GHS' });
  const priv = await User.create({ fullName: 'Private Pat', email: 'pat@x.rw', password: 'secret123', role: 'student', firebaseUid: 'fb-pat' });
  const kid = await User.create({ fullName: 'School Sam', role: 'student', schoolId, studentCode: 'GHS260001' });
  await User.create({ fullName: 'Teacher Tom', email: 'tom@x.rw', password: 'secret123', role: 'instructor' });
  return { schoolId, priv, kid };
}

test('lists students from MongoDB with school names, filters and student-code search', async () => {
  const { schoolId, priv, kid } = await seed();

  const all = await call(adminCtl.getStudents, { query: { source: 'firebase' } });
  assert.equal(all.status, 200);
  assert.equal(all.body.data.total, 2, 'instructors are not students');
  assert.equal(all.body.data.source, 'mongodb');
  const sam = all.body.data.students.find((s) => String(s.id) === String(kid._id));
  assert.equal(sam.schoolName, 'Green Hills');
  assert.equal(String(sam.schoolId), String(schoolId), 'schoolId stays a plain id');
  assert.equal(sam.password, undefined);

  const school = await call(adminCtl.getStudents, { query: { type: 'school' } });
  assert.deepEqual(school.body.data.students.map((s) => String(s.id)), [String(kid._id)]);
  const privOnly = await call(adminCtl.getStudents, { query: { type: 'private' } });
  assert.deepEqual(privOnly.body.data.students.map((s) => String(s.id)), [String(priv._id)]);

  const byCode = await call(adminCtl.getStudents, { query: { search: 'ghs2600' } });
  assert.equal(byCode.body.data.total, 1);
  assert.equal(byCode.body.data.students[0].fullName, 'School Sam');
});

test('pages in the database past any 1000-user limit', async () => {
  await User.insertMany(Array.from({ length: 1205 }, (_, i) => ({ fullName: `S${i}`, role: 'student', email: `s${i}@x.rw` })));
  const last = await call(adminCtl.getStudents, { query: { page: '13', limit: '100' } });
  assert.equal(last.body.data.total, 1205);
  assert.equal(last.body.data.totalPages, 13);
  assert.equal(last.body.data.students.length, 5);
});

test('analytics counts each student once', async () => {
  await seed();
  // Same people also exist in Firebase; they must not be added again.
  fb.users = [{ uid: 'fb-pat', customClaims: { role: 'student' } }];
  const r = await call(adminCtl.getStudentAnalytics, {});
  assert.equal(r.status, 200);
  assert.equal(r.body.data.totalStudents, 2);
});

test('toggle and delete reach the Firebase account by uid when given a MongoDB id', async () => {
  const { priv } = await seed();
  const t = await call(adminCtl.toggleStudentStatus, { params: { id: String(priv._id) }, body: { disabled: true } });
  assert.equal(t.status, 200);
  assert.deepEqual(fb.calls[0], ['updateUser', 'fb-pat', { disabled: true }]);
  assert.equal((await User.findById(priv._id)).isActive, false);

  const d = await call(adminCtl.deleteStudent, { params: { id: String(priv._id) } });
  assert.equal(d.status, 200);
  assert.deepEqual(fb.calls[1], ['deleteUser', 'fb-pat']);
  assert.equal(await User.findById(priv._id), null);
});

test('sync walks every Firebase page and never changes an existing role', async () => {
  const head = await User.create({ fullName: 'Head', email: 'head@x.rw', password: 'secret123', role: 'school_admin', firebaseUid: 'fb-head' });
  fb.users = Array.from({ length: 1001 }, (_, i) => ({ uid: `u${i}`, displayName: `U${i}`, email: `u${i}@x.rw`, providerData: [], customClaims: {} }));
  fb.users.push({ uid: 'fb-head', displayName: 'Someone Else', email: 'head@x.rw', providerData: [], customClaims: {} });
  const r = await call(adminCtl.manualSyncAllUsers, {});
  assert.equal(r.status, 200);
  assert.equal(r.body.data.totalUsers, 1002);
  const after = await User.findById(head._id);
  assert.equal(after.role, 'school_admin');
  assert.equal(after.fullName, 'Head');
  assert.ok(await User.findOne({ firebaseUid: 'u1000' }), 'user on the second page was synced');
});
