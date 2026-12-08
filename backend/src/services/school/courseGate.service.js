/**
 * Who may open the CONTENT (lessons, videos, notes) of a paid course that a
 * school gives for free. Checked on every content request, so access ends as
 * soon as the school stops paying or the student leaves.
 *
 *   school students — only at school: the current session must be "on site"
 *                     (school internet or class code, see accessPolicy.onSiteUntil)
 *   parents         — anywhere, for the courses of their linked children
 *                     (parents are bound to one phone; see pinAuth.controller)
 *
 * Free courses and courses the user paid for themselves are not limited.
 * Everyone else (independent learners, staff) is unaffected.
 */
const Course = require('../../models/Course');
const Payment = require('../../models/Payment');
const { hasSchoolCourseAccess } = require('./subscription.service');

const AT_SCHOOL_ONLY = {
  status: 403,
  code: 'COURSE_AT_SCHOOL_ONLY',
  message: 'School courses open only at school. Enter the class code your teacher shows. At home, study on your parent\'s phone.',
};

const STUDENT_COURSE_CLOSED = {
  status: 403,
  code: 'SCHOOL_COURSE_CLOSED',
  message: 'Your school does not give you this course right now. Ask your school.',
};

const PARENT_COURSE_CLOSED = {
  status: 403,
  code: 'SCHOOL_COURSE_CLOSED',
  message: 'This course is not open for your child\'s class right now. Ask the school.',
};

function isOnSite(user, now = new Date()) {
  return !!(user?.onSiteUntil && new Date(user.onSiteUntil) > now);
}

async function paidPersonally(userId, courseId) {
  return !!(await Payment.exists({ userId, courseId, status: { $in: ['completed', 'approved'] } }));
}

/**
 * Why `user` may not open the content of `courseOrId` now ({ status, code, message }),
 * or null when they may.
 */
async function courseContentGate(user, courseOrId, now = new Date()) {
  if (!user || !courseOrId) return null;
  const schoolStudent = user.role === 'student' && !!user.schoolId;
  const parent = user.role === 'parent';
  if (!schoolStudent && !parent) return null;

  const course = courseOrId._id && courseOrId.price !== undefined
    ? courseOrId
    : await Course.findById(courseOrId._id || courseOrId).select('price schoolAccess').lean();
  if (!course) return null;
  if (!(Number(course.price) > 0)) return null; // free for everyone
  if (await paidPersonally(user._id, course._id)) return null;

  if (!(await hasSchoolCourseAccess(user._id, course))) return parent ? PARENT_COURSE_CLOSED : STUDENT_COURSE_CLOSED;
  if (schoolStudent && !isOnSite(user, now)) return AT_SCHOOL_ONLY;
  return null;
}

/** Sends the refusal and returns true when the gate is closed. */
async function refuseCourseContent(req, res, courseOrId) {
  const problem = await courseContentGate(req.user, courseOrId);
  if (!problem) return false;
  res.status(problem.status).json({ success: false, code: problem.code, message: problem.message });
  return true;
}

module.exports = { courseContentGate, refuseCourseContent, isOnSite, AT_SCHOOL_ONLY };
