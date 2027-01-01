/**
 * Course packs.
 *   GET    /api/bundles               active packs for private learners (?courseId= packs holding a course)
 *   GET    /api/bundles/:id           one pack with its courses (and my pass)
 *   GET    /api/bundles/admin/list    every pack (admin)
 *   POST   /api/bundles/admin/preview courses a pack would hold (admin editor)
 *   POST   /api/bundles               create (admin)
 *   PUT    /api/bundles/:id           update (admin)
 *   DELETE /api/bundles/:id           remove, or switch off when it was sold (admin)
 */
const mongoose = require('mongoose');
const CourseBundle = require('../models/CourseBundle');
const BundlePass = require('../models/BundlePass');
const Payment = require('../models/Payment');
const Course = require('../models/Course');
const bundles = require('../services/bundles.service');

const idStr = (v) => String(v?._id || v || '');
const wrap = (fn) => async (req, res) => {
  try {
    await fn(req, res);
  } catch (e) {
    const status = e.status || (e.name === 'ValidationError' ? 400 : 500);
    if (status >= 500) console.error('[bundles]', e);
    res.status(status).json({ success: false, message: status >= 500 ? 'Something went wrong with course packs' : e.message });
  }
};
const ok = (res, data, message) => res.json({ success: true, data, ...(message ? { message } : {}) });
const COURSE_FIELDS = 'title thumbnail price schoolAccess level';

/** How many of [courses] each of the pack's class levels holds: { P4: 4, P5: 4, P6: 4 }. */
function levelCounts(b, courses) {
  const out = {};
  for (const l of (b.levels || []).map((x) => String(x).toUpperCase())) {
    out[l] = courses.filter((c) => (c.schoolAccess?.levels || []).some((x) => String(x).toUpperCase() === l)).length;
  }
  return out;
}

async function counted(list, user) {
  const passes = user ? await BundlePass.find({ userId: user._id, bundleId: { $in: list.map((b) => b._id) } }).lean() : [];
  const passBy = new Map(passes.map((p) => [idStr(p.bundleId), p]));
  return Promise.all(list.map(async (b) => {
    const courses = await Course.find(bundles.courseFilter(b)).select('schoolAccess.levels').lean();
    return {
      ...bundles.view(b, { courseCount: courses.length, pass: passBy.get(idStr(b._id)) || null }),
      levelCounts: levelCounts(b, courses),
    };
  }));
}

const list = wrap(async (req, res) => {
  let found;
  if (req.query.courseId) {
    if (!mongoose.isValidObjectId(req.query.courseId)) return ok(res, { bundles: [] });
    const course = await Course.findById(req.query.courseId).select('isPublished schoolAccess').lean();
    found = course ? await bundles.bundlesForCourse(course) : [];
  } else {
    found = await CourseBundle.find({ isActive: true, forPrivate: true }).sort({ title: 1 }).lean();
  }
  ok(res, { bundles: await counted(found, req.user) });
});

const getOne = wrap(async (req, res) => {
  if (!mongoose.isValidObjectId(req.params.id)) return res.status(404).json({ success: false, message: 'Course pack not found' });
  const b = await CourseBundle.findById(req.params.id).lean();
  const admin = req.user?.role === 'admin';
  if (!b || (!admin && (!b.isActive || !b.forPrivate))) return res.status(404).json({ success: false, message: 'Course pack not found' });
  const courses = await Course.find(bundles.courseFilter(b)).select(COURSE_FIELDS).sort({ title: 1 }).limit(300).lean();
  const pass = req.user ? await BundlePass.findOne({ userId: req.user._id, bundleId: b._id }).lean() : null;
  ok(res, {
    ...bundles.view(b, { courseCount: courses.length, pass }),
    levelCounts: levelCounts(b, courses),
    courses: courses.map((c) => ({ id: idStr(c._id), title: c.title, thumbnail: c.thumbnail || null, price: c.price || 0, levels: c.schoolAccess?.levels || [] })),
    // What the courses cost one by one (cheapest option of each), to show the saving.
    separatePrice: courses.reduce((n, c) => n + (c.price || 0), 0),
  });
});

const adminList = wrap(async (req, res) => {
  const all = await CourseBundle.find({}).sort({ isActive: -1, title: 1 }).lean();
  const out = await Promise.all(all.map(async (b) => {
    const courses = await Course.find(bundles.courseFilter(b)).select('schoolAccess.levels').lean();
    return {
      ...bundles.view(b, { courseCount: courses.length }),
      levelCounts: levelCounts(b, courses),
      schoolCourseCount: await Course.countDocuments(bundles.courseFilter(b, { schools: true })),
      passes: await BundlePass.countDocuments({ bundleId: b._id, ...bundles.running() }),
    };
  }));
  ok(res, { bundles: out });
});

const preview = wrap(async (req, res) => {
  const draft = bundles.normalize({ title: 'preview', levels: req.body.levels, courseIds: req.body.courseIds }, { partial: true });
  const forPrivate = await Course.find(bundles.courseFilter(draft)).select('title schoolAccess').sort({ title: 1 }).limit(300).lean();
  const forSchools = await Course.countDocuments(bundles.courseFilter(draft, { schools: true }));
  ok(res, {
    courseCount: forPrivate.length,
    schoolCourseCount: forSchools,
    courses: forPrivate.map((c) => ({ id: idStr(c._id), title: c.title, levels: c.schoolAccess?.levels || [] })),
  });
});

const create = wrap(async (req, res) => {
  const data = bundles.normalize(req.body);
  const merged = { forPrivate: true, forSchools: false, ...data };
  bundles.validate(merged);
  const b = await CourseBundle.create({ ...merged, createdBy: req.user._id });
  ok(res.status(201), bundles.view(b.toObject(), { courseCount: await Course.countDocuments(bundles.courseFilter(b)) }), 'Course pack created');
});

const update = wrap(async (req, res) => {
  if (!mongoose.isValidObjectId(req.params.id)) return res.status(404).json({ success: false, message: 'Course pack not found' });
  const b = await CourseBundle.findById(req.params.id);
  if (!b) return res.status(404).json({ success: false, message: 'Course pack not found' });
  const data = bundles.normalize(req.body, { partial: true });
  // Keep the ids of options that stay, so passes and pending payments still match them.
  b.set(data);
  bundles.validate(b);
  await b.save();
  // Learners with a running pass get courses the pack now holds.
  bundles.syncBundle(b).catch((e) => console.error('[bundles] sync failed:', e.message));
  ok(res, bundles.view(b.toObject(), { courseCount: await Course.countDocuments(bundles.courseFilter(b)) }), 'Course pack saved');
});

const remove = wrap(async (req, res) => {
  if (!mongoose.isValidObjectId(req.params.id)) return res.status(404).json({ success: false, message: 'Course pack not found' });
  const b = await CourseBundle.findById(req.params.id);
  if (!b) return res.status(404).json({ success: false, message: 'Course pack not found' });
  const sold = await BundlePass.exists({ bundleId: b._id })
    || await Payment.exists({ $or: [{ bundleId: b._id }, { 'schoolCourses.bundleId': b._id }] });
  if (sold) {
    // Bought before: keep it for receipts and running passes, just stop selling it.
    b.isActive = false;
    await b.save();
    return ok(res, { id: idStr(b._id), removed: false, isActive: false }, 'This pack was already bought, so it was switched off instead of deleted. Learners keep the access they paid for.');
  }
  await b.deleteOne();
  ok(res, { id: idStr(b._id), removed: true }, 'Course pack removed');
});

module.exports = { list, getOne, adminList, preview, create, update, remove };
