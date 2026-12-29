/**
 * Payment options of a course for private learners (school students are not
 * concerned: their school pays per term, see services/school/*).
 *
 * Course.pricingPlans: [{ _id, label, durationValue, durationUnit, price, isActive }]
 *   e.g. Weekly 1 week RWF 2,000 · Monthly 1 month RWF 6,000 · Term 3 months RWF 15,000
 *   durationValue null = no end (lifetime).
 *
 * The learner chooses one when paying; access ends after that period. Paying
 * again before the end adds the period to the current end date (renewal).
 * A course without plans keeps the old rule: Course.price and
 * Course.accessDuration / accessDurationUnit (or accessDurationDays).
 */
const mongoose = require('mongoose');

const UNITS = ['days', 'weeks', 'months', 'years'];
const MAX_PLANS = 12;

class PlanError extends Error {
  constructor(message, status = 400) {
    super(message);
    this.status = status;
  }
}

/** Cleans what the admin sent. Throws PlanError with a readable message. */
function normalizePlans(input) {
  if (input == null) return [];
  if (!Array.isArray(input)) throw new PlanError('Payment options must be a list');
  if (input.length > MAX_PLANS) throw new PlanError(`At most ${MAX_PLANS} payment options per course`);
  const out = input.map((p, i) => {
    const label = String(p?.label || '').trim().slice(0, 40);
    if (!label) throw new PlanError(`Give payment option ${i + 1} a name (for example "Monthly")`);
    const price = Number(p.price);
    if (!(price > 0)) throw new PlanError(`"${label}": enter a price above 0`);
    const unlimited = p.durationValue === null || p.durationValue === '' || p.durationValue === undefined || p.unlimited === true;
    const durationValue = unlimited ? null : parseInt(p.durationValue, 10);
    if (!unlimited && !(durationValue >= 1 && durationValue <= 1000)) throw new PlanError(`"${label}": the access period must be at least 1`);
    const durationUnit = UNITS.includes(p.durationUnit) ? p.durationUnit : 'days';
    const plan = { label, price: Math.round(price), durationValue, durationUnit, isActive: p.isActive !== false };
    if (p._id && mongoose.isValidObjectId(p._id)) plan._id = p._id;
    else if (p.id && mongoose.isValidObjectId(p.id)) plan._id = p.id;
    return plan;
  });
  const names = out.map((p) => p.label.toLowerCase());
  if (new Set(names).size !== names.length) throw new PlanError('Two payment options have the same name');
  return out;
}

const activePlans = (course) => (course?.pricingPlans || []).filter((p) => p.isActive !== false && p.price > 0);

/** The lowest price, shown as "from RWF X" and kept in Course.price. */
function fromPrice(plans) {
  const prices = plans.filter((p) => p.isActive !== false).map((p) => p.price).filter((x) => x > 0);
  return prices.length ? Math.min(...prices) : null;
}

/** The course's old single rule as a plan (no plans set). */
function legacyPlan(course) {
  if (course.accessDuration) {
    return { planId: null, label: 'Standard', price: course.price || 0, durationValue: course.accessDuration, durationUnit: course.accessDurationUnit || 'days' };
  }
  if (course.accessDurationDays) {
    return { planId: null, label: 'Standard', price: course.price || 0, durationValue: course.accessDurationDays, durationUnit: 'days' };
  }
  return { planId: null, label: 'Standard', price: course.price || 0, durationValue: null, durationUnit: 'days' };
}

/**
 * The plan the learner pays for. No planId: the cheapest option (what older
 * apps showed as the course price). Unknown planId: PlanError.
 */
function pickPlan(course, planId) {
  const plans = activePlans(course);
  if (!plans.length) return legacyPlan(course);
  let p;
  if (planId) {
    p = plans.find((x) => String(x._id) === String(planId));
    if (!p) throw new PlanError('This payment option is no longer available. Please choose another one.', 404);
  } else {
    p = [...plans].sort((a, b) => a.price - b.price)[0];
  }
  return { planId: p._id, label: p.label, price: p.price, durationValue: p.durationValue ?? null, durationUnit: p.durationUnit || 'days' };
}

function addDuration(from, value, unit) {
  const d = new Date(from);
  switch (unit) {
    case 'weeks': d.setDate(d.getDate() + value * 7); break;
    case 'months': d.setMonth(d.getMonth() + value); break;
    case 'years': d.setFullYear(d.getFullYear() + value); break;
    default: d.setDate(d.getDate() + value);
  }
  return d;
}

/**
 * When access ends after paying for `plan`: null = no end. Time still left
 * (renewing before the end) is kept: the period starts at the current end.
 */
function planExpiry(plan, currentEnd = null, now = new Date()) {
  if (!plan || !plan.durationValue) return null;
  const from = currentEnd && new Date(currentEnd) > now ? new Date(currentEnd) : now;
  return addDuration(from, plan.durationValue, plan.durationUnit);
}

/**
 * Why `enrollment` may not be paid for now (a message), or null when it may:
 * new learners, admin trials, and access with an end date (renewal: the new
 * period is added to the end). Access without an end needs no payment.
 */
function payBlock(enrollment, { paidBefore = false, now = new Date() } = {}) {
  if (!enrollment) return null;
  if (enrollment.status === 'suspended') return { status: 403, message: 'Your access to this course has been suspended by an administrator. Please contact support.' };
  const end = enrollment.accessExpirationDate ? new Date(enrollment.accessExpirationDate) : null;
  if (enrollment.status === 'unenrolled') {
    const expired = end && now > end;
    return !expired && paidBefore ? { status: 400, message: 'You have already paid for this course. Re-enroll from the course page to continue where you left off.' } : null;
  }
  if (enrollment.accessGrant?.kind === 'trial') return null;
  if (end) return null; // renew or extend
  return { status: 400, message: 'You are already enrolled in this course' };
}

/** "1 month", "3 months", "Lifetime". */
function periodLabel(plan) {
  if (!plan?.durationValue) return 'Lifetime';
  const unit = plan.durationUnit || 'days';
  const one = unit.slice(0, -1);
  return `${plan.durationValue} ${plan.durationValue === 1 ? one : unit}`;
}

module.exports = { UNITS, PlanError, payBlock, normalizePlans, activePlans, fromPrice, pickPlan, planExpiry, addDuration, periodLabel, legacyPlan };
