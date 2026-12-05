/**
 * Deleting a whole school (super admin).
 *
 *   softDelete() — the school disappears for everyone: members are signed out
 *                  and cannot sign in, it leaves the schools list. Nothing is
 *                  removed yet: ECH can restore it until purgeAfter (30 days).
 *   restore()    — puts it back exactly as it was.
 *   purge()      — removes the school and its data for good: classes, terms,
 *                  homework, attendance, groups, sign-in logs, its students,
 *                  teachers and admins (and their enrollments, results,
 *                  notifications…), and parents left with no child elsewhere.
 *                  Payments are KEPT: they are ECH's accounting records.
 *   sweep()      — purges every school whose restore window ended (cron).
 */
const School = require('../../models/School');
const User = require('../../models/User');

const RESTORE_DAYS = 30;
const DAY = 24 * 3600 * 1000;

function invalidate(schoolId) {
  try { require('./accessPolicy.service').invalidatePolicy(schoolId); } catch (_) { /* optional */ }
}

async function softDelete(school, { actor, reason } = {}) {
  const now = new Date();
  school.activeBeforeDelete = school.isActive !== false;
  school.isActive = false;
  school.deletedAt = now;
  school.deletedBy = actor?._id || null;
  school.purgeAfter = new Date(now.getTime() + RESTORE_DAYS * DAY);
  school.deleteReason = reason ? String(reason).trim().slice(0, 300) : undefined;
  await school.save();
  // Sign everyone out now (students' single session; staff are refused by sessionProblem).
  await User.updateMany({ schoolId: school._id }, { $set: { activeSessionId: null } });
  invalidate(school._id);
  return school;
}

async function restore(school) {
  school.isActive = school.activeBeforeDelete !== false;
  school.deletedAt = null;
  school.deletedBy = null;
  school.purgeAfter = null;
  school.deleteReason = undefined;
  school.activeBeforeDelete = null;
  await school.save();
  invalidate(school._id);
  return school;
}

// Per-user collections cleaned for removed accounts (only when the model has the field).
const USER_DATA = [
  ['Enrollment', 'userId'], ['Notification', 'userId'], ['Result', 'userId'], ['Certificate', 'userId'],
  ['PushLog', 'userId'], ['LabAttempt', 'userId'], ['LabPairing', 'userId'], ['EexamsSsoCode', 'userId'],
  ['ExternalExamResult', 'userId'], ['PasswordResetToken', 'userId'], ['TeacherAssignment', 'teacherId'],
];
// Collections that carry schoolId.
const SCHOOL_DATA = ['AccessCode', 'Assessment', 'AssessmentSubmission', 'Attendance', 'ClassSubject', 'Classroom', 'LessonCoverage', 'LoginAudit', 'SchoolTerm'];

function model(name) {
  try { return require(`../../models/${name}`); } catch (_) { return null; }
}

async function deleteFirebaseAccounts(uids) {
  if (!uids.length) return 0;
  try {
    const admin = require('../../config/firebase');
    let removed = 0;
    for (let i = 0; i < uids.length; i += 1000) {
      const r = await admin.auth().deleteUsers(uids.slice(i, i + 1000));
      removed += r.successCount || 0;
    }
    return removed;
  } catch (e) {
    console.warn('[school-delete] Firebase accounts not removed:', e.message);
    return 0;
  }
}

/** Removes the school and everything that belongs to it. Returns counts. */
async function purge(schoolId) {
  const counts = {};
  const members = await User.find({ schoolId }).select('_id firebaseUid role guardians').lean();
  const memberIds = members.map((u) => u._id);

  // Parents of these students that have no child in another school (or without a school).
  const parentIds = [...new Set(members.flatMap((m) => (m.guardians || []).map((g) => g.userId).filter(Boolean)).map(String))];
  const parentsToRemove = [];
  for (const pid of parentIds) {
    const elsewhere = await User.exists({ 'guardians.userId': pid, schoolId: { $ne: schoolId } });
    if (!elsewhere) parentsToRemove.push(pid);
  }
  const parents = parentsToRemove.length
    ? await User.find({ _id: { $in: parentsToRemove }, role: 'parent' }).select('_id firebaseUid').lean()
    : [];
  const removedUsers = [...members, ...parents];
  const removedIds = removedUsers.map((u) => u._id);

  // Groups first (messages hang off them).
  const SchoolGroup = model('SchoolGroup');
  const GroupMessage = model('GroupMessage');
  if (SchoolGroup) {
    const groupIds = await SchoolGroup.find({ schoolId }).distinct('_id');
    if (GroupMessage && groupIds.length) counts.GroupMessage = (await GroupMessage.deleteMany({ groupId: { $in: groupIds } })).deletedCount;
    counts.SchoolGroup = (await SchoolGroup.deleteMany({ schoolId })).deletedCount;
  }
  for (const name of SCHOOL_DATA) {
    const M = model(name);
    if (M) counts[name] = (await M.deleteMany({ schoolId })).deletedCount;
  }
  if (removedIds.length) {
    for (const [name, field] of USER_DATA) {
      const M = model(name);
      if (M && M.schema.path(field)) counts[name] = (counts[name] || 0) + (await M.deleteMany({ [field]: { $in: removedIds } })).deletedCount;
    }
  }
  // Firebase accounts (deleteUsers skips uids that have no Firebase record, e.g. PIN accounts).
  counts.firebaseAccounts = await deleteFirebaseAccounts(removedUsers.map((u) => u.firebaseUid).filter(Boolean));
  counts.users = (await User.deleteMany({ _id: { $in: removedIds } })).deletedCount;
  counts.school = (await School.deleteOne({ _id: schoolId })).deletedCount;
  invalidate(schoolId);
  console.log(`[school-delete] purged school ${schoolId}:`, JSON.stringify(counts));
  return counts;
}

/** Purges every deleted school whose restore window is over. */
async function sweep(now = new Date()) {
  const due = await School.find({ deletedAt: { $ne: null }, purgeAfter: { $lte: now } }).select('_id name').lean();
  const done = [];
  for (const s of due) {
    try {
      await purge(s._id);
      done.push(String(s._id));
    } catch (e) {
      console.error(`[school-delete] purge of ${s.name} failed:`, e.message);
    }
  }
  return done;
}

/** Runs sweep() every hour. */
function schedule() {
  const cron = require('node-cron');
  cron.schedule('17 * * * *', () => { sweep().catch((e) => console.error('[school-delete] sweep failed:', e.message)); });
}

module.exports = { softDelete, restore, purge, sweep, schedule, RESTORE_DAYS };
