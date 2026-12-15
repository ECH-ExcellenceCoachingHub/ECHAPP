/**
 * Who is learning, and where: turns the signed-in account into the learner
 * that study time and lesson completions should count for.
 *
 *   school student -> themselves, source 'school'
 *   parent         -> their child (studying at home on the parent's phone),
 *                     source 'home'; the child is the one named in the
 *                     X-ECH-For-Student header, or the only child who has the
 *                     course
 *   anyone else    -> themselves, source 'private'
 *
 * The app sends a heartbeat every minute while a lesson is open; time goes
 * into LearningDay (one row per learner, course and Kigali day).
 */
const mongoose = require('mongoose');
const User = require('../../models/User');
const Course = require('../../models/Course');
const Lesson = require('../../models/Lesson');
const Enrollment = require('../../models/Enrollment');
const SchoolTerm = require('../../models/SchoolTerm');
const LearningDay = require('../../models/LearningDay');
const { hasSchoolCourseAccess } = require('../school/subscription.service');

const MAX_HEARTBEAT_SECONDS = 120;
const KIGALI_OFFSET_MS = 2 * 3600 * 1000;
const idStr = (v) => String(v?._id || v || '');
const isId = (v) => /^[a-f0-9]{24}$/i.test(String(v || ''));

/** "YYYY-MM-DD" in Kigali time (UTC+2, no daylight saving). */
const kigaliDay = (date = new Date()) => new Date(date.getTime() + KIGALI_OFFSET_MS).toISOString().slice(0, 10);

// The current term changes a few times a year; don't look it up every minute.
const termCache = new Map();
async function currentTermId(schoolId, now = new Date()) {
  if (!schoolId) return null;
  const key = idStr(schoolId);
  const hit = termCache.get(key);
  if (hit && hit.until > now.getTime()) return hit.termId;
  const term = await SchoolTerm.findOne({ schoolId, startDate: { $lte: now }, endDate: { $gte: now } }).select('_id').lean();
  const termId = term?._id || null;
  termCache.set(key, { termId, until: now.getTime() + 10 * 60 * 1000 });
  return termId;
}

/** The child a parent is studying for, or null. */
async function childForParent(parent, course, hintId) {
  const children = await User.find({ role: 'student', 'guardians.userId': parent._id })
    .select('_id schoolId classroomId isActive').limit(20).lean();
  if (!children.length) return null;
  if (hintId && isId(hintId)) {
    const hinted = children.find((c) => idStr(c._id) === String(hintId));
    if (hinted && (await hasSchoolCourseAccess(hinted._id, course))) return hinted;
  }
  const withCourse = [];
  for (const child of children) {
    if (await hasSchoolCourseAccess(child._id, course)) withCourse.push(child);
  }
  // Two children with the same course and no hint: don't guess.
  return withCourse.length === 1 ? withCourse[0] : null;
}

/**
 * The learner the caller's study counts for.
 * Returns { learner: {_id, schoolId, classroomId}, source, forChild } or null
 * (a parent whose child can't be told apart).
 */
async function resolveLearner(user, course, hintId) {
  if (user.role === 'parent') {
    const child = await childForParent(user, course, hintId);
    return child ? { learner: child, source: 'home', forChild: true } : null;
  }
  const source = user.role === 'student' && user.schoolId ? 'school' : 'private';
  return { learner: user, source, forChild: false };
}

async function addToDay({ learner, source }, courseId, { seconds = 0, lessonsCompleted = 0, lessonId = null } = {}) {
  const now = new Date();
  const schoolId = learner.schoolId || null;
  const inc = {};
  if (seconds > 0) { inc.seconds = seconds; inc[`bySource.${source}`] = seconds; }
  if (lessonsCompleted > 0) inc.lessonsCompleted = lessonsCompleted;
  if (!Object.keys(inc).length) return;
  const set = {
    lastAt: now,
    schoolId,
    classroomId: learner.classroomId || null,
    termId: await currentTermId(schoolId, now),
  };
  if (lessonId && isId(lessonId)) set.lastLessonId = lessonId;
  await LearningDay.updateOne(
    { userId: learner._id, courseId, day: kigaliDay(now) },
    { $inc: inc, $set: set },
    { upsert: true },
  );
}

/** Heartbeat from an open lesson. Returns what was recorded (for the response). */
async function recordStudyTime(user, { courseId, lessonId, seconds, forStudentId }) {
  const secs = Math.round(Number(seconds));
  if (!isId(courseId) || !Number.isFinite(secs) || secs <= 0) {
    const err = new Error('courseId and a positive number of seconds are required');
    err.status = 400;
    throw err;
  }
  const clamped = Math.min(secs, MAX_HEARTBEAT_SECONDS);
  const course = await Course.findById(courseId).select('_id schoolAccess').lean();
  if (!course) {
    const err = new Error('Course not found');
    err.status = 404;
    throw err;
  }
  const who = await resolveLearner(user, course, forStudentId);
  if (!who) return { recorded: 0, learnerId: null };
  await addToDay(who, course._id, { seconds: clamped, lessonId });
  return { recorded: clamped, learnerId: idStr(who.learner._id), source: who.source };
}

/**
 * After a parent completes lessons at home, give the same lessons to the
 * child's own enrollment, so the child's progress shows the home study.
 * Also counts completions for school students. Never throws.
 */
async function noteCompletedLessons(user, courseId, lessonIds, forStudentId) {
  try {
    const ids = (lessonIds || []).map(idStr).filter(isId);
    if (!ids.length) return;
    const course = await Course.findById(courseId).select('_id schoolAccess').lean();
    if (!course) return;
    const who = await resolveLearner(user, course, forStudentId);
    if (!who) return;

    let added = ids.length;
    if (who.forChild) {
      let enrollment = await Enrollment.findOne({ userId: who.learner._id, courseId: course._id, status: Enrollment.ANY_STATUS });
      if (!enrollment) {
        enrollment = new Enrollment({ userId: who.learner._id, courseId: course._id });
      }
      const have = new Set((enrollment.completedLessons || []).map(idStr));
      const fresh = ids.filter((id) => !have.has(id));
      added = fresh.length;
      if (!added && !enrollment.isNew) return;
      fresh.forEach((id) => enrollment.completedLessons.push(new mongoose.Types.ObjectId(id)));
      const total = await Lesson.countDocuments({ courseId: course._id });
      enrollment.progress = total > 0 ? Math.min(100, Math.round((enrollment.completedLessons.length / total) * 100)) : 0;
      if (enrollment.progress >= 100) {
        enrollment.completionStatus = 'completed';
        enrollment.certificateEligible = true;
      } else if (enrollment.progress > 0) {
        enrollment.completionStatus = 'in-progress';
      }
      await enrollment.save();
    }
    if (added > 0) await addToDay(who, course._id, { lessonsCompleted: added });
  } catch (error) {
    console.error('noteCompletedLessons failed:', error.message);
  }
}

module.exports = { kigaliDay, resolveLearner, recordStudyTime, noteCompletedLessons, MAX_HEARTBEAT_SECONDS, _termCache: termCache };
