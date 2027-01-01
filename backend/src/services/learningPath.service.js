/**
 * Private learners' learning path (2026-12-31):
 *   'school'  P4–S6 subjects for one class (classLevel); packs by band
 *   'skills'  everything without a class level (languages, tech, business…)
 * plus the free first lesson every course offers before paying.
 */
const mongoose = require('mongoose');
const Course = require('../models/Course');
const Section = require('../models/Section');
const Lesson = require('../models/Lesson');

const TRACKS = ['school', 'skills'];
const CLASS_LEVELS = ['P4', 'P5', 'P6', 'S1', 'S2', 'S3', 'S4', 'S5', 'S6'];

/**
 * Validates a profile update of the path. Returns { set } with the fields to
 * write, { error } for bad input, or {} when the update does not touch it.
 * Choosing 'skills' clears the class; 'school' needs a class.
 */
function learningPathUpdate(track, classLevel) {
  if (track === undefined && classLevel === undefined) return {};
  if (track === null) return { set: { learningTrack: null, classLevel: null } };
  const level = classLevel == null ? null : String(classLevel).trim().toUpperCase();
  if (track !== undefined && !TRACKS.includes(track)) return { error: 'Choose School Learning or Skills & Careers' };
  if (level !== null && !CLASS_LEVELS.includes(level)) return { error: 'Choose a class from P4 to S6' };
  if (track === 'skills') return { set: { learningTrack: 'skills', classLevel: null } };
  if (track === 'school') {
    if (!level) return { error: 'Choose your class' };
    return { set: { learningTrack: 'school', classLevel: level } };
  }
  // Only the class changed (track stays school).
  return level ? { set: { learningTrack: 'school', classLevel: level } } : {};
}

/** No class level at all = a Skills & Careers course. */
const NO_LEVELS = { $or: [{ 'schoolAccess.levels': { $exists: false } }, { 'schoolAccess.levels': { $size: 0 } }] };

/**
 * Extra course-list conditions from the query:
 *   classLevels=S1,S2  courses for any of those classes
 *   track=skills       courses with no class level
 *   categories=id,id   any of these categories
 * Returns a list of conditions to AND with the rest of the filter.
 */
function courseListConditions(query = {}) {
  const out = [];
  const list = (v) => String(v || '').split(',').map((s) => s.trim()).filter(Boolean);
  const levels = list(query.classLevels).map((l) => l.toUpperCase()).filter((l) => /^[A-Z]\d$/.test(l));
  if (levels.length) out.push({ 'schoolAccess.levels': { $in: levels } });
  else if (query.track === 'skills') out.push(NO_LEVELS);
  const cats = list(query.categories).filter((c) => mongoose.Types.ObjectId.isValid(c));
  if (cats.length) out.push({ category: { $in: cats.map((c) => new mongoose.Types.ObjectId(c)) } });
  return out;
}

/**
 * When the list is for one class (?classLevels=S3), that class's own courses
 * come first: 0 = the title names the class ("History S3", "Geography s3"),
 * 1 = the course is for that class only, 2 = shared with other classes
 * ("English S2" for S1–S3). Newest first inside each group.
 * Returns aggregation stages to put before paging, or null for the usual order.
 */
function levelSortStages(query = {}) {
  const levels = String(query.classLevels || '').split(',').map((l) => l.trim().toUpperCase()).filter((l) => /^[A-Z]\d$/.test(l));
  if (levels.length !== 1) return null;
  const level = levels[0];
  return [
    {
      $addFields: {
        _levelRank: {
          $switch: {
            branches: [
              { case: { $regexMatch: { input: { $ifNull: ['$title', ''] }, regex: `(^|[^A-Za-z0-9])${level}($|[^A-Za-z0-9])`, options: 'i' } }, then: 0 },
              { case: { $eq: [{ $ifNull: ['$schoolAccess.levels', []] }, [level]] }, then: 1 },
            ],
            default: 2,
          },
        },
      },
    },
    { $sort: { _levelRank: 1, createdAt: -1, _id: 1 } },
    { $project: { _levelRank: 0 } },
  ];
}

/**
 * Conditions keeping a learner to their own path (empty when they have none):
 * their class for School Learning, courses without a class for Skills & Careers.
 */
function userPathConditions(user) {
  if (!user || user.schoolId || user.role !== 'student') return [];
  if (user.learningTrack === 'school' && user.classLevel) return [{ 'schoolAccess.levels': user.classLevel }];
  if (user.learningTrack === 'skills') return [NO_LEVELS];
  return [];
}

/**
 * The course's free lesson: the first published lesson of the first section
 * that has one (by order). null when the course has no lessons.
 */
async function freeLessonId(courseId) {
  if (!mongoose.Types.ObjectId.isValid(String(courseId))) return null;
  const sections = await Section.find({ courseId }).sort({ order: 1, _id: 1 }).select('_id').lean();
  for (const s of sections) {
    const lesson = await Lesson.findOne({ sectionId: s._id, isPublished: { $ne: false } }).sort({ order: 1, _id: 1 }).select('_id').lean();
    if (lesson) return String(lesson._id);
  }
  return null;
}

/**
 * True when [user] may open [lesson] without being enrolled, as the course's
 * free lesson. Only for published courses, and not for school accounts
 * (their school decides which courses they get).
 */
async function isFreeLesson(user, lesson) {
  if (!user || !lesson) return false;
  if (user.schoolId || user.role === 'parent') return false;
  const course = await Course.findById(lesson.courseId).select('isPublished').lean();
  if (!course?.isPublished) return false;
  return (await freeLessonId(lesson.courseId)) === String(lesson._id);
}

/**
 * What a course teaches, for its page before paying: sections with lesson
 * titles only (no content), and which lesson is free.
 */
async function courseOutline(courseId) {
  const sections = await Section.find({ courseId }).sort({ order: 1, _id: 1 }).select('title order').lean();
  const lessons = await Lesson.find({ courseId, isPublished: { $ne: false } })
    .sort({ order: 1, _id: 1 })
    .select('sectionId title duration lessonType order')
    .lean();
  const free = await freeLessonId(courseId);
  const bySection = new Map(sections.map((s) => [String(s._id), []]));
  for (const l of lessons) {
    const arr = bySection.get(String(l.sectionId));
    if (arr) arr.push({ id: String(l._id), title: l.title, duration: l.duration || 0, type: l.lessonType || 'Content', free: String(l._id) === free });
  }
  const out = sections
    .map((s) => ({ id: String(s._id), title: s.title, lessons: bySection.get(String(s._id)) }))
    .filter((s) => s.lessons.length > 0);
  return { sections: out, freeLessonId: free, lessonCount: out.reduce((n, s) => n + s.lessons.length, 0) };
}

module.exports = { TRACKS, CLASS_LEVELS, learningPathUpdate, courseListConditions,
  levelSortStages, userPathConditions, freeLessonId, isFreeLesson, courseOutline };
