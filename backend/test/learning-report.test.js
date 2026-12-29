/**
 * School learning report: study-time heartbeats (school vs home on the
 * parent's phone), parent study credited to the child, and the per-class /
 * per-student report for the super admin and the school admin.
 */
const { startDb, stopDb, clearDb, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');
const mongoose = require('mongoose');

// Course access is decided by the billing rules elsewhere; here a set of
// students simply "has" the course.
const allowed = new Set();
const subscription = require('../src/services/school/subscription.service');
subscription.hasSchoolCourseAccess = async (userId) => allowed.has(String(userId));

const User = require('../src/models/User');
const Enrollment = require('../src/models/Enrollment');
const LearningDay = require('../src/models/LearningDay');
const enrollmentCtl = require('../src/controllers/enrollment.controller');
const report = require('../src/controllers/school/learningReport.controller');
const activity = require('../src/services/learning/activity.service');

let restoreLogs;
test.before(async () => {
  restoreLogs = silenceLogs();
  await startDb();
  await Promise.all([User.syncIndexes(), LearningDay.syncIndexes()]);
});
test.after(async () => { await stopDb(); restoreLogs(); });
test.beforeEach(async () => { await clearDb(); allowed.clear(); activity._termCache.clear(); });

function call(handler, req) {
  const headers = Object.fromEntries(Object.entries(req.headers || {}).map(([k, v]) => [k.toLowerCase(), v]));
  return new Promise((resolve, reject) => {
    const res = {
      statusCode: 200,
      status(code) { this.statusCode = code; return this; },
      headers: {},
      json(payload) { resolve({ status: this.statusCode, body: payload }); return this; },
      set(k, v) { this.headers[k.toLowerCase()] = v; return this; },
      send(text) { resolve({ status: this.statusCode, text, headers: this.headers }); return this; },
    };
    Promise.resolve(handler({ params: {}, body: {}, query: {}, get: (h) => headers[h.toLowerCase()], ...req }, res)).catch(reject);
  });
}

const oid = () => new mongoose.Types.ObjectId();

async function seed() {
  const schoolId = oid();
  const classId = oid();
  const termId = oid();
  const courseId = oid();
  const lessonIds = [oid(), oid(), oid(), oid()];
  const sectionId = oid();
  const db = mongoose.connection.db;
  await db.collection('schools').insertOne({ _id: schoolId, name: 'Green Hills', code: 'GHS' });
  await db.collection('classrooms').insertOne({ _id: classId, schoolId, academicYear: '2026', level: 'S3', stream: 'A', name: 'S3 A', isActive: true });
  const now = Date.now();
  await db.collection('schoolterms').insertOne({ _id: termId, schoolId, academicYear: '2026', term: 3, startDate: new Date(now - 30 * 86400000), endDate: new Date(now + 30 * 86400000) });
  await db.collection('courses').insertOne({ _id: courseId, title: 'Physics S3', schoolAccess: { enabled: true, levels: ['S3'] } });
  await db.collection('sections').insertOne({ _id: sectionId, courseId, title: 'Motion', order: 1 });
  await db.collection('lessons').insertMany(lessonIds.map((_id, i) => ({ _id, courseId, sectionId, title: `L${i + 1}`, order: i + 1 })));

  const kid = await User.create({ fullName: 'Amina K', role: 'student', schoolId, classroomId: classId, studentCode: 'GHS260001' });
  const other = await User.create({ fullName: 'Bosco M', role: 'student', schoolId, classroomId: classId, studentCode: 'GHS260002' });
  const parent = await User.create({ fullName: 'Parent P', role: 'parent', phone: '0788000001' });
  await User.updateOne({ _id: kid._id }, { guardians: [{ name: 'Parent P', phone: '0788000001', userId: parent._id }] });
  const admin = await User.create({ fullName: 'Boss', email: 'boss@ech.rw', password: 'secret123', role: 'admin' });
  allowed.add(String(kid._id));
  allowed.add(String(other._id));
  return { schoolId, classId, termId, courseId, lessonIds, sectionId, kid, other, parent, admin };
}

test('a school student\'s heartbeat counts as study at school for this term and class', async () => {
  const s = await seed();
  const r = await call(enrollmentCtl.recordLearningActivity, { user: s.kid, body: { courseId: String(s.courseId), seconds: 60 } });
  assert.equal(r.status, 200);
  // A stalled client can't report a backlog.
  await call(enrollmentCtl.recordLearningActivity, { user: s.kid, body: { courseId: String(s.courseId), seconds: 5000 } });
  const day = await LearningDay.findOne({ userId: s.kid._id });
  assert.equal(day.seconds, 60 + activity.MAX_HEARTBEAT_SECONDS);
  assert.equal(day.bySource.school, day.seconds);
  assert.equal(String(day.termId), String(s.termId));
  assert.equal(String(day.classroomId), String(s.classId));
});

test('a parent studying at home is credited to the child', async () => {
  const s = await seed();
  const r = await call(enrollmentCtl.recordLearningActivity, {
    user: s.parent, headers: { 'X-ECH-For-Student': String(s.kid._id) }, body: { courseId: String(s.courseId), seconds: 90 },
  });
  assert.equal(r.body.data.learnerId, String(s.kid._id));
  assert.equal(r.body.data.source, 'home');
  const day = await LearningDay.findOne({ userId: s.kid._id });
  assert.equal(day.bySource.home, 90);
  assert.equal(await LearningDay.countDocuments({ userId: s.parent._id }), 0);
});

test('a parent with two children on the same course and no hint records nothing', async () => {
  const s = await seed();
  await User.updateOne({ _id: s.other._id }, { guardians: [{ name: 'Parent P', userId: s.parent._id }] });
  const r = await call(enrollmentCtl.recordLearningActivity, { user: s.parent, body: { courseId: String(s.courseId), seconds: 60 } });
  assert.equal(r.status, 200);
  assert.equal(r.body.data.recorded, 0);
  assert.equal(await LearningDay.countDocuments({}), 0);
});

test('lessons a parent completes at home show on the child\'s own progress', async () => {
  const s = await seed();
  const mine = await Enrollment.create({ userId: s.parent._id, courseId: s.courseId });
  const r = await call(enrollmentCtl.updateEnrollmentProgress, {
    user: s.parent, headers: { 'X-ECH-For-Student': String(s.kid._id) },
    params: { id: String(mine._id) }, body: { lessonId: String(s.lessonIds[0]), completed: true },
  });
  assert.equal(r.status, 200);
  const childEnrollment = await Enrollment.findOne({ userId: s.kid._id, courseId: s.courseId });
  assert.ok(childEnrollment, 'the child got an enrollment');
  assert.deepEqual(childEnrollment.completedLessons.map(String), [String(s.lessonIds[0])]);
  assert.equal(childEnrollment.progress, 25);
  const day = await LearningDay.findOne({ userId: s.kid._id });
  assert.equal(day.lessonsCompleted, 1);
});

test('the school report lists each student with time at school and at home', async () => {
  const s = await seed();
  await call(enrollmentCtl.recordLearningActivity, { user: s.kid, body: { courseId: String(s.courseId), seconds: 120 } });
  await call(enrollmentCtl.recordLearningActivity, { user: s.parent, headers: { 'X-ECH-For-Student': String(s.kid._id) }, body: { courseId: String(s.courseId), seconds: 60 } });
  await Enrollment.create({ userId: s.kid._id, courseId: s.courseId, progress: 50, completedLessons: s.lessonIds.slice(0, 2), completionStatus: 'in-progress' });

  const r = await call(report.list, { user: s.admin, params: { schoolId: String(s.schoolId) }, query: { classId: String(s.classId) } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  const d = r.body.data;
  assert.equal(d.term.id, String(s.termId));
  assert.equal(d.summary.students, 2);
  assert.equal(d.summary.activeStudents, 1);
  assert.equal(d.summary.totalSeconds, 180);
  const amina = d.students.find((x) => x.id === String(s.kid._id));
  assert.equal(amina.className, 'S3 A');
  assert.equal(amina.schoolSeconds, 120);
  assert.equal(amina.homeSeconds, 60);
  assert.equal(amina.coursesStarted, 1);
  assert.equal(amina.averageProgress, 50);
  const bosco = d.students.find((x) => x.id === String(s.other._id));
  assert.equal(bosco.seconds, 0);
  assert.equal(bosco.coursesStarted, 0);

  const one = await call(report.student, { user: s.admin, params: { schoolId: String(s.schoolId), userId: String(s.kid._id) } });
  assert.equal(one.status, 200, JSON.stringify(one.body));
  const c = one.body.data.courses[0];
  assert.equal(c.title, 'Physics S3');
  assert.equal(c.seconds, 180);
  assert.equal(c.progress, 50);
  assert.equal(c.totalLessons, 4);
  assert.equal(c.chapters[0].title, 'Motion');
  assert.equal(one.body.data.days.length, 1);
});

test('a school admin cannot read another school\'s report', async () => {
  const s = await seed();
  const otherHead = await User.create({ fullName: 'Head', email: 'h@x.rw', password: 'secret123', role: 'school_admin', schoolId: oid() });
  const r = await call(report.list, { user: otherHead, params: { schoolId: String(s.schoolId) } });
  assert.equal(r.status, 403);
});

test('the report downloads as CSV (one row per student, formulas neutralised)', async () => {
  const s = await seed();
  await User.updateOne({ _id: s.other._id }, { fullName: '=HYPERLINK("x")' });
  await call(enrollmentCtl.recordLearningActivity, { user: s.kid, body: { courseId: String(s.courseId), seconds: 120 } });
  const r = await call(report.list, { user: s.admin, params: { schoolId: String(s.schoolId) }, query: { format: 'csv' } });
  assert.equal(r.status, 200);
  assert.match(r.headers['content-type'], /text\/csv/);
  assert.match(r.headers['content-disposition'], /Green_Hills_learning_Term_3_2026\.csv/);
  const lines = r.text.replace(/^\uFEFF/, '').split('\r\n');
  assert.equal(lines.length, 3);
  assert.match(lines[0], /^Student,Student code,Class/);
  const amina = lines.find((l) => l.startsWith('Amina K'));
  assert.ok(amina.includes(',S3 A,'), amina);
  assert.ok(amina.split(',')[6] === '2', amina); // 120 s = 2 minutes
  assert.ok(lines.some((l) => l.startsWith('"\'=HYPERLINK(""x"")"')), lines.join('\n'));
});

test('a class teacher sees the report of their own class only', async () => {
  const s = await seed();
  const teacher = await User.create({ fullName: 'Teacher T', email: 't@x.rw', password: 'secret123', role: 'instructor', schoolId: s.schoolId });
  const otherClass = oid();
  await mongoose.connection.db.collection('classrooms').insertOne({ _id: otherClass, schoolId: s.schoolId, academicYear: '2026', level: 'S1', stream: 'A', name: 'S1 A', isActive: true });
  const outsider = await User.create({ fullName: 'Chantal U', role: 'student', schoolId: s.schoolId, classroomId: otherClass, studentCode: 'GHS260003' });

  // Not a class teacher yet: refused.
  let r = await call(report.list, { user: teacher, params: { schoolId: 'me' } });
  assert.equal(r.status, 403);

  await mongoose.connection.db.collection('classrooms').updateOne({ _id: s.classId }, { $set: { classTeacherId: teacher._id } });
  r = await call(report.list, { user: teacher, params: { schoolId: 'me' } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual(r.body.data.students.map((x) => x.fullName).sort(), ['Amina K', 'Bosco M']);
  assert.deepEqual(r.body.data.classes.map((c) => c.name), ['S3 A']);

  r = await call(report.list, { user: teacher, params: { schoolId: 'me' }, query: { classId: String(otherClass) } });
  assert.equal(r.status, 403);
  r = await call(report.student, { user: teacher, params: { schoolId: 'me', userId: String(outsider._id) } });
  assert.equal(r.status, 404);
  r = await call(report.student, { user: teacher, params: { schoolId: 'me', userId: String(s.kid._id) } });
  assert.equal(r.status, 200);
});
