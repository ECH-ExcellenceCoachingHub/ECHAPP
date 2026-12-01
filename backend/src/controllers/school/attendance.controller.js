/**
 * Teacher portal: marking class attendance.
 *
 *   POST  /school/teaching/class-subjects/:id/attendance   tick students + submit
 *   GET   /school/teaching/class-subjects/:id/attendance/:date   one day's attendance
 *   GET   /school/teaching/class-subjects/:id/attendance   list of attendance days
 *
 *   GET   /schools/:schoolId/attendance             school admin: all attendance
 *   GET   /school/classes/:classId/attendance       class report (admin / class teacher)
 */
const mongoose = require('mongoose');
const Attendance = require('../../models/Attendance');
const ClassSubject = require('../../models/ClassSubject');
const Classroom = require('../../models/Classroom');
const SchoolTerm = require('../../models/SchoolTerm');
const User = require('../../models/User');
const { classroomAccess, classSubjectAccess, canManageSchool, isSuperAdmin } = require('../../services/school/access.service');
const { HttpError, ok, wrap, requireId, paging, pageResult } = require('./helpers');

const DAY = 24 * 3600 * 1000;

function startOfDay(d) {
  const x = new Date(d);
  x.setUTCHours(0, 0, 0, 0);
  return x;
}

async function loadClassSubjectForAttendance(req, id, { mark = false } = {}) {
  requireId(id, 'subject id');
  const cs = await ClassSubject.findById(id).populate('classroomId').lean();
  if (!cs || !cs.isActive) throw new HttpError('Subject not found', 404);
  const access = await classSubjectAccess(req.user, cs);
  let isClassTeacher = false;
  if (!access.canView) {
    const room = await Classroom.findById(cs.classroomId._id || cs.classroomId).select('classTeacherId schoolId').lean();
    isClassTeacher = room && (canManageSchool(req.user, room.schoolId) || same(room.classTeacherId, req.user._id));
  }
  if (!access.canView && !isClassTeacher) throw new HttpError('You do not teach this class.', 403);
  if (mark && !access.canTeach && !isClassTeacher && !canManageSchool(req.user, cs.schoolId)) {
    throw new HttpError('Only the subject teacher or class teacher can take attendance.', 403);
  }
  return { cs, access, isClassTeacher };
}

function studentView(s) {
  return {
    id: String(s._id),
    fullName: s.fullName,
    studentCode: s.studentCode || null,
  };
}

async function classStudents(classroomId) {
  return User.find({ classroomId, role: 'student', isActive: true }).select('fullName studentCode').sort({ fullName: 1 }).lean();
}

/** POST /teaching/class-subjects/:id/attendance { date, students: [{studentId, status, note?}] } */
const markAttendance = wrap(async (req, res) => {
  const { cs, isClassTeacher } = await loadClassSubjectForAttendance(req, req.params.id, { mark: true });
  const b = req.body || {};
  const date = startOfDay(b.date || new Date());
  if (Number.isNaN(+date)) throw new HttpError('Invalid date');
  if (date - Date.now() > 2 * DAY) throw new HttpError('You cannot take attendance more than a day ahead.');
  const students = Array.isArray(b.students) ? b.students : [];
  if (!students.length) throw new HttpError('Mark at least one student.');
  const wanted = [...new Set(students.map((s) => s.studentId).filter(Boolean))].filter((id) => /^[a-f0-9]{24}$/i.test(id)).slice(0, 1000);
  const roster = await User.find({ _id: { $in: wanted }, classroomId: cs.classroomId._id, role: 'student', isActive: true }).select('_id fullName studentCode').lean();
  if (!roster.length) throw new HttpError('None of the chosen students belong to this class.', 400);
  const byId = new Map(roster.map((s) => [String(s._id), s]));
  const cleaned = students
    .filter((s) => byId.has(String(s.studentId)))
    .map((s) => {
      const st = ['present', 'absent', 'late'].includes(s.status) ? s.status : 'absent';
      return { studentId: s.studentId, status: st, note: s.note ? String(s.note).trim().slice(0, 200) : undefined };
    });
  if (!cleaned.length) throw new HttpError('No valid students to mark.');
  const term = await SchoolTerm.findOne({ schoolId: cs.schoolId, startDate: { $lte: date }, endDate: { $gte: date } }).select('_id').lean();
  const record = await Attendance.findOneAndUpdate(
    { classSubjectId: cs._id, date },
    {
      schoolId: cs.schoolId,
      classroomId: cs.classroomId._id,
      classSubjectId: cs._id,
      teacherId: req.user._id,
      termId: term ? term._id : null,
      date,
      status: 'submitted',
      students: cleaned,
    },
    { upsert: true, new: true, setDefaultsOnInsert: true },
  );
  ok(res, { attendance: attendanceView(record.toObject()) }, 'Attendance recorded', 201);
});

function attendanceView(a) {
  const byStudent = new Map((a.students || []).map((s) => [String(s.studentId), s]));
  return {
    id: String(a._id),
    classSubjectId: String(a.classSubjectId),
    classroomId: String(a.classroomId),
    teacherId: String(a.teacherId),
    date: a.date,
    status: a.status,
    termId: a.termId ? String(a.termId) : null,
    total: byStudent.size,
    present: (a.students || []).filter((s) => s.status === 'present').length,
    absent: (a.students || []).filter((s) => s.status === 'absent').length,
    late: (a.students || []).filter((s) => s.status === 'late').length,
    students: (a.students || []).map((s) => ({ studentId: String(s.studentId), status: s.status, note: s.note || '' })),
    createdAt: a.createdAt,
    updatedAt: a.updatedAt,
  };
}

/** GET /teaching/class-subjects/:id/attendance/:date — one day (with student names). */
const getAttendanceDay = wrap(async (req, res) => {
  const { cs } = await loadClassSubjectForAttendance(req, req.params.id);
  const date = startOfDay(req.params.date);
  if (Number.isNaN(+date)) throw new HttpError('Invalid date');
  const record = await Attendance.findOne({ classSubjectId: cs._id, date }).lean();
  const students = await classStudents(cs.classroomId._id);
  const byStudent = new Map(record ? (record.students || []).map((s) => [String(s.studentId), s]) : []);
  ok(res, {
    classSubject: { id: String(cs._id), subject: cs.subject, className: cs.classroomId.name },
    date,
    status: record ? record.status : 'draft',
    students: students.map((st) => {
      const m = byStudent.get(String(st._id));
      return { ...studentView(st), status: m ? m.status : 'absent', note: m ? (m.note || '') : '' };
    }),
    summary: { total: students.length, present: record ? (record.students || []).filter((s) => s.status === 'present').length : 0, absent: record ? (record.students || []).filter((s) => s.status === 'absent').length : students.length, late: record ? (record.students || []).filter((s) => s.status === 'late').length : 0 },
  });
});

/** GET /teaching/class-subjects/:id/attendance — list of days with summaries. */
const listAttendance = wrap(async (req, res) => {
  const { cs } = await loadClassSubjectForAttendance(req, req.params.id);
  const { page, limit, skip } = paging(req.query);
  const match = { classSubjectId: cs._id };
  if (req.query.from) match.date = { ...match.date, $gte: startOfDay(req.query.from) };
  if (req.query.to) match.date = { ...match.date, $lte: startOfDay(req.query.to) };
  const [items, total] = await Promise.all([
    Attendance.find(match).sort({ date: -1 }).skip(skip).limit(limit).lean(),
    Attendance.countDocuments(match),
  ]);
  ok(res, pageResult(items.map(attendanceView), total, { page, limit }, 'attendance'));
});

/** GET /schools/:schoolId/attendance — school admin: attendance across classes. */
const schoolAttendance = wrap(async (req, res) => {
  const school = await schoolFor(req, { manage: false });
  const { page, limit, skip } = paging(req.query, { defLimit: 50 });
  const match = { schoolId: school._id };
  if (req.query.classId) { requireId(req.query.classId, 'class id'); match.classroomId = req.query.classId; }
  if (req.query.classSubjectId) { requireId(req.query.classSubjectId, 'subject id'); match.classSubjectId = req.query.classSubjectId; }
  if (req.query.teacherId) { requireId(req.query.teacherId, 'teacher id'); match.teacherId = req.query.teacherId; }
  if (req.query.date) match.date = startOfDay(req.query.date);
  if (req.query.from || req.query.to) {
    match.date = {};
    if (req.query.from) match.date.$gte = startOfDay(req.query.from);
    if (req.query.to) match.date.$lte = startOfDay(req.query.to);
  }
  if (req.query.status) match.status = req.query.status;
  const [items, total] = await Promise.all([
    Attendance.find(match).sort({ date: -1, createdAt: -1 }).skip(skip).limit(limit).lean(),
    Attendance.countDocuments(match),
  ]);
  const subjectIds = [...new Set(items.map((i) => String(i.classSubjectId)))];
  const subjects = await ClassSubject.find({ _id: { $in: subjectIds } }).populate('classroomId', 'name level').lean();
  const subjMap = new Map(subjects.map((s) => [String(s._id), s]));
  ok(res, pageResult(items.map((a) => {
    const s = subjMap.get(String(a.classSubjectId));
    return { ...attendanceView(a), subject: s ? s.subject : null, className: s && s.classroomId ? s.classroomId.name : null, level: s && s.classroomId ? s.classroomId.level : null };
  }), total, { page, limit }, 'attendance'));
});

/** GET /school/classes/:classId/attendance — per-student attendance summary (admin / class teacher). */
const classAttendanceReport = wrap(async (req, res) => {
  requireId(req.params.classId, 'class id');
  const c = await Classroom.findById(req.params.classId).lean();
  if (!c) throw new HttpError('Class not found', 404);
  const access = await classroomAccess(req.user, c);
  if (!access.canView) throw new HttpError('You do not teach this class.', 403);
  const { from, to } = req.query;
  const match = { classroomId: c._id };
  if (from || to) {
    match.date = {};
    if (from) match.date.$gte = startOfDay(from);
    if (to) match.date.$lte = startOfDay(to);
  }
  const records = await Attendance.find(match).sort({ date: -1 }).lean();
  const students = await User.find({ classroomId: c._id, role: 'student', isActive: true }).select('fullName studentCode').sort({ fullName: 1 }).lean();
  const byDate = new Map();
  for (const r of records) {
    byDate.set(r.date.toISOString(), (r.students || []).reduce((m, s) => { m[String(s.studentId)] = s.status; return m; }, {}));
  }
  const dates = [...byDate.keys()].sort((a, b) => b.localeCompare(a));
  ok(res, {
    class: { id: String(c._id), name: c.name, level: c.level },
    students: students.map((st) => ({
      ...studentView(st),
      attendance: dates.map((d) => ({ date: d, status: byDate.get(d)[String(st._id)] || 'absent' })),
    })),
    dates,
    summary: students.map((st) => {
      let present = 0, absent = 0, late = 0;
      for (const d of dates) {
        const s = byDate.get(d)[String(st._id)];
        if (s === 'present') present++; else if (s === 'late') late++; else absent++;
      }
      return { id: String(st._id), fullName: st.fullName, present, absent, late, total: dates.length };
    }),
  });
});

module.exports = { markAttendance, getAttendanceDay, listAttendance, schoolAttendance, classAttendanceReport, attendanceView };

/** GET /schools/:schoolId/attendance/:id — one attendance record with student names (school admin). */
async function schoolAttendanceRecord(req, res) {
  requireId(req.params.id, 'attendance id');
  const school = await schoolFor(req, { manage: false });
  const a = await Attendance.findById(req.params.id).lean();
  if (!a) throw new HttpError('Attendance not found', 404);
  if (String(a.schoolId) !== String(school._id)) throw new HttpError('Not in your school.', 403);
  const students = await User.find({ _id: { $in: (a.students || []).map((s) => s.studentId) }, role: 'student', isActive: true }).select('fullName studentCode').lean();
  const byId = new Map(students.map((s) => [String(s._id), s]));
  ok(res, {
    id: String(a._id),
    classSubjectId: String(a.classSubjectId),
    classroomId: String(a.classroomId),
    teacherId: String(a.teacherId),
    date: a.date,
    status: a.status,
    termId: a.termId ? String(a.termId) : null,
    total: (a.students || []).length,
    present: (a.students || []).filter((s) => s.status === 'present').length,
    absent: (a.students || []).filter((s) => s.status === 'absent').length,
    late: (a.students || []).filter((s) => s.status === 'late').length,
    students: (a.students || []).map((s) => {
      const st = byId.get(String(s.studentId));
      return { studentId: String(s.studentId), fullName: st ? st.fullName : null, studentCode: st ? st.studentCode : null, status: s.status, note: s.note || '' };
    }),
    createdAt: a.createdAt,
    updatedAt: a.updatedAt,
  });
}

/** GET /parent/children/:childId/attendance — parent views their child's attendance. */
async function parentAttendance(req, res) {
  if (req.user.role !== 'parent') throw new HttpError('This is for parents.', 403);
  requireId(req.params.childId, 'child id');
  const child = await User.findOne({ _id: req.params.childId, role: 'student', 'guardians.userId': req.user._id, isActive: true }).select('fullName studentCode classroomId schoolId').lean();
  if (!child) throw new HttpError('Child not found', 404);
  const { page, limit, skip } = paging(req.query, { defLimit: 50 });
  const match = { classroomId: child.classroomId };
  if (req.query.from || req.query.to) {
    match.date = {};
    if (req.query.from) match.date.$gte = startOfDay(req.query.from);
    if (req.query.to) match.date.$lte = startOfDay(req.query.to);
  }
  const [items, total] = await Promise.all([
    Attendance.find(match).sort({ date: -1 }).skip(skip).limit(limit).lean(),
    Attendance.countDocuments(match),
  ]);
  ok(res, { child: { id: String(child._id), fullName: child.fullName, studentCode: child.studentCode, classroomId: String(child.classroomId) }, attendance: pageResult(items.map((a) => {
    const me = (a.students || []).find((s) => String(s.studentId) === String(child._id));
    return {
      id: String(a._id),
      date: a.date,
      status: me ? me.status : 'absent',
      note: me ? (me.note || '') : '',
      present: (a.students || []).filter((s) => s.status === 'present').length,
      absent: (a.students || []).filter((s) => s.status === 'absent').length,
      late: (a.students || []).filter((s) => s.status === 'late').length,
      total: (a.students || []).length,
    };
  }), total, { page, limit }, 'attendance') });
}

module.exports = { markAttendance, getAttendanceDay, listAttendance, schoolAttendance, classAttendanceReport, attendanceView, schoolAttendanceRecord, parentAttendance };
