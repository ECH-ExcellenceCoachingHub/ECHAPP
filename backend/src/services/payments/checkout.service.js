/**
 * Automatic payments through iTechPay for every paid ECH service.
 *
 *   start()   validates what is being bought (the SERVER sets the price),
 *             asks iTechPay to charge the customer, stores a pending Payment.
 *   refresh() asks iTechPay for the live status and, once paid, claims the
 *             payment atomically and fulfils it (fulfillment.service).
 *
 * refresh() is reached four ways, because the iTechPay webhook is not reliably
 * delivered: the webhook, the app polling while the user waits, a background
 * sweeper (user closed the app), and an admin "check again" button. The atomic
 * claim (status pending/failed/cancelled → completed) means only one of them
 * ever fulfils a payment.
 */
const mongoose = require('mongoose');
const Payment = require('../../models/Payment');
const Course = require('../../models/Course');
const Enrollment = require('../../models/Enrollment');
const User = require('../../models/User');
const itecpay = require('./itecpay.service');
const { fulfillPayment } = require('./fulfillment.service');

const MIN = 60 * 1000;
// After this long with no answer from iTechPay the app stops waiting and shows
// "failed". The sweeper keeps checking for SWEEP_WINDOW in case money still arrives.
const TIMEOUT = { mtn_momo: 10 * MIN, airtel_money: 10 * MIN, card: 60 * MIN };
const SWEEP_WINDOW = 48 * 60 * MIN;
const MIN_RECHECK_MS = 4000;

const DEFAULT_COMMISSION_RATE = 0.03;
const COMMISSION_ENV = {
  mtn_momo: 'ITECPAY_COMMISSION_MTN_MOMO',
  airtel_money: 'ITECPAY_COMMISSION_AIRTEL_MONEY',
  card: 'ITECPAY_COMMISSION_CARD',
};

function commissionRate(method) {
  const raw = process.env[COMMISSION_ENV[method]] ?? process.env.ITECPAY_COMMISSION_DEFAULT;
  const parsed = Number.parseFloat(String(raw ?? DEFAULT_COMMISSION_RATE));
  const rate = Number.isFinite(parsed) ? (parsed > 1 ? parsed / 100 : parsed) : DEFAULT_COMMISSION_RATE;
  return Math.min(Math.max(rate, 0), 0.2);
}

function amountWithinCommission(expected, reported, method) {
  const rate = commissionRate(method);
  const minAcceptable = Math.floor(expected * (1 - rate));
  return { accepted: reported >= minAcceptable && reported <= expected, rate, minAcceptable };
}

class CheckoutError extends Error {
  constructor(message, status = 400, extra = {}) {
    super(message);
    this.status = status;
    this.extra = extra;
  }
}

const idOf = (v) => String(v?._id || v || '');

/** Same set of courses (ignores order and prices). */
function sameCourses(a = [], b = []) {
  const key = (c) => (c.bundleId ? `b:${idOf(c.bundleId)}` : idOf(c.courseId));
  const x = new Set((a || []).map(key));
  const y = new Set((b || []).map(key));
  return x.size === y.size && [...x].every((id) => y.has(id));
}

// ── What is being bought ─────────────────────────────────────────────────────

async function quoteCourse(user, body) {
  const { courseId } = body;
  if (!mongoose.isValidObjectId(courseId)) throw new CheckoutError('Course not found', 404);
  const course = await Course.findById(courseId).select('title price pricingPlans accessDuration accessDurationUnit accessDurationDays schoolAccess').lean();
  if (!course) throw new CheckoutError('Course not found', 404);
  const coursePlans = require('./coursePlans.service');

  const { hasSchoolCourseAccess } = require('../school/subscription.service');
  if (await hasSchoolCourseAccess(user._id, course)) {
    throw new CheckoutError('Your school already gives you this course for free. Enroll directly from the course page.');
  }
  let plan;
  try {
    plan = coursePlans.pickPlan(course, body.planId);
  } catch (e) {
    throw new CheckoutError(e.message, e.status || 400);
  }
  if (!(plan.price > 0)) throw new CheckoutError('This course is free. Enroll directly from the course page.');

  // New learners, admin trials and access with an end date (renewal) may pay.
  const enrollment = await Enrollment.findOne({ userId: user._id, courseId, status: Enrollment.ANY_STATUS });
  const paidBefore = !!enrollment?.paymentId || !!(await Payment.exists({ userId: user._id, courseId, status: { $in: ['completed', 'approved'] } }));
  const block = coursePlans.payBlock(enrollment, { paidBefore });
  if (block) throw new CheckoutError(block.message, block.status);

  const many = coursePlans.activePlans(course).length > 0;
  return {
    purpose: 'course',
    courseId: course._id,
    amount: plan.price,
    plan,
    label: many ? `${course.title} · ${plan.label} (${coursePlans.periodLabel(plan)})` : course.title,
    match: { courseId: course._id, purpose: { $in: ['course', null] } },
  };
}

/** A course pack for a private learner: one of the pack's payment options. */
async function quoteBundle(user, body) {
  const CourseBundle = require('../../models/CourseBundle');
  const BundlePass = require('../../models/BundlePass');
  const coursePlans = require('./coursePlans.service');
  if (!mongoose.isValidObjectId(body.bundleId)) throw new CheckoutError('Course pack not found', 404);
  const bundle = await CourseBundle.findById(body.bundleId).lean();
  if (!bundle || !bundle.isActive || !bundle.forPrivate) throw new CheckoutError('This course pack is not available', 404);
  if (!coursePlans.activePlans(bundle).length) throw new CheckoutError('This course pack has no payment option yet. Please contact ECH.');
  let plan;
  try {
    plan = coursePlans.pickPlan(bundle, body.planId);
  } catch (e) {
    throw new CheckoutError(e.message, e.status || 400);
  }
  const pass = await BundlePass.findOne({ userId: user._id, bundleId: bundle._id }).lean();
  if (pass && pass.endsAt === null) throw new CheckoutError('You already have this course pack for life.');
  return {
    purpose: 'course_bundle',
    bundleId: bundle._id,
    amount: plan.price,
    plan,
    label: `${bundle.title} · ${plan.label} (${coursePlans.periodLabel(plan)})`,
    match: { bundleId: bundle._id, purpose: 'course_bundle' },
  };
}

async function quoteTeacherGuide(user, body) {
  if (user.role !== 'instructor') throw new CheckoutError('Teachers only', 403);
  const access = require('../teacherAccess.service');
  if (access.isSelfRegisteredTeacher(user) && user.teacherStatus !== 'approved') {
    const reason = await access.blockReason(user);
    throw new CheckoutError(reason?.message || 'Your teacher account is not approved yet', 403, reason || {});
  }
  const { courseId } = body;
  if (!mongoose.isValidObjectId(courseId)) throw new CheckoutError('Course not found', 404);
  const course = await Course.findById(courseId).select('title teacherGuide').lean();
  if (!course || !course.teacherGuide?.enabled) throw new CheckoutError('This teacher\'s guide is not available', 404);
  const price = course.teacherGuide.price || 0;
  if (!(price > 0)) throw new CheckoutError('This teacher\'s guide is free. Request it from the catalog.');

  const TeacherAssignment = require('../../models/TeacherAssignment');
  if (await TeacherAssignment.exists({ teacherId: user._id, courseId, isActive: true })) {
    throw new CheckoutError('You already have this course');
  }
  return { purpose: 'teacher_guide', courseId: course._id, amount: price, label: `Teacher's guide: ${course.title}`, match: { courseId: course._id, purpose: 'teacher_guide' } };
}

async function quoteSchoolTerm(user, body) {
  const School = require('../../models/School');
  const SchoolTerm = require('../../models/SchoolTerm');
  const { canManageSchool } = require('../school/access.service');

  const schoolId = body.schoolId === 'me' || !body.schoolId ? user.schoolId : body.schoolId;
  if (!mongoose.isValidObjectId(schoolId) || !mongoose.isValidObjectId(body.termId)) throw new CheckoutError('Term not found', 404);
  const school = await School.findById(schoolId).lean();
  if (!school) throw new CheckoutError('School not found', 404);
  if (!canManageSchool(user, school._id)) throw new CheckoutError('Only the school administration can pay for the school.', 403);

  const term = await SchoolTerm.findOne({ _id: body.termId, schoolId: school._id }).lean();
  if (!term) throw new CheckoutError('Term not found', 404);
  if (term.billing?.status === 'waived') throw new CheckoutError('ECH has waived payment for this term.');
  if (term.endDate < new Date()) throw new CheckoutError('This term has already ended.');

  const billing = require('../school/billing.service');
  if (billing.isPerCourse(term)) {
    if (!Array.isArray(body.courseIds)) {
      // An app from before per-course billing sends a number of students.
      throw new CheckoutError('Your school now pays per course. Please update the ECH app to choose the courses for this term.', 426, { code: 'APP_UPDATE_REQUIRED' });
    }
    let q;
    try {
      q = await billing.quoteCourses(school, term, body.courseIds, body.students, body.bundleIds);
    } catch (e) {
      if (e instanceof billing.BillingError) throw new CheckoutError(e.message, e.status, e.extra);
      throw e;
    }
    const topUp = (term.billing?.courses || []).length > 0 || (term.billing?.bundles || []).length > 0;
    const n = q.lines.filter((l) => !l.extraPlaces && l.courseId).length;
    const packs = q.lines.filter((l) => !l.extraPlaces && l.bundleId).length;
    const what = [n ? `${n} course${n === 1 ? '' : 's'}` : null, packs ? `${packs} pack${packs === 1 ? '' : 's'}` : null].filter(Boolean).join(' + ');
    const parts = [what || null, q.students ? `${q.students} students` : null].filter(Boolean).join(' × ');
    return {
      purpose: 'school_term',
      schoolId: school._id,
      termId: term._id,
      schoolCourses: q.lines,
      seats: q.students || undefined,
      amount: q.amount,
      label: `${school.name} · ${term.academicYear} Term ${term.term} · ${parts}${topUp ? ' (added)' : ''}`,
      match: { termId: term._id, purpose: 'school_term' },
    };
  }

  const seats = parseInt(body.students ?? body.seats, 10);
  if (!(seats >= 1 && seats <= 100000)) throw new CheckoutError('Enter how many students to pay for (at least 1).');
  const price = school.pricePerStudentPerTerm || term.billing?.pricePerStudent || 0;
  if (!(price > 0)) throw new CheckoutError('ECH has not set a price for your school yet. Please contact ECH.');

  const topUp = term.billing?.status === 'paid';
  return {
    purpose: 'school_term',
    schoolId: school._id,
    termId: term._id,
    seats,
    amount: seats * price,
    label: `${school.name} · ${term.academicYear} Term ${term.term}${topUp ? ' (more students)' : ''}`,
    match: { termId: term._id, purpose: 'school_term' },
  };
}

async function quote(user, body) {
  switch (body.purpose || 'course') {
    case 'course': return quoteCourse(user, body);
    case 'teacher_guide': return quoteTeacherGuide(user, body);
    case 'course_bundle': return quoteBundle(user, body);
    case 'school_term': return quoteSchoolTerm(user, body);
    default: throw new CheckoutError('Unknown purchase type');
  }
}

// ── Start ────────────────────────────────────────────────────────────────────

const view = (p) => ({
  paymentId: p._id,
  reference: p.gateway?.reference,
  transactionId: p.transactionId,
  purpose: p.purpose,
  courseId: p.courseId ? idOf(p.courseId) : null,
  bundleId: p.bundleId ? idOf(p.bundleId) : null,
  schoolId: p.schoolId ? idOf(p.schoolId) : null,
  termId: p.termId ? idOf(p.termId) : null,
  seats: p.seats || null,
  plan: p.plan?.label ? { planId: p.plan.planId ? idOf(p.plan.planId) : null, label: p.plan.label, price: p.plan.price, durationValue: p.plan.durationValue ?? null, durationUnit: p.plan.durationUnit } : null,
  schoolCourses: (p.schoolCourses || []).length
    ? p.schoolCourses.map((c) => ({ courseId: c.courseId ? idOf(c.courseId) : null, bundleId: c.bundleId ? idOf(c.bundleId) : null, title: c.title, price: c.price }))
    : null,
  amount: p.amount,
  currency: p.currency,
  paymentMethod: p.paymentMethod,
  phone: p.gateway?.phone || null,
  paymentUrl: p.gateway?.paymentUrl || null,
  status: p.status,
  gatewayStatus: p.gateway?.lastStatus || null,
  failureReason: p.gateway?.failureReason || null,
  createdAt: p.createdAt,
  timeoutAt: new Date(new Date(p.createdAt).getTime() + (TIMEOUT[p.paymentMethod] || 10 * MIN)),
});

async function start(userId, body = {}) {
  const user = await User.findById(userId).lean();
  if (!user) throw new CheckoutError('User not found', 404);

  const method = String(body.paymentMethod || body.method || '');
  if (!['mtn_momo', 'airtel_money', 'card'].includes(method)) throw new CheckoutError('Choose MTN MoMo, Airtel Money or card');
  if (!itecpay.isConfigured(method)) throw new CheckoutError('This payment method is not available yet. Please choose another one.', 503);

  const q = await quote(user, body);

  // A payment for the same thing still in flight: hand it back so the app
  // resumes waiting instead of sending the customer a second prompt.
  const inFlight = await Payment.findOne({ userId: user._id, ...q.match, 'gateway.provider': 'itecpay', status: 'pending' }).sort({ createdAt: -1 });
  if (inFlight) {
    const fresh = await refresh(inFlight, { via: 'poll' }).catch(() => inFlight);
    if (fresh.status === 'pending' && Date.now() - fresh.createdAt < (TIMEOUT[fresh.paymentMethod] || 10 * MIN)) {
      // A school paying for a different set of courses must not resume the other payment.
      const otherPlan = q.plan && String(fresh.plan?.planId || '') !== String(q.plan.planId || '');
      if (otherPlan) {
        throw new CheckoutError('A payment for another option of this course is still waiting for approval on your phone. Approve or reject it first, then try again.', 409, { payment: view(fresh) });
      }
      if (q.schoolCourses && !sameCourses(fresh.schoolCourses, q.schoolCourses)) {
        throw new CheckoutError('Another payment for this term is still waiting for approval on the phone. Approve or reject it first, then try again.', 409, { payment: view(fresh) });
      }
      if (fresh.paymentMethod === method) return { ...view(fresh), resumed: true };
      throw new CheckoutError('A payment for this is already waiting for approval on your phone. Approve it, or wait a few minutes and try again.', 409, { payment: view(fresh) });
    }
    if (fresh.status === 'completed') throw new CheckoutError('This was already paid.', 409, { payment: view(fresh) });
  }

  let phone = null;
  let email = null;
  if (method === 'card') {
    email = String(body.email || user.email || '').trim();
    if (!/^\S+@\S+\.\S+$/.test(email)) throw new CheckoutError('Enter your email address for card payment');
  } else {
    phone = itecpay.normalizePhone(body.phone || user.phone);
    if (!phone) throw new CheckoutError('Enter the mobile money number to charge (07XXXXXXXX)');
    if (!itecpay.phoneMatchesMethod(phone, method)) {
      throw new CheckoutError(method === 'mtn_momo'
        ? 'That is not an MTN number (078/079). Choose Airtel Money or enter an MTN number.'
        : 'That is not an Airtel number (072/073). Choose MTN MoMo or enter an Airtel number.');
    }
  }

  let gw;
  try {
    gw = await itecpay.createPaymentRequest({ amount: q.amount, method, phone, email });
  } catch (e) {
    console.error('[payments] iTechPay start failed:', e.message);
    throw new CheckoutError(e.message || 'Could not start the payment. Please try again.', e.isConfigError ? 503 : 502);
  }

  // Old manual requests for the same thing (made before online payment existed)
  // would keep the course page stuck on "waiting for admin": retire them.
  // 'admin_review' ones are left alone (the user said they already paid).
  await Payment.updateMany(
    { userId: user._id, ...q.match, 'gateway.provider': { $exists: false }, status: 'pending' },
    { $set: { status: 'cancelled', 'adminApproval.adminNotes': `Replaced by online payment ${gw.reference}` } }
  );

  const payment = await Payment.create({
    userId: user._id,
    courseId: q.courseId,
    bundleId: q.bundleId,
    schoolId: q.schoolId,
    termId: q.termId,
    seats: q.seats,
    schoolCourses: q.schoolCourses,
    plan: q.plan,
    purpose: q.purpose,
    amount: q.amount,
    currency: 'RWF',
    paymentMethod: method,
    transactionId: `ITP${Date.now()}${Math.random().toString(36).slice(2, 7).toUpperCase()}`,
    contactInfo: phone || email,
    status: 'pending',
    gateway: {
      provider: 'itecpay',
      reference: gw.reference,
      gatewayId: gw.gatewayId,
      paymentUrl: gw.paymentUrl,
      phone,
      lastStatus: 'initiated',
    },
  });
  const savedPhone = await rememberPhone(user, phone);
  return { ...view(payment), label: q.label, ...(savedPhone ? { savedPhone } : {}) };
}

/**
 * The app no longer asks for a phone number during sign-up: the first mobile
 * money number a user pays with becomes their profile phone, when they have
 * none yet and no other account uses it. Never fails the payment.
 * Returns the saved number, or null.
 */
async function rememberPhone(user, phone) {
  if (!phone || String(user.phone || '').trim()) return null;
  try {
    const local = itecpay.normalizePhone(phone);
    if (!local) return null;
    const variants = [local, `+250${local.slice(1)}`, `250${local.slice(1)}`];
    const taken = await User.exists({ _id: { $ne: user._id }, phone: { $in: variants } });
    if (taken) return null;
    const r = await User.updateOne(
      { _id: user._id, $or: [{ phone: { $exists: false } }, { phone: null }, { phone: '' }] },
      { $set: { phone: local } }
    );
    return r.modifiedCount ? local : null;
  } catch (e) {
    // A race on the unique index, or anything else: the payment still goes on.
    console.warn('[payments] could not save the payer phone to the profile:', e.message);
    return null;
  }
}

// ── Confirm ──────────────────────────────────────────────────────────────────

async function onFulfilmentProblem(payment, reason) {
  await Payment.updateOne({ _id: payment._id }, { $set: { status: 'admin_review', 'gateway.failureReason': reason.slice(0, 300) } });
  try {
    const admins = await User.find({ role: 'admin', isActive: { $ne: false } }).select('_id').lean();
    await require('../../controllers/teacherAccess.controller').notify(admins.map((a) => a._id),
      'Online payment needs a look',
      `iTechPay payment ${payment.gateway?.reference} (RWF ${payment.amount.toLocaleString()}) was paid but could not be applied: ${reason}. Open Payments to approve it.`,
      { type: 'payment_review', paymentId: String(payment._id) });
  } catch (_) { /* best effort */ }
}

/**
 * Checks a gateway payment with iTechPay and fulfils it once paid.
 * Returns the (re-read) payment. Never throws for "still pending".
 */
async function refresh(paymentOrId, { via = 'poll', force = false } = {}) {
  let payment = paymentOrId?._id ? paymentOrId : await Payment.findById(paymentOrId);
  if (!payment || payment.gateway?.provider !== 'itecpay') return payment;
  if (['completed', 'approved', 'admin_review'].includes(payment.status)) return payment;
  if (!force && payment.gateway.lastCheckedAt && Date.now() - payment.gateway.lastCheckedAt < MIN_RECHECK_MS) return payment;

  let result;
  try {
    result = await itecpay.verifyPayment(payment.gateway.reference, payment.paymentMethod);
  } catch (e) {
    await Payment.updateOne({ _id: payment._id }, { $set: { 'gateway.lastCheckedAt': new Date() }, $inc: { 'gateway.checks': 1 } });
    console.warn(`[payments] verify ${payment.gateway.reference} failed: ${e.message}`);
    return Payment.findById(payment._id);
  }

  const base = {
    'gateway.lastStatus': result.status,
    'gateway.lastCheckedAt': new Date(),
    ...(result.transactionId ? { 'gateway.gatewayTransactionId': String(result.transactionId) } : {}),
    ...(result.amount != null ? { 'gateway.amountReported': result.amount } : {}),
  };

  if (result.state === 'paid') {
    const claimed = await Payment.findOneAndUpdate(
      { _id: payment._id, status: { $in: ['pending', 'failed', 'cancelled'] } },
      { $set: { ...base, status: 'completed', paymentDate: new Date(), 'gateway.confirmedBy': via, 'gateway.failureReason': null }, $inc: { 'gateway.checks': 1 } },
      { new: true }
    );
    if (!claimed) return Payment.findById(payment._id); // someone else got there first

    if (result.amount != null && result.amount > 0 && result.amount < claimed.amount) {
      const commission = amountWithinCommission(claimed.amount, result.amount, claimed.paymentMethod);
      if (commission.accepted) {
        await Payment.updateOne({ _id: claimed._id }, {
          $set: {
            'gateway.commissionRate': commission.rate,
            'gateway.commissionAccepted': true,
            'gateway.expectedAmount': claimed.amount,
          },
        });
        console.log(`[payments] ${claimed.gateway.reference} accepted with gateway commission: reported RWF ${result.amount}, expected RWF ${claimed.amount}, rate ${commission.rate}`);
      } else {
        await Payment.updateOne({ _id: claimed._id }, {
          $set: {
            'gateway.commissionRate': commission.rate,
            'gateway.commissionAccepted': false,
            'gateway.expectedAmount': claimed.amount,
          },
        });
        await onFulfilmentProblem(
          claimed,
          `iTechPay reports RWF ${result.amount}, expected RWF ${claimed.amount} (min acceptable RWF ${commission.minAcceptable} at ${(commission.rate * 100).toFixed(2)}% commission)`
        );
        return Payment.findById(claimed._id);
      }
    }
    try {
      await fulfillPayment(claimed);
      console.log(`[payments] ✅ ${claimed.gateway.reference} paid (${claimed.purpose}, RWF ${claimed.amount}) via ${via}`);
    } catch (e) {
      console.error(`[payments] fulfilment of ${claimed.gateway.reference} failed:`, e);
      await onFulfilmentProblem(claimed, e.message || 'fulfilment error');
    }
    if (claimed.purpose === 'course' || !claimed.purpose) sendReceipt(claimed).catch(() => {});
    return Payment.findById(claimed._id);
  }

  const set = { ...base };
  if (result.state === 'failed' && payment.status === 'pending') {
    set.status = 'failed';
    set['gateway.failureReason'] = 'declined';
  } else if (payment.status === 'pending' && Date.now() - payment.createdAt > (TIMEOUT[payment.paymentMethod] || 10 * MIN)) {
    // Stop showing "waiting" forever (it invites paying twice). The sweeper
    // still re-checks it for SWEEP_WINDOW in case the money arrives late.
    set.status = 'failed';
    set['gateway.failureReason'] = 'timeout';
  }
  return Payment.findOneAndUpdate({ _id: payment._id, status: payment.status }, { $set: set, $inc: { 'gateway.checks': 1 } }, { new: true })
    .then((p) => p || Payment.findById(payment._id));
}

async function sendReceipt(payment) {
  const user = await User.findById(payment.userId).select('email fullName').lean();
  if (!user?.email) return;
  await require('../email.service').sendPaymentStatusEmail(user.email, { fullName: user.fullName }, payment, 'approved');
}

/** Finds a gateway payment from the many shapes an iTechPay callback can take. */
function referenceFrom(body = {}, query = {}) {
  const d = body.data || {};
  return body.req_ref || body.reference || body.reqRef || d.req_ref || d.reference || query.req_ref || query.reference || query.OrderMerchantReference || body.OrderMerchantReference || null;
}

// ── Sweeper ──────────────────────────────────────────────────────────────────

let sweeping = false;
async function sweep({ dryRun = false, log = () => {} } = {}) {
  if (sweeping) return { skipped: true };
  sweeping = true;
  const out = { checked: 0, completed: 0, failed: 0, pending: 0, errors: 0 };
  try {
    const now = Date.now();
    const candidates = await Payment.find({
      'gateway.provider': 'itecpay',
      createdAt: { $gte: new Date(now - SWEEP_WINDOW) },
      $or: [
        { status: 'pending' },
        // Gave up waiting (or the user cancelled) but iTechPay never said "declined":
        // the money may still have arrived.
        { status: { $in: ['failed', 'cancelled'] }, 'gateway.failureReason': { $ne: 'declined' } },
      ],
    }).sort({ createdAt: 1 }).limit(200);

    for (const p of candidates) {
      // Young payments every run; older ones every 30 minutes.
      const age = now - p.createdAt;
      const since = now - (p.gateway.lastCheckedAt?.getTime() || 0);
      if (age > 60 * MIN && since < 30 * MIN) continue;
      out.checked++;
      try {
        if (dryRun) {
          const r = await itecpay.verifyPayment(p.gateway.reference, p.paymentMethod);
          log(`${p.gateway.reference} ${p.purpose} RWF ${p.amount} [${p.status}] → iTechPay: ${r.status} (${r.state})`);
          out[r.state === 'paid' ? 'completed' : r.state === 'failed' ? 'failed' : 'pending']++;
          continue;
        }
        const after = await refresh(p, { via: 'sweeper', force: true });
        log(`${p.gateway.reference} ${p.purpose} RWF ${p.amount}: ${p.status} → ${after?.status} (${after?.gateway?.lastStatus})`);
        if (after?.status === 'completed' && p.status !== 'completed') out.completed++;
        else if (after?.status === 'failed') out.failed++;
        else out.pending++;
      } catch (e) {
        out.errors++;
        log(`${p.gateway.reference}: error ${e.message}`);
      }
    }
  } finally {
    sweeping = false;
  }
  return out;
}

function schedule(everyMinutes = 2) {
  if (!['mtn_momo', 'airtel_money', 'card'].some(itecpay.isConfigured)) {
    console.log('ℹ️  iTechPay keys not set: automatic payments disabled');
    return null;
  }
  const timer = setInterval(() => {
    sweep().then((r) => { if (r.completed) console.log(`[payments] sweeper activated ${r.completed} payment(s)`); })
      .catch((e) => console.error('[payments] sweeper error:', e.message));
  }, everyMinutes * MIN);
  timer.unref?.();
  console.log(`💳 iTechPay payment sweeper scheduled (every ${everyMinutes} min)`);
  return timer;
}

module.exports = { start, rememberPhone, refresh, sweep, schedule, referenceFrom, view, CheckoutError, TIMEOUT };
