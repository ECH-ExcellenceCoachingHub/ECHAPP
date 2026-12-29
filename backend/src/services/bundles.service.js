/**
 * Course packs (CourseBundle): which courses a pack holds, private passes
 * (BundlePass → one Enrollment per course), and keeping passes in step when a
 * course or a pack changes.
 */
const mongoose = require('mongoose');
const CourseBundle = require('../models/CourseBundle');
const BundlePass = require('../models/BundlePass');
const Enrollment = require('../models/Enrollment');
const Course = require('../models/Course');
const coursePlans = require('./payments/coursePlans.service');

const idStr = (v) => String(v?._id || v || '');
const LEVEL_RX = /^[A-Z][A-Z0-9]{0,4}$/; // P4, S1, N2, L5…
const MAX_COURSES = 300;

class BundleError extends Error {
  constructor(message, status = 400) {
    super(message);
    this.status = status;
    this.expose = true;
  }
}

/** Cleans what the admin sent; throws BundleError with a readable message. */
function normalize(body = {}, { partial = false } = {}) {
  const out = {};
  if (!partial || body.title !== undefined) {
    const title = String(body.title || '').trim();
    if (!title) throw new BundleError('Give the pack a name (for example "Upper primary P4–P6")');
    out.title = title.slice(0, 120);
  }
  if (body.description !== undefined) out.description = String(body.description || '').trim().slice(0, 2000);
  if (body.thumbnail !== undefined) out.thumbnail = body.thumbnail || null;
  if (!partial || body.levels !== undefined) {
    const levels = [...new Set((Array.isArray(body.levels) ? body.levels : []).map((l) => String(l).trim().toUpperCase()).filter(Boolean))];
    const bad = levels.filter((l) => !LEVEL_RX.test(l));
    if (bad.length) throw new BundleError(`Unknown class level: ${bad.join(', ')}`);
    out.levels = levels;
  }
  if (!partial || body.courseIds !== undefined) {
    const ids = [...new Set((Array.isArray(body.courseIds) ? body.courseIds : []).map(idStr).filter(Boolean))];
    if (ids.some((id) => !mongoose.isValidObjectId(id))) throw new BundleError('One of the chosen courses was not found', 404);
    if (ids.length > MAX_COURSES) throw new BundleError(`At most ${MAX_COURSES} hand-picked courses`);
    out.courseIds = ids;
  }
  for (const k of ['forPrivate', 'forSchools', 'isActive']) if (body[k] !== undefined) out[k] = body[k] === true || body[k] === 'true';
  if (!partial || body.pricingPlans !== undefined) {
    try {
      out.pricingPlans = coursePlans.normalizePlans(body.pricingPlans || []);
    } catch (e) {
      throw new BundleError(e.message);
    }
    out.price = coursePlans.fromPrice(out.pricingPlans) || 0;
  }
  if (!partial || body.schoolPricePerStudent !== undefined) {
    const p = Number(body.schoolPricePerStudent || 0);
    if (!(p >= 0)) throw new BundleError('The school price must be 0 or more');
    out.schoolPricePerStudent = Math.round(p);
  }
  return out;
}

/** Checks a whole pack (after merging an update). */
function validate(b) {
  if (!(b.levels || []).length && !(b.courseIds || []).length) throw new BundleError('Choose class levels or courses for the pack');
  if (!b.forPrivate && !b.forSchools) throw new BundleError('Sell the pack to private learners, to schools, or both');
  if (b.forPrivate && !coursePlans.activePlans(b).length) throw new BundleError('Add at least one payment option for private learners');
  if (b.forSchools && !(b.schoolPricePerStudent > 0)) throw new BundleError('Enter the price per student per term for schools');
}

/**
 * Mongo filter for the courses of a pack. Schools: only courses ECH offers to
 * schools (schoolAccess.enabled).
 */
function courseFilter(bundle, { schools = false } = {}) {
  const or = [];
  const levels = (bundle.levels || []).map((l) => String(l).toUpperCase());
  if (levels.length) or.push({ 'schoolAccess.levels': { $in: levels } });
  if ((bundle.courseIds || []).length) or.push({ _id: { $in: bundle.courseIds } });
  if (!or.length) return { _id: { $in: [] } };
  const f = { isPublished: true, $or: or };
  if (schools) f['schoolAccess.enabled'] = true;
  return f;
}

async function courseIdsOf(bundle, opts) {
  return (await Course.find(courseFilter(bundle, opts)).distinct('_id')).map(idStr);
}

/** Course ids of several packs (by id), as one Set. */
async function courseIdsOfBundles(bundleIds, opts) {
  if (!bundleIds?.length) return new Set();
  const bundles = await CourseBundle.find({ _id: { $in: bundleIds } }).select('levels courseIds').lean();
  const ids = new Set();
  for (const b of bundles) for (const id of await courseIdsOf(b, opts)) ids.add(id);
  return ids;
}

/** Active packs that hold `course` (for "save with a pack" on the course page). */
async function bundlesForCourse(course, { schools = false } = {}) {
  const levels = (course.schoolAccess?.levels || []).map((l) => String(l).toUpperCase());
  const or = [{ courseIds: course._id }];
  if (levels.length && course.isPublished !== false && (!schools || course.schoolAccess?.enabled)) or.push({ levels: { $in: levels } });
  return CourseBundle.find({ isActive: true, ...(schools ? { forSchools: true } : { forPrivate: true }), $or: or }).lean();
}

/**
 * Gives the pass holder one course: a new enrollment ending with the pass, or
 * the existing one extended. Never shortens access the learner already has and
 * never touches an enrollment an admin suspended.
 */
async function grantCourse(pass, courseId, { actorId = null } = {}) {
  const userId = pass.userId;
  const end = pass.endsAt || null;
  const paymentId = pass.payments?.[pass.payments.length - 1] || null;
  const e = await Enrollment.findOne({ userId, courseId, status: Enrollment.ANY_STATUS });
  if (!e) {
    await Enrollment.create({ userId, courseId, completionStatus: 'in-progress', paymentId, accessExpirationDate: end, viaBundle: pass.bundleId });
    return 'added';
  }
  if (e.status === 'suspended') return 'skipped';
  const trial = e.accessGrant?.kind === 'trial';
  const ownForever = !e.viaBundle && !trial && e.status === 'active' && !e.accessExpirationDate;
  if (ownForever) return 'skipped';
  const current = !trial && e.accessExpirationDate ? new Date(e.accessExpirationDate) : null;
  const next = end === null ? null : (current && current > end ? current : end);
  if (next === null || !current || next.getTime() !== current.getTime() || trial) {
    e.accessExpirationDate = next;
    if (next === end) e.viaBundle = pass.bundleId;
  }
  if (trial) e.accessGrant = { ...e.accessGrant, kind: 'paid' };
  if (!e.paymentId && paymentId) e.paymentId = paymentId;
  if (e.status === 'unenrolled') {
    e.setStatus('active', { changedBy: actorId, reason: 'Course pack' });
    e.unenrolledAt = null;
    await Course.findByIdAndUpdate(courseId, { $inc: { enrollmentCount: 1 } });
  }
  await e.save();
  return 'extended';
}

/** Every course of the pack for one pass. Returns how many courses were given. */
async function grantPass(pass, bundle = null, opts = {}) {
  bundle = bundle || await CourseBundle.findById(pass.bundleId).lean();
  if (!bundle) return 0;
  const ids = await courseIdsOf(bundle);
  let n = 0;
  for (const id of ids) {
    try {
      if ((await grantCourse(pass, id, opts)) !== 'skipped') n++;
    } catch (err) {
      console.error('[bundles] grant failed:', err.message);
    }
  }
  return n;
}

const running = (now = new Date()) => ({ $or: [{ endsAt: null }, { endsAt: { $gt: now } }] });

/** A pack changed: running passes get its (new) courses. */
async function syncBundle(bundle) {
  const passes = await BundlePass.find({ bundleId: bundle._id, ...running() });
  for (const p of passes) await grantPass(p, bundle);
  return passes.length;
}

/** A course was created/changed: running passes of the packs holding it get it. */
async function syncCourse(courseOrId) {
  // An ObjectId also has `_id` (itself): only a loaded course has schoolAccess/isPublished.
  const loaded = courseOrId && typeof courseOrId === 'object' && !(courseOrId instanceof mongoose.Types.ObjectId);
  const course = loaded ? courseOrId : await Course.findById(courseOrId).select('isPublished schoolAccess').lean();
  if (!course || course.isPublished === false) return 0;
  const bundles = await bundlesForCourse(course);
  let n = 0;
  for (const b of bundles) {
    const passes = await BundlePass.find({ bundleId: b._id, ...running() });
    for (const p of passes) {
      try {
        if ((await grantCourse(p, course._id)) !== 'skipped') n++;
      } catch (err) {
        console.error('[bundles] course sync failed:', err.message);
      }
    }
  }
  return n;
}

/** Pays a pack for a learner (from fulfilment). Each payment counts once. */
async function fulfilPass(payment, { actorId = null } = {}) {
  const userId = payment.userId?._id || payment.userId;
  const bundle = await CourseBundle.findById(payment.bundleId).lean();
  if (!bundle) throw new Error('The course pack of this payment no longer exists');
  let pass = await BundlePass.findOne({ userId, bundleId: bundle._id });
  if (pass && pass.payments.some((p) => idStr(p) === idStr(payment._id))) return pass;
  if (!pass) {
    pass = new BundlePass({ userId, bundleId: bundle._id, endsAt: coursePlans.planExpiry(payment.plan) });
  } else if (pass.endsAt !== null) {
    pass.endsAt = coursePlans.planExpiry(payment.plan, pass.endsAt);
  }
  pass.payments.push(payment._id);
  pass.plan = payment.plan;
  await pass.save();
  const n = await grantPass(pass, bundle, { actorId });
  try {
    const Notification = require('../models/Notification');
    await Notification.createNotification({
      userId,
      title: 'Course pack unlocked 🎉',
      message: `Your payment for "${bundle.title}" went through: ${n} course${n === 1 ? ' is' : 's are'} open in My Courses.`,
      type: 'payment',
      data: { bundleId: idStr(bundle._id), type: 'bundle_paid' },
    });
  } catch (e) {
    console.error('[bundles] notification failed:', e.message);
  }
  return pass;
}

/** Public view of a pack. */
function view(b, { courseCount = null, pass = null } = {}) {
  const plans = coursePlans.activePlans(b);
  return {
    id: idStr(b._id),
    title: b.title,
    description: b.description || '',
    thumbnail: b.thumbnail || null,
    levels: b.levels || [],
    courseIds: (b.courseIds || []).map(idStr),
    forPrivate: !!b.forPrivate,
    forSchools: !!b.forSchools,
    isActive: b.isActive !== false,
    price: coursePlans.fromPrice(plans) || 0,
    pricingPlans: (b.pricingPlans || []).map((p) => ({ id: idStr(p._id), label: p.label, price: p.price, durationValue: p.durationValue ?? null, durationUnit: p.durationUnit, isActive: p.isActive !== false })),
    schoolPricePerStudent: b.schoolPricePerStudent || 0,
    courseCount,
    myPass: pass ? { endsAt: pass.endsAt || null, active: !pass.endsAt || pass.endsAt > new Date(), plan: pass.plan?.label || null } : null,
  };
}

module.exports = {
  BundleError, normalize, validate, courseFilter, courseIdsOf, courseIdsOfBundles, bundlesForCourse,
  grantCourse, grantPass, syncBundle, syncCourse, fulfilPass, view, running,
};
