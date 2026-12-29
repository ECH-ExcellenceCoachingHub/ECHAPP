/**
 * School learning report: what each student did in the ECH courses this term.
 *
 *   GET /schools/:schoolId/learning?termId=&classId=&search=&page=&limit=
 *       one row per student: courses started/completed, average progress,
 *       study time this term (at school / at home on the parent's phone),
 *       lessons completed this term, quiz average, last active
 *   GET /schools/:schoolId/students/:userId/learning?termId=
 *       one student: per course progress, chapters, time, quizzes, and the
 *       daily study time for the term
 *
 * Study time comes from LearningDay (heartbeats from open lessons, recorded
 * from the day this report shipped). Progress comes from Enrollment.
 */
const User = require('../../models/User');
const Classroom = require('../../models/Classroom');
const SchoolTerm = require('../../models/SchoolTerm');
const Enrollment = require('../../models/Enrollment');
const LearningDay = require('../../models/LearningDay');
const Course = require('../../models/Course');
const Quiz = require('../../models/Quiz');
const Result = require('../../models/Result');
const { getStudentCourseProgress } = require('../../utils/studentProgress.utils');
const { kigaliDay } = require('../../services/learning/activity.service');
const { HttpError, ok, wrap, requireId, isId, schoolFor, paging } = require('./helpers');

const idStr = (v) => String(v?._id || v || '');
const escapeRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const percentOf = (r) => (r.totalScore > 0 ? (r.score / r.totalScore) * 100 : r.score || 0);
const round = (n) => Math.round(n * 10) / 10;

/** The terms of the school and the one asked for (default: current, else the latest started). */
async function pickTerm(school, termId) {
  const terms = await SchoolTerm.find({ schoolId: school._id }).sort({ startDate: -1 }).select('academicYear term startDate endDate').lean();
  const now = new Date();
  let term = null;
  if (termId) {
    requireId(termId, 'term id');
    term = terms.find((t) => idStr(t._id) === String(termId));
    if (!term) throw new HttpError('Term not found', 404);
  } else {
    term = terms.find((t) => t.startDate <= now && now <= t.endDate) || terms.find((t) => t.startDate <= now) || terms[0] || null;
  }
  // Without terms, report the last 90 days.
  const range = term
    ? { from: kigaliDay(new Date(term.startDate)), to: kigaliDay(new Date(term.endDate)), start: term.startDate, end: term.endDate }
    : { from: kigaliDay(new Date(now - 90 * 86400000)), to: kigaliDay(now), start: new Date(now - 90 * 86400000), end: now };
  const view = (t) => ({ id: idStr(t._id), label: `Term ${t.term} ${t.academicYear}`, startDate: t.startDate, endDate: t.endDate });
  return { term: term ? view(term) : null, terms: terms.map(view), range };
}

/** Quiz average (percent) per user for results submitted in the range. */
async function quizAverages(userIds, range) {
  if (!userIds.length) return new Map();
  const results = await Result.find({ userId: { $in: userIds }, submittedAt: { $gte: range.start, $lte: range.end } })
    .select('userId score totalScore').lean();
  const by = new Map();
  for (const r of results) {
    const k = idStr(r.userId);
    const a = by.get(k) || { sum: 0, n: 0 };
    a.sum += percentOf(r);
    a.n += 1;
    by.set(k, a);
  }
  return new Map([...by].map(([k, a]) => [k, { average: round(a.sum / a.n), count: a.n }]));
}

/**
 * Who may see the report: school managers see the whole school; a teacher sees
 * only the classes they are class teacher of. Returns the school and, for a
 * teacher, the ids of their classes (null = every class).
 */
async function reportScope(req) {
  if (req.user.role !== 'instructor') return { school: await schoolFor(req), classIds: null };
  const school = await schoolFor(req, { manage: false });
  const mine = await Classroom.find({ schoolId: school._id, classTeacherId: req.user._id, isActive: true }).distinct('_id');
  if (!mine.length) throw new HttpError('Only class teachers can see the learning report of their class.', 403);
  return { school, classIds: mine.map(idStr) };
}

const csvCell = (v) => {
  const t = v == null ? '' : String(v);
  // A leading = + - @ is neutralised so spreadsheets don't run the cell as a formula.
  const safe = /^[=+\-@]/.test(t) ? `'${t}` : t;
  return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
};
const minutes = (sec) => Math.round((sec || 0) / 60);

function sendCsv(res, rows, { schoolName, termName }) {
  const head = ['Student', 'Student code', 'Class', 'Courses started', 'Courses completed', 'Average progress %',
    'Minutes learning', 'Minutes at school', 'Minutes at home', 'Lessons completed', 'Active days', 'Quiz average %', 'Quizzes', 'Last learning'];
  const lines = [head, ...rows.map((r) => [r.fullName, r.studentCode, r.className, r.coursesStarted, r.coursesCompleted, r.averageProgress,
    minutes(r.seconds), minutes(r.schoolSeconds), minutes(r.homeSeconds), r.lessonsCompleted, r.activeDays,
    r.quizAverage ?? '', r.quizCount, r.lastLearningAt ? new Date(r.lastLearningAt).toISOString().slice(0, 10) : ''])];
  const name = `${schoolName || 'school'} learning ${termName || ''}`.trim().replace(/[^\w\- ]+/g, '').replace(/\s+/g, '_');
  res.set('Content-Type', 'text/csv; charset=utf-8');
  res.set('Content-Disposition', `attachment; filename="${name || 'learning'}.csv"`);
  // BOM so Excel opens accents correctly.
  res.send('\uFEFF' + lines.map((l) => l.map(csvCell).join(',')).join('\r\n'));
}

const list = wrap(async (req, res) => {
  const { school, classIds } = await reportScope(req);
  const { term, terms, range } = await pickTerm(school, req.query.termId);
  const csv = req.query.format === 'csv';
  const { page, limit, skip } = csv ? { page: 1, limit: 5000, skip: 0 } : paging(req.query, { defLimit: 100, maxLimit: 500 });

  const classFilter = { schoolId: school._id, isActive: true };
  if (classIds) classFilter._id = { $in: classIds };
  const classes = await Classroom.find(classFilter).sort({ level: 1, combination: 1, stream: 1 }).select('name level').lean();
  const filter = { schoolId: school._id, role: 'student', isActive: { $ne: false } };
  if (classIds) filter.classroomId = { $in: classIds };
  if (req.query.classId) {
    const cid = requireId(req.query.classId, 'class id');
    if (classIds && !classIds.includes(String(cid))) throw new HttpError('You can only see your own class.', 403);
    filter.classroomId = cid;
  }
  const search = typeof req.query.search === 'string' ? req.query.search.trim() : '';
  if (search) {
    const rx = { $regex: escapeRegex(search), $options: 'i' };
    filter.$or = [{ fullName: rx }, { studentCode: rx }];
  }

  const [students, total, allIds] = await Promise.all([
    User.find(filter).select('fullName studentCode classroomId lastActive lastLogin').sort({ fullName: 1 }).skip(skip).limit(limit).lean(),
    User.countDocuments(filter),
    User.find(filter).distinct('_id'),
  ]);
  const ids = students.map((s) => s._id);

  const [timeRows, enrollments, quizzes, schoolTime] = await Promise.all([
    LearningDay.aggregate([
      { $match: { userId: { $in: ids }, day: { $gte: range.from, $lte: range.to } } },
      { $group: {
        _id: '$userId',
        seconds: { $sum: '$seconds' },
        school: { $sum: '$bySource.school' },
        home: { $sum: '$bySource.home' },
        lessons: { $sum: '$lessonsCompleted' },
        courses: { $addToSet: '$courseId' },
        days: { $addToSet: '$day' },
        lastAt: { $max: '$lastAt' },
      } },
    ]),
    Enrollment.find({ userId: { $in: ids }, status: Enrollment.ANY_STATUS }).select('userId courseId progress completionStatus completedLessons updatedAt').lean(),
    quizAverages(ids, range),
    // Whole-filter totals for the summary (not just this page).
    LearningDay.aggregate([
      { $match: { userId: { $in: allIds }, day: { $gte: range.from, $lte: range.to } } },
      { $group: { _id: '$userId', seconds: { $sum: '$seconds' }, school: { $sum: '$bySource.school' }, home: { $sum: '$bySource.home' } } },
    ]),
  ]);

  const timeBy = new Map(timeRows.map((t) => [idStr(t._id), t]));
  const enrolBy = new Map();
  for (const e of enrollments) {
    const k = idStr(e.userId);
    if (!enrolBy.has(k)) enrolBy.set(k, []);
    enrolBy.get(k).push(e);
  }
  const classBy = new Map(classes.map((c) => [idStr(c._id), c.name]));

  const rows = students.map((s) => {
    const k = idStr(s._id);
    const t = timeBy.get(k);
    const mine = enrolBy.get(k) || [];
    const timeCourses = new Set((t?.courses || []).map(idStr));
    const started = mine.filter((e) => (e.progress || 0) > 0 || (e.completedLessons || []).length > 0 || timeCourses.has(idStr(e.courseId)));
    const startedIds = new Set([...started.map((e) => idStr(e.courseId)), ...timeCourses]);
    const q = quizzes.get(k);
    const lastLearning = t?.lastAt || null;
    return {
      id: k,
      fullName: s.fullName,
      studentCode: s.studentCode || null,
      classId: s.classroomId ? idStr(s.classroomId) : null,
      className: s.classroomId ? classBy.get(idStr(s.classroomId)) || null : null,
      coursesStarted: startedIds.size,
      coursesCompleted: mine.filter((e) => e.completionStatus === 'completed').length,
      averageProgress: started.length ? Math.round(started.reduce((a, e) => a + (e.progress || 0), 0) / started.length) : 0,
      seconds: t?.seconds || 0,
      schoolSeconds: t?.school || 0,
      homeSeconds: t?.home || 0,
      lessonsCompleted: t?.lessons || 0,
      activeDays: t?.days?.length || 0,
      quizAverage: q ? q.average : null,
      quizCount: q ? q.count : 0,
      lastLearningAt: lastLearning,
      lastActiveAt: [lastLearning, s.lastActive, s.lastLogin].filter(Boolean).sort((a, b) => new Date(b) - new Date(a))[0] || null,
    };
  });

  if (csv) return sendCsv(res, rows, { schoolName: school.name, termName: term?.label });

  const totalSeconds = schoolTime.reduce((a, t) => a + t.seconds, 0);
  ok(res, {
    term,
    terms,
    range: { from: range.from, to: range.to },
    classes: classes.map((c) => ({ id: idStr(c._id), name: c.name })),
    summary: {
      students: total,
      activeStudents: schoolTime.filter((t) => t.seconds > 0).length,
      totalSeconds,
      schoolSeconds: schoolTime.reduce((a, t) => a + t.school, 0),
      homeSeconds: schoolTime.reduce((a, t) => a + t.home, 0),
      averageSecondsPerStudent: total ? Math.round(totalSeconds / total) : 0,
    },
    students: rows,
    total,
    currentPage: page,
    totalPages: Math.max(1, Math.ceil(total / limit)),
  });
});

const student = wrap(async (req, res) => {
  const { school, classIds } = await reportScope(req);
  const userId = requireId(req.params.userId, 'student id');
  const learner = await User.findOne({ _id: userId, schoolId: school._id, role: 'student' })
    .select('fullName studentCode classroomId lastActive lastLogin').lean();
  if (!learner || (classIds && !classIds.includes(idStr(learner.classroomId)))) throw new HttpError('Student not found in this school', 404);
  const { term, terms, range } = await pickTerm(school, req.query.termId);

  const [days, enrollments, classroom] = await Promise.all([
    LearningDay.find({ userId: learner._id, day: { $gte: range.from, $lte: range.to } }).select('courseId day seconds bySource lessonsCompleted lastAt').lean(),
    Enrollment.find({ userId: learner._id, status: Enrollment.ANY_STATUS }).select('courseId').lean(),
    learner.classroomId ? Classroom.findById(learner.classroomId).select('name').lean() : null,
  ]);

  const courseIds = [...new Set([...days.map((d) => idStr(d.courseId)), ...enrollments.map((e) => idStr(e.courseId))])].filter(isId);
  const courses = await Course.find({ _id: { $in: courseIds } }).select('title thumbnail').lean();
  const quizzesByCourse = new Map();
  const quizDocs = await Quiz.find({ courseId: { $in: courseIds } }).select('_id courseId').lean();
  for (const q of quizDocs) quizzesByCourse.set(idStr(q._id), idStr(q.courseId));
  const results = await Result.find({ userId: learner._id, examId: { $in: quizDocs.map((q) => q._id) }, submittedAt: { $gte: range.start, $lte: range.end } })
    .select('examId score totalScore').lean();

  const perCourse = await Promise.all(courses.map(async (c) => {
    const k = idStr(c._id);
    const mine = days.filter((d) => idStr(d.courseId) === k);
    const progress = await getStudentCourseProgress(c._id, learner._id);
    const qs = results.filter((r) => quizzesByCourse.get(idStr(r.examId)) === k);
    return {
      id: k,
      title: c.title,
      thumbnail: c.thumbnail || null,
      progress: progress ? Math.round(progress.enrollment.progress || 0) : 0,
      completionStatus: progress?.enrollment.completionStatus || null,
      completedLessons: progress?.overallStats.completedLessons || 0,
      totalLessons: progress?.overallStats.totalLessons || 0,
      seconds: mine.reduce((a, d) => a + d.seconds, 0),
      schoolSeconds: mine.reduce((a, d) => a + (d.bySource?.school || 0), 0),
      homeSeconds: mine.reduce((a, d) => a + (d.bySource?.home || 0), 0),
      lessonsCompletedThisTerm: mine.reduce((a, d) => a + (d.lessonsCompleted || 0), 0),
      lastStudiedAt: mine.reduce((a, d) => (!a || d.lastAt > a ? d.lastAt : a), null),
      quizAverage: qs.length ? round(qs.reduce((a, r) => a + percentOf(r), 0) / qs.length) : null,
      quizCount: qs.length,
      chapters: (progress?.sectionProgress || []).map((s) => ({ title: s.sectionTitle, progress: s.progress, completedLessons: s.completedLessons, totalLessons: s.totalLessons })),
    };
  }));
  perCourse.sort((a, b) => b.seconds - a.seconds || b.progress - a.progress);

  const byDay = new Map();
  for (const d of days) {
    const a = byDay.get(d.day) || { day: d.day, seconds: 0, school: 0, home: 0 };
    a.seconds += d.seconds;
    a.school += d.bySource?.school || 0;
    a.home += d.bySource?.home || 0;
    byDay.set(d.day, a);
  }

  ok(res, {
    student: {
      id: idStr(learner._id),
      fullName: learner.fullName,
      studentCode: learner.studentCode || null,
      className: classroom?.name || null,
      lastActiveAt: learner.lastActive || learner.lastLogin || null,
    },
    term,
    terms,
    range: { from: range.from, to: range.to },
    totals: {
      seconds: days.reduce((a, d) => a + d.seconds, 0),
      schoolSeconds: days.reduce((a, d) => a + (d.bySource?.school || 0), 0),
      homeSeconds: days.reduce((a, d) => a + (d.bySource?.home || 0), 0),
      lessonsCompleted: days.reduce((a, d) => a + (d.lessonsCompleted || 0), 0),
      activeDays: byDay.size,
    },
    courses: perCourse,
    days: [...byDay.values()].sort((a, b) => a.day.localeCompare(b.day)),
  });
});

module.exports = { list, student, _pickTerm: pickTerm };

