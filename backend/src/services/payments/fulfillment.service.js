/**
 * Gives the customer what they paid for. One place for every paid service,
 * used both by admin approval (manual payments) and by iTechPay confirmation
 * (automatic payments):
 *
 *   course        → student enrollment (reactivates an unenrolled one)
 *   teacher_guide → TeacherAssignment (source 'guide_purchase')
 *   course_bundle → BundlePass + an enrollment for every course of the pack
 *   school_term   → SchoolTerm.billing: term marked paid; per-course terms get the
 *                   paid courses, per-student terms get the seats added
 *
 * Safe to call twice for the same payment: each branch upserts or checks first.
 * It does NOT change payment.status; the caller owns that.
 */
const Enrollment = require('../../models/Enrollment');
const Course = require('../../models/Course');
const User = require('../../models/User');

const METHOD_LABEL = { mtn_momo: 'MTN MoMo', airtel_money: 'Airtel Money', card: 'Card', free: 'Free' };

function notifier() {
  // Lazy: the controller requires models/services that require this file.
  return require('../../controllers/teacherAccess.controller').notify;
}

/**
 * The learner chose a payment option (weekly, monthly, term…): access ends
 * after that period. Renewing before the end adds the period to the end.
 */
async function fulfillCoursePlan(payment, { actorId }) {
  const { planExpiry } = require('./coursePlans.service');
  const userId = payment.userId?._id || payment.userId;
  const courseId = payment.courseId?._id || payment.courseId;
  const plan = payment.plan;
  const existing = await Enrollment.findOne({ userId, courseId, status: Enrollment.ANY_STATUS });
  if (!existing) {
    await Enrollment.create({ userId, courseId, completionStatus: 'in-progress', paymentId: payment._id, accessExpirationDate: planExpiry(plan) });
  } else if (String(existing.paymentId || '') !== String(payment._id)) { // each payment counts once
    const trial = existing.accessGrant?.kind === 'trial';
    existing.accessExpirationDate = planExpiry(plan, trial ? null : existing.accessExpirationDate);
    existing.paymentId = payment._id;
    existing.viaBundle = null; // bought on its own now: its own reminders
    if (trial) existing.accessGrant = { ...existing.accessGrant, kind: 'paid' };
    if (existing.status !== 'active') {
      const wasUnenrolled = existing.status === 'unenrolled';
      existing.setStatus('active', { changedBy: actorId || null, reason: `Paid: ${plan.label}` });
      existing.unenrolledAt = null;
      if (wasUnenrolled) await Course.findByIdAndUpdate(courseId, { $inc: { enrollmentCount: 1 } });
    }
    await existing.save();
  } else {
    return; // already applied
  }
  try {
    const { NotificationController } = require('../../controllers/notification.controller');
    await NotificationController.createPaymentNotification(userId, payment.amount, courseId);
  } catch (e) {
    console.error('[payments] course notification failed:', e.message);
  }
}

async function fulfillCourse(payment, { actorId }) {
  if (payment.plan?.label) return fulfillCoursePlan(payment, { actorId });
  const userId = payment.userId?._id || payment.userId;
  const courseId = payment.courseId?._id || payment.courseId;
  const existing = await Enrollment.findOne({ userId, courseId, status: Enrollment.ANY_STATUS });

  if (!existing) {
    await Enrollment.create({ userId, courseId, completionStatus: 'in-progress', paymentId: payment._id });
  } else if (existing.status === 'unenrolled') {
    // Bought again after leaving: reactivate the same record so earlier progress comes back.
    existing.setStatus('active', { changedBy: actorId || null, reason: 'Re-enrolled after payment' });
    existing.unenrolledAt = null;
    existing.paymentId = payment._id;
    if (existing.accessExpirationDate && new Date() > existing.accessExpirationDate) existing.accessExpirationDate = null;
    await existing.save();
    await Course.findByIdAndUpdate(courseId, { $inc: { enrollmentCount: 1 } });
  } else if (existing.accessGrant?.kind === 'trial') {
    // Paid after a free trial: the trial end date no longer applies.
    existing.paymentId = payment._id;
    existing.accessExpirationDate = null;
    existing.accessGrant = { ...existing.accessGrant, kind: 'paid' };
    if (existing.status === 'suspended') existing.setStatus('active', { changedBy: actorId || null, reason: 'Paid after trial' });
    await existing.save();
  } else if (!existing.paymentId) {
    existing.paymentId = payment._id;
    await existing.save();
  }

  try {
    const { NotificationController } = require('../../controllers/notification.controller');
    await NotificationController.createPaymentNotification(userId, payment.amount, courseId);
  } catch (e) {
    console.error('[payments] course notification failed:', e.message);
  }
}

async function fulfillTeacherGuide(payment, { actorId }) {
  const TeacherAssignment = require('../../models/TeacherAssignment');
  const userId = payment.userId?._id || payment.userId;
  const courseId = payment.courseId?._id || payment.courseId;
  await TeacherAssignment.findOneAndUpdate(
    { teacherId: userId, courseId },
    {
      $set: { isActive: true, paymentId: payment._id, assignedAt: new Date() },
      // An existing admin assignment keeps its source (and its student access).
      $setOnInsert: { assignedBy: actorId || userId, source: 'guide_purchase' },
    },
    { upsert: true, new: true }
  );
  const course = await Course.findById(courseId).select('title').lean();
  await notifier()([userId], 'Your course is unlocked',
    `Your payment for "${course?.title || 'the course'}" went through. Open your teacher dashboard to start teaching with the guide.`,
    { type: 'teacher_guide_approved', courseId: String(courseId) });
}

async function notifySchoolTermPaid(payment, term, what) {
  const managers = await User.find({ schoolId: payment.schoolId, role: 'school_admin', isActive: { $ne: false } }).select('_id').lean();
  const admins = await User.find({ role: 'admin', isActive: { $ne: false } }).select('_id').lean();
  await notifier()([...managers, ...admins].map((u) => u._id), 'School term paid',
    `${term.academicYear} Term ${term.term}: payment for ${what} (RWF ${payment.amount.toLocaleString()}) went through.`,
    { type: 'school_term_paid', schoolId: String(payment.schoolId), termId: String(term._id) });
}

/**
 * Per-course term: adds the paid courses (with the price paid) once per payment.
 * A course already paid on the term by another payment is a double charge:
 * the rest is applied, then the payment goes to admin review (thrown error).
 */
async function fulfillSchoolTermCourses(payment, term) {
  const ref = payment.gateway?.reference || String(payment._id);
  const ledger = term.billing.payments || [];
  if (ledger.some((p) => String(p.paymentId) === String(payment._id))) return; // already applied

  const have = new Set((term.billing.courses || []).map((c) => String(c.courseId)));
  const havePacks = new Set((term.billing.bundles || []).map((b) => String(b.bundleId)));
  const all = payment.schoolCourses || [];
  const notExtra = all.filter((l) => !l.extraPlaces); // extraPlaces: more students on what is already on the term
  const lines = notExtra.filter((l) => l.courseId);
  const packLines = notExtra.filter((l) => l.bundleId);
  const fresh = lines.filter((l) => !have.has(String(l.courseId)));
  const freshPacks = packLines.filter((l) => !havePacks.has(String(l.bundleId)));
  const doubled = [...lines.filter((l) => have.has(String(l.courseId))), ...packLines.filter((l) => havePacks.has(String(l.bundleId)))];
  const manual = !payment.gateway?.provider;
  const wasPaidBefore = ['paid', 'waived'].includes(term.billing.status);

  for (const l of fresh) {
    const perStudent = l.unitPrice != null && l.students > 0;
    term.billing.courses.push({ courseId: l.courseId, title: l.title, price: perStudent ? l.unitPrice : l.price, perStudent, source: manual ? 'manual' : 'online', paymentId: payment._id, addedAt: new Date() });
  }
  if (!term.billing.bundles) term.billing.bundles = [];
  for (const l of freshPacks) {
    term.billing.bundles.push({ bundleId: l.bundleId, title: String(l.title || '').replace(/ \(course pack\)$/, ''), price: l.unitPrice ?? l.price, source: manual ? 'manual' : 'online', paymentId: payment._id, addedAt: new Date() });
  }
  // Students paid for (places), the same for every course of the term; only goes up.
  if (payment.seats > 0) {
    const before = wasPaidBefore ? term.billing.studentsPaid || 0 : 0;
    term.billing.studentsPaid = Math.max(before, payment.seats);
  }
  term.billing.payments.push({ paymentId: payment._id, reference: ref, amount: payment.amount, courseIds: lines.map((l) => l.courseId), bundleIds: packLines.map((l) => l.bundleId), at: new Date() });
  const wasPaid = ['paid', 'waived'].includes(term.billing.status);
  term.billing.amount = (wasPaid ? term.billing.amount || 0 : 0) + payment.amount;
  if (term.billing.status !== 'waived') term.billing.status = 'paid';
  term.billing.paidAt = new Date();
  term.billing.method = manual ? (payment.paymentMethod || 'manual') : `iTechPay · ${METHOD_LABEL[payment.paymentMethod] || payment.paymentMethod}`;
  term.billing.reference = ref;
  term.billing.recordedBy = payment.userId?._id || payment.userId;
  await term.save();

  const n = fresh.length;
  const np = freshPacks.length;
  const what = [n ? `${n} course${n === 1 ? '' : 's'}` : null, np ? `${np} course pack${np === 1 ? '' : 's'}` : null, payment.seats > 0 ? `${payment.seats} students` : null].filter(Boolean).join(', ');
  await notifySchoolTermPaid(payment, term, what || 'courses');
  if (doubled.length) {
    const e = new Error(`Paid twice for ${doubled.map((l) => l.title).join(', ')} on ${term.academicYear} Term ${term.term}: refund or credit the school`);
    e.code = 'DOUBLE_PAID_COURSES';
    throw e;
  }
}

async function fulfillSchoolTerm(payment) {
  const SchoolTerm = require('../../models/SchoolTerm');
  const term = await SchoolTerm.findOne({ _id: payment.termId, schoolId: payment.schoolId });
  if (!term) throw new Error('The school term this payment was for no longer exists');
  if ((payment.schoolCourses || []).length) return fulfillSchoolTermCourses(payment, term);

  // Idempotent: a term records each payment reference once.
  const ref = payment.gateway?.reference || String(payment._id);
  if ((term.billing.notes || '').includes(ref)) return;

  const seats = payment.seats || 0;
  const wasPaid = ['paid', 'waived'].includes(term.billing.status);
  term.billing.studentsPaid = (wasPaid ? term.billing.studentsPaid || 0 : 0) + seats;
  term.billing.amount = (wasPaid ? term.billing.amount || 0 : 0) + payment.amount;
  if (seats > 0) term.billing.pricePerStudent = Math.round(payment.amount / seats);
  if (term.billing.status !== 'waived') term.billing.status = 'paid';
  term.billing.paidAt = new Date();
  term.billing.method = `iTechPay · ${METHOD_LABEL[payment.paymentMethod] || payment.paymentMethod}`;
  term.billing.reference = ref;
  term.billing.recordedBy = payment.userId?._id || payment.userId;
  const line = `${new Date().toISOString().slice(0, 10)}: ${seats} students, RWF ${payment.amount.toLocaleString()} (${ref})`;
  term.billing.notes = [term.billing.notes, line].filter(Boolean).join('\n').slice(-500);
  await term.save();
  await notifySchoolTermPaid(payment, term, `${seats} students`);
}

async function fulfillPayment(payment, { actorId = null } = {}) {
  switch (payment.purpose) {
    case 'teacher_guide': return fulfillTeacherGuide(payment, { actorId });
    case 'school_term': return fulfillSchoolTerm(payment, { actorId });
    case 'course_bundle': return require('../bundles.service').fulfilPass(payment, { actorId });
    default: return fulfillCourse(payment, { actorId });
  }
}

/** Undo access when an approved payment is reversed (failed/cancelled by an admin). */
async function revokePayment(payment) {
  if (payment.purpose === 'teacher_guide') {
    await require('../../models/TeacherAssignment').updateOne(
      { paymentId: payment._id, source: 'guide_purchase' }, { $set: { isActive: false } });
  }
  // Course enrollments and school terms are left to the admin on purpose
  // (existing behaviour: reversing a course payment never removed the enrollment).
}

module.exports = { fulfillPayment, revokePayment, METHOD_LABEL };
