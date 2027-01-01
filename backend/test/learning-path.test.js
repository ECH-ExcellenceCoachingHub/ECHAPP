/**
 * Learning path (2026-12-31): private learners choose School Learning (one
 * class, P4–S6) or Skills & Careers; the course list follows that choice;
 * every course's first lesson is free to try before paying.
 */
const { startDb, stopDb, clearDb, oid, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');

process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-secret';

const User = require('../src/models/User');
const Course = require('../src/models/Course');
require('../src/models/Category'); // populated by the course list
const Section = require('../src/models/Section');
const Lesson = require('../src/models/Lesson');
const Enrollment = require('../src/models/Enrollment');
const auth = require('../src/controllers/auth.controller');
const courses = require('../src/controllers/course.controller');
const lessons = require('../src/controllers/lesson.controller');
const { learningPathUpdate, courseListConditions, freeLessonId } = require('../src/services/learningPath.service');

let restoreLogs;
test.before(async () => { restoreLogs = process.env.DEBUG_LOGS ? () => {} : silenceLogs(); await startDb(); });
test.after(async () => { await stopDb(); restoreLogs(); });
test.beforeEach(async () => { await clearDb(); });

function call(handler, req) {
  return new Promise((resolve, reject) => {
    const res = {
      statusCode: 200,
      status(code) { this.statusCode = code; return this; },
      json(payload) { resolve({ status: this.statusCode, body: payload }); return this; },
      type() { return this; },
      send(payload) { resolve({ status: this.statusCode, body: payload }); return this; },
    };
    Promise.resolve(handler({ params: {}, body: {}, query: {}, headers: {}, ...req }, res)).catch(reject);
  });
}
const asReq = (u) => ({ ...u.toObject(), id: String(u._id), _id: u._id });
const mkUser = (extra = {}) => User.create({ fullName: 'Ama Learner', email: `l${Math.random()}@t.rw`, password: 'secret123', role: 'student', ...extra });
const mkCourse = (title, levels, extra = {}) => Course.create({
  title, description: title, createdBy: oid(), price: 1050, duration: 10, level: 'beginner', isPublished: true,
  schoolAccess: { enabled: levels.length > 0, levels }, ...extra,
});

test('path updates: school needs a class, skills clears it, bad values refused', () => {
  assert.deepEqual(learningPathUpdate(undefined, undefined), {});
  assert.deepEqual(learningPathUpdate('school', 's2'), { set: { learningTrack: 'school', classLevel: 'S2' } });
  assert.deepEqual(learningPathUpdate('skills', 'S2'), { set: { learningTrack: 'skills', classLevel: null } });
  assert.ok(learningPathUpdate('school', undefined).error);
  assert.ok(learningPathUpdate('school', 'P2').error);
  assert.ok(learningPathUpdate('art', undefined).error);
  assert.deepEqual(learningPathUpdate(null, undefined), { set: { learningTrack: null, classLevel: null } });
});

test('profile update saves the path and every user reply carries it', async () => {
  const u = await mkUser();
  let r = await call(auth.updateProfile, { user: asReq(u), body: { learningTrack: 'school', classLevel: 'S2' } });
  assert.equal(r.status, 200);
  assert.equal(r.body.data.learningTrack, 'school');
  assert.equal(r.body.data.classLevel, 'S2');
  r = await call(auth.updateProfile, { user: asReq(u), body: { learningTrack: 'school', classLevel: 'P1' } });
  assert.equal(r.status, 400);
  r = await call(auth.getProfile, { user: asReq(await User.findById(u._id)) });
  assert.equal(r.body.data.classLevel, 'S2');
  r = await call(auth.updateProfile, { user: asReq(u), body: { learningTrack: 'skills', interests: ['Languages'] } });
  assert.equal(r.body.data.learningTrack, 'skills');
  assert.equal(r.body.data.classLevel, null);
});

test('course list: one class, Skills & Careers, topics, with search', async () => {
  const cat = oid();
  await mkCourse('Mathematics S2', ['S2']);
  await mkCourse('Biology S1-S3', ['S1', 'S2', 'S3']);
  await mkCourse('Mathematics P5', ['P5']);
  await mkCourse('English for work', [], { category: cat });
  await mkCourse('Coding basics', []);
  const titles = async (query) => (await call(courses.getCourses, { query })).body.data.courses.map((c) => c.title).sort();

  assert.deepEqual(await titles({ classLevels: 'S2' }), ['Biology S1-S3', 'Mathematics S2']);
  assert.deepEqual(await titles({ classLevels: 'S2', search: 'math' }), ['Mathematics S2']);
  assert.deepEqual(await titles({ track: 'skills' }), ['Coding basics', 'English for work']);
  assert.deepEqual(await titles({ track: 'skills', categories: String(cat) }), ['English for work']);
  assert.equal((await titles({})).length, 5);
  assert.deepEqual(courseListConditions({ classLevels: 'x1;drop' }), []);
});

test('course list for one class: that class\'s own courses come first, newest first inside each group', async () => {
  // Made oldest → newest; shared courses are the newest, so createdAt alone would put them first.
  await mkCourse('History S3', ['S3']);
  await mkCourse('Geography s3', ['S3']);
  await mkCourse('Physics', ['S3']);
  await mkCourse('S3 Chemistry', ['S1', 'S2', 'S3']);
  await mkCourse('English S2', ['S1', 'S2', 'S3']);
  await mkCourse('Kinyarwanda', ['S1', 'S2', 'S3']);
  const all = await Course.find().sort({ _id: 1 });
  for (let i = 0; i < all.length; i++) await Course.collection.updateOne({ _id: all[i]._id }, { $set: { createdAt: new Date(Date.UTC(2026, 0, 1 + i)) } });

  const order = (await call(courses.getCourses, { query: { classLevels: 'S3' } })).body.data.courses.map((c) => c.title);
  assert.deepEqual(order, [
    'S3 Chemistry', 'Geography s3', 'History S3', // named for S3 (newest first)
    'Physics', // S3 only
    'Kinyarwanda', 'English S2', // shared with S1 and S2
  ]);
  // Several classes: the usual newest-first order.
  const many = (await call(courses.getCourses, { query: { classLevels: 'S2,S3' } })).body.data.courses.map((c) => c.title);
  assert.equal(many[0], 'Kinyarwanda');
});

test('first lesson is free: outline marks it, it opens without enrolling, the rest stay locked', async () => {
  const course = await mkCourse('Chemistry S2', ['S2']);
  const s1 = await Section.create({ courseId: course._id, title: 'Atoms', order: 1 });
  const s0 = await Section.create({ courseId: course._id, title: 'Empty intro', order: 0 });
  const l1 = await Lesson.create({ sectionId: s1._id, courseId: course._id, title: 'What is an atom', order: 1, duration: 8 });
  const l2 = await Lesson.create({ sectionId: s1._id, courseId: course._id, title: 'Electrons', order: 2, duration: 9 });
  assert.ok(s0);

  assert.equal(await freeLessonId(course._id), String(l1._id));
  const outline = await call(lessons.getCourseOutline, { params: { courseId: String(course._id) } });
  assert.equal(outline.status, 200);
  assert.equal(outline.body.data.lessonCount, 2);
  assert.equal(outline.body.data.sections.length, 1, 'sections without lessons are left out');
  assert.deepEqual(outline.body.data.sections[0].lessons.map((l) => l.free), [true, false]);
  assert.equal(outline.body.data.sections[0].lessons[0].notes, undefined);

  const learner = await mkUser();
  let r = await call(lessons.getLessonById, { user: asReq(learner), params: { lessonId: String(l1._id) } });
  assert.equal(r.status, 200);
  r = await call(lessons.getLessonById, { user: asReq(learner), params: { lessonId: String(l2._id) } });
  assert.equal(r.status, 403);

  // School accounts don't get it: their school decides their courses.
  const pupil = await mkUser({ schoolId: oid() });
  r = await call(lessons.getLessonById, { user: asReq(pupil), params: { lessonId: String(l1._id) } });
  assert.equal(r.status, 403);

  // Enrolled learners open every lesson as before.
  await Enrollment.create({ userId: learner._id, courseId: course._id });
  r = await call(lessons.getLessonById, { user: asReq(learner), params: { lessonId: String(l2._id) } });
  assert.equal(r.status, 200);

  // Unpublished course: no outline, no free lesson.
  await Course.updateOne({ _id: course._id }, { isPublished: false });
  r = await call(lessons.getCourseOutline, { params: { courseId: String(course._id) } });
  assert.equal(r.status, 404);
  const other = await mkUser();
  r = await call(lessons.getLessonById, { user: asReq(other), params: { lessonId: String(l1._id) } });
  assert.equal(r.status, 403);
});

test('recommendations and search suggestions stay inside the learner\'s path', async () => {
  await mkCourse('Mathematics S2', ['S2']);
  await mkCourse('Mathematics P5', ['P5']);
  await mkCourse('Mathematics for business', []);
  const titles = (r) => (r.body.data.suggestions || r.body.data).map((c) => c.title).sort();

  const s2 = await mkUser({ learningTrack: 'school', classLevel: 'S2' });
  const skills = await mkUser({ learningTrack: 'skills' });
  const none = await mkUser();
  assert.deepEqual(titles(await call(courses.getRecommendedCourses, { user: asReq(s2) })), ['Mathematics S2']);
  assert.deepEqual(titles(await call(courses.getRecommendedCourses, { user: asReq(skills) })), ['Mathematics for business']);
  assert.equal(titles(await call(courses.getRecommendedCourses, { user: asReq(none) })).length, 3);

  assert.deepEqual(titles(await call(courses.suggestCourses, { query: { q: 'math', classLevels: 'S2' } })), ['Mathematics S2']);
  assert.deepEqual(titles(await call(courses.suggestCourses, { query: { q: 'math', track: 'skills' } })), ['Mathematics for business']);
  assert.equal(titles(await call(courses.suggestCourses, { query: { q: 'math' } })).length, 3);
});
