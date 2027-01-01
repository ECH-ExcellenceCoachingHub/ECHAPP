/**
 * An admin gives one learner several courses at once.
 *
 *   POST /api/admin/students/:id/courses
 *     { courseIds: [...], bundles?: [{ bundleId, planId? }], mode, trialDays?, paymentMethod?, reference?, contactInfo?, notes? }
 *
 *   mode 'trial'   — free for trialDays (1–365) days. No payment is recorded;
 *                    the course closes at the end date unless the learner pays.
 *   mode 'paid'    — the learner already paid outside the app: one approved
 *                    payment per course is recorded and the course opens
 *                    for the chosen payment option (plans: { courseId: planId },
 *                    else the cheapest option / the course's own access period).
 *   mode 'request' — a pending payment request per course (the old flow); the
 *                    course opens when an admin approves it.
 *
 * Course packs (2027-01-01) follow the same three modes:
 *   trial   — every course of the pack opens free for trialDays days (no pass);
 *   paid    — an approved course_bundle payment for the chosen option: the
 *             learner's pack pass starts, or is extended after its end date;
 *   request — a pending course_bundle payment; approving it opens the pack.
 * A course picked together with a pack that holds it is not given twice.
 *
 * Each course and pack is handled on its own; the answer lists what happened to each one.
 */
const mongoose = require('mongoose');
const Enrollment = require('../../models/Enrollment');
const Course = require('../../models/Course');
const Payment = require('../../models/Payment');
const User = require('../../models/User');
const CourseBundle = require('../../models/CourseBundle');
const BundlePass = require('../../models/BundlePass');
const bundles = require('../../services/bundles.service');
const { fulfillPayment } = require('../../services/payments/fulfillment.service');
const coursePlans = require('../../services/payments/coursePlans.service');
const { sendSuccess, sendError, sendNotFound } = require('../../utils/response.utils');

const MODES = ['trial', 'paid', 'request'];
const METHODS = ['mtn_momo', 'airtel_money', 'card'];
const DAY = 24 * 3600 * 1000;

async function findLearner(id) {
  if (mongoose.isValidObjectId(id)) {
    const byId = await User.findById(id);
    if (byId) return byId;
  }
  return User.findOne({ firebaseUid: String(id) });
}

const newTransactionId = () => `TXN${Date.now()}${Math.random().toString(36).slice(2, 11).toUpperCase()}`;

/** Free trial: new enrollment, or the existing one reopened with a new end date. */
async function giveTrial(user, course, days, adminId) {
  const existing = await Enrollment.findOne({ userId: user._id, courseId: course._id, status: Enrollment.ANY_STATUS });
  const now = new Date();
  const endsAt = new Date(now.getTime() + days * DAY);
  const grant = { kind: 'trial', days, grantedBy: adminId, grantedAt: now };

  if (!existing) {
    await Enrollment.create({ userId: user._id, courseId: course._id, completionStatus: 'enrolled', accessExpirationDate: endsAt, accessGrant: grant });
    await Course.findByIdAndUpdate(course._id, { $inc: { enrollmentCount: 1 } });
    return { ok: true, message: `Free trial until ${endsAt.toISOString().slice(0, 10)}` };
  }

  const expired = existing.accessExpirationDate && now > existing.accessExpirationDate;
  const paid = !!existing.paymentId && existing.accessGrant?.kind !== 'trial';
  if (existing.status === 'active' && !expired && (paid || !existing.accessExpirationDate) && existing.accessGrant?.kind !== 'trial') {
    return { ok: false, message: 'Already has this course' };
  }
  if (existing.status !== 'active') {
    existing.setStatus('active', { changedBy: adminId, reason: `Free trial for ${days} days` });
    if (existing.unenrolledAt) {
      existing.unenrolledAt = null;
      await Course.findByIdAndUpdate(course._id, { $inc: { enrollmentCount: 1 } });
    }
  }
  existing.accessExpirationDate = endsAt;
  existing.accessGrant = grant;
  await existing.save();
  return { ok: true, message: `Free trial until ${endsAt.toISOString().slice(0, 10)}` };
}

/** Paid outside the app: an approved payment, then the normal fulfilment. */
function planFor(course, b) {
  return coursePlans.pickPlan(course, b.plans && typeof b.plans === 'object' ? b.plans[String(course._id)] : null);
}

async function recordPaid(user, course, b, adminId) {
  const any = await Enrollment.findOne({ userId: user._id, courseId: course._id, status: Enrollment.ANY_STATUS });
  const block = coursePlans.payBlock(any, { paidBefore: !!any?.paymentId });
  if (block) return { ok: false, message: block.status === 403 ? 'Suspended: reinstate the learner first' : 'Already has this course' };
  const plan = planFor(course, b);
  const payment = new Payment({
    userId: user._id,
    courseId: course._id,
    amount: plan.price,
    plan,
    currency: 'RWF',
    paymentMethod: b.paymentMethod,
    transactionId: newTransactionId(),
    contactInfo: String(b.contactInfo || user.phone || user.email || 'Recorded by admin').slice(0, 200),
    status: 'approved',
    adminInitiated: true,
    initiatedBy: adminId,
    paymentDate: new Date(),
    adminApproval: {
      approvedBy: adminId,
      approvedAt: new Date(),
      adminNotes: [b.reference && `Reference: ${String(b.reference).slice(0, 120)}`, b.notes && String(b.notes).slice(0, 300)].filter(Boolean).join(' · ') || 'Paid outside the app, recorded by admin',
    },
  });
  await payment.save();
  await fulfillPayment(payment, { actorId: adminId });
  // An expired enrollment that was paid again opens fresh.
  const e = await Enrollment.findOne({ userId: user._id, courseId: course._id, status: Enrollment.ANY_STATUS });
  if (e) {
    let changed = false;
    if (e.accessExpirationDate && new Date() > e.accessExpirationDate) { e.accessExpirationDate = null; changed = true; }
    if (e.status !== 'active') { e.setStatus('active', { changedBy: adminId, reason: 'Payment recorded by admin' }); changed = true; }
    if (e.accessGrant?.kind !== 'paid') { e.accessGrant = { kind: 'paid', grantedBy: adminId, grantedAt: new Date() }; changed = true; }
    if (changed) await e.save();
  }
  const ends = e?.accessExpirationDate ? ` · until ${e.accessExpirationDate.toISOString().slice(0, 10)}` : '';
  return { ok: true, message: `Paid ${plan.label} · RWF ${Number(plan.price).toLocaleString()} recorded${ends}` };
}

/** Pending request: the learner is asked to pay; an admin approves it later. */
async function requestPayment(user, course, b, adminId) {
  const any = await Enrollment.findOne({ userId: user._id, courseId: course._id, status: Enrollment.ANY_STATUS });
  if (coursePlans.payBlock(any, { paidBefore: !!any?.paymentId })) return { ok: false, message: 'Already has this course' };
  const plan = planFor(course, b);
  if (await Payment.exists({ userId: user._id, courseId: course._id, status: { $in: ['pending', 'admin_review'] } })) {
    return { ok: false, message: 'A payment request is already open' };
  }
  await Payment.create({
    userId: user._id,
    courseId: course._id,
    amount: plan.price,
    plan,
    currency: 'RWF',
    paymentMethod: b.paymentMethod,
    transactionId: newTransactionId(),
    contactInfo: String(b.contactInfo || user.phone || user.email || '-').slice(0, 200),
    status: 'pending',
    adminInitiated: true,
    initiatedBy: adminId,
  });
  return { ok: true, message: `Payment request: ${plan.label} · RWF ${Number(plan.price).toLocaleString()}` };
}

const until = (d) => (d ? ` until ${new Date(d).toISOString().slice(0, 10)}` : ' for life');

function packPayment(user, bundle, plan, b, adminId, status) {
  const approved = status === 'approved';
  return new Payment({
    userId: user._id,
    purpose: 'course_bundle',
    bundleId: bundle._id,
    amount: plan.price,
    plan,
    currency: 'RWF',
    paymentMethod: b.paymentMethod,
    transactionId: newTransactionId(),
    contactInfo: String(b.contactInfo || user.phone || user.email || (approved ? 'Recorded by admin' : '-')).slice(0, 200),
    status,
    adminInitiated: true,
    initiatedBy: adminId,
    ...(approved ? {
      paymentDate: new Date(),
      adminApproval: {
        approvedBy: adminId,
        approvedAt: new Date(),
        adminNotes: [b.reference && `Reference: ${String(b.reference).slice(0, 120)}`, b.notes && String(b.notes).slice(0, 300)].filter(Boolean).join(' · ') || 'Pack paid outside the app, recorded by admin',
      },
    } : {}),
  });
}

/** One pack for one learner, in the chosen mode. */
async function givePack(user, bundle, planId, mode, days, b, adminId) {
  if (mode === 'trial') {
    const ids = await bundles.courseIdsOf(bundle);
    const courses = await Course.find({ _id: { $in: ids } }).select('title').lean();
    let n = 0;
    for (const c of courses) if ((await giveTrial(user, c, days, adminId)).ok) n++;
    const endsAt = new Date(Date.now() + days * DAY).toISOString().slice(0, 10);
    return n ? { ok: true, message: `Free trial of ${n} course${n === 1 ? '' : 's'} until ${endsAt}` } : { ok: false, message: 'Already has every course of the pack' };
  }
  if (!coursePlans.activePlans(bundle).length) return { ok: false, message: 'This pack has no payment option' };
  const plan = coursePlans.pickPlan(bundle, planId);
  const pass = await BundlePass.findOne({ userId: user._id, bundleId: bundle._id }).lean();
  if (pass && pass.endsAt === null) return { ok: false, message: 'Already has this pack for life' };
  if (mode === 'request') {
    if (await Payment.exists({ userId: user._id, bundleId: bundle._id, purpose: 'course_bundle', status: { $in: ['pending', 'admin_review'] } })) {
      return { ok: false, message: 'A payment request is already open' };
    }
    await packPayment(user, bundle, plan, b, adminId, 'pending').save();
    return { ok: true, message: `Payment request: ${plan.label} · RWF ${Number(plan.price).toLocaleString()}` };
  }
  const payment = packPayment(user, bundle, plan, b, adminId, 'approved');
  await payment.save();
  await fulfillPayment(payment, { actorId: adminId });
  const now = await BundlePass.findOne({ userId: user._id, bundleId: bundle._id }).lean();
  return { ok: true, message: `Paid ${plan.label} · RWF ${Number(plan.price).toLocaleString()} recorded · pack open${until(now?.endsAt)}` };
}

const assignCourses = async (req, res) => {
  try {
    const b = req.body || {};
    const mode = MODES.includes(b.mode) ? b.mode : null;
    if (!mode) return sendError(res, 'Choose how the courses are given: trial, paid or request', 400);
    let ids = [...new Set((Array.isArray(b.courseIds) ? b.courseIds : []).map(String))].filter((x) => mongoose.isValidObjectId(x));
    const packReqs = (Array.isArray(b.bundles) ? b.bundles : [])
      .map((x) => ({ bundleId: String(x?.bundleId || ''), planId: x?.planId ? String(x.planId) : null }))
      .filter((x, i, all) => mongoose.isValidObjectId(x.bundleId) && all.findIndex((y) => y.bundleId === x.bundleId) === i);
    if (!ids.length && !packReqs.length) return sendError(res, 'Choose at least one course or pack', 400);
    if (ids.length > 50) return sendError(res, 'Choose at most 50 courses at a time', 400);
    if (packReqs.length > 5) return sendError(res, 'Choose at most 5 packs at a time', 400);

    let days = 0;
    if (mode === 'trial') {
      days = parseInt(b.trialDays, 10);
      if (!(days >= 1 && days <= 365)) return sendError(res, 'The trial must last between 1 and 365 days', 400);
    } else if (!METHODS.includes(b.paymentMethod)) {
      return sendError(res, 'Choose the payment method', 400);
    }

    const user = await findLearner(req.params.id);
    if (!user) return sendNotFound(res, 'Student not found');
    const adminId = req.user._id || req.user.id;

    const results = [];
    // Packs first; their courses are then left out of the single courses.
    const packs = await CourseBundle.find({ _id: { $in: packReqs.map((x) => x.bundleId) } }).lean();
    const packById = new Map(packs.map((p) => [String(p._id), p]));
    const inPacks = new Set();
    for (const pr of packReqs) {
      const bundle = packById.get(pr.bundleId);
      if (!bundle) { results.push({ bundleId: pr.bundleId, ok: false, message: 'Course pack not found' }); continue; }
      const base = { bundleId: pr.bundleId, title: `${bundle.title} (pack)` };
      try {
        const r = await givePack(user, bundle, pr.planId, mode, days, b, adminId);
        if (r.ok) for (const id of await bundles.courseIdsOf(bundle)) inPacks.add(String(id));
        results.push({ ...base, ...r });
      } catch (e) {
        if (!(e instanceof coursePlans.PlanError)) console.error('[admin] assign pack failed:', e.message);
        results.push({ ...base, ok: false, message: e.message });
      }
    }
    const skipped = ids.filter((id) => inPacks.has(id));
    ids = ids.filter((id) => !inPacks.has(id));

    const courses = await Course.find({ _id: { $in: ids } }).select('title price pricingPlans accessDuration accessDurationUnit accessDurationDays').lean();
    const byId = new Map(courses.map((c) => [String(c._id), c]));
    if (skipped.length) {
      const titles = await Course.find({ _id: { $in: skipped } }).select('title').lean();
      for (const c of titles) results.push({ courseId: String(c._id), title: c.title, ok: true, message: 'Included in the pack' });
    }
    for (const id of ids) {
      const course = byId.get(id);
      if (!course) { results.push({ courseId: id, ok: false, message: 'Course not found' }); continue; }
      const base = { courseId: id, title: course.title };
      if (mode !== 'trial' && !(Number(course.price) > 0)) { results.push({ ...base, ok: false, message: 'Free course: use a trial or let the learner enroll' }); continue; }
      try {
        const r = mode === 'trial' ? await giveTrial(user, course, days, adminId)
          : mode === 'paid' ? await recordPaid(user, course, b, adminId)
            : await requestPayment(user, course, b, adminId);
        results.push({ ...base, ...r });
      } catch (e) {
        if (e instanceof coursePlans.PlanError) { results.push({ ...base, ok: false, message: e.message }); continue; }
        console.error('[admin] assign course failed:', e.message);
        results.push({ ...base, ok: false, message: e.message });
      }
    }

    const done = results.filter((r) => r.ok);
    if (done.length) {
      try {
        const Notification = require('../../models/Notification');
        const titles = done.filter((r) => r.message !== 'Included in the pack').map((r) => r.title).join(', ');
        const msg = mode === 'trial' ? `You have a free ${days}-day trial of: ${titles}.`
          : mode === 'paid' ? `Your payment was recorded. You now have: ${titles}.`
            : `Please complete payment for: ${titles}.`;
        await Notification.createNotification({ userId: user._id, title: mode === 'request' ? 'Payment requested' : 'New courses', message: msg, type: mode === 'request' ? 'payment' : 'course', data: { courseIds: done.map((r) => r.courseId).filter(Boolean), bundleIds: done.map((r) => r.bundleId).filter(Boolean) } });
      } catch (e) {
        console.error('[admin] assign course notification failed:', e.message);
      }
    }

    const n = done.length;
    return sendSuccess(res, { mode, trialDays: days || null, results }, `${n} of ${results.length} done`);
  } catch (error) {
    console.error('assignCourses failed:', error);
    return sendError(res, 'Could not assign the courses', 500, error.message);
  }
};

module.exports = { assignCourses, giveTrial };
