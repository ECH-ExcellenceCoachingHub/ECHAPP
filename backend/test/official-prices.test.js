/**
 * Advertised prices (2026-12-30): packs P4–P6 / S1–S3 / S4–S6 at RWF 5,000 a
 * term, every paid course one Monthly option at RWF 1,050; schools untouched.
 */
const { startDb, stopDb, clearDb, oid, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');

const Course = require('../src/models/Course');
const CourseBundle = require('../src/models/CourseBundle');
const { applyPrices, titleLevel } = require('../src/services/officialPrices.service');
const bundles = require('../src/services/bundles.service');

let restoreLogs;
test.before(async () => { restoreLogs = process.env.DEBUG_LOGS ? () => {} : silenceLogs(); await startDb(); });
test.after(async () => { await stopDb(); restoreLogs(); });
test.beforeEach(clearDb);

const course = (title, extra = {}) => Course.create({
  title, description: 'd', price: 3000, duration: 10, level: 'beginner', isPublished: true, createdBy: oid(), ...extra,
});
const quiet = () => {};

test('dry run writes nothing', async () => {
  await course('Maths P5', { schoolAccess: { enabled: true, levels: ['P5'] } });
  const r = await applyPrices({ dryRun: true, log: quiet });
  assert.equal(r.packsCreated, 3);
  assert.equal(r.coursesUpdated, 1);
  assert.equal(await CourseBundle.countDocuments(), 0);
  assert.equal((await Course.findOne().lean()).price, 3000);
});

test('creates the three packs and sets every paid course to Monthly 1,050', async () => {
  const keepId = oid();
  await course('Maths P5', { schoolAccess: { enabled: true, levels: ['P5'] } });
  await course('Physics S2', {
    schoolAccess: { levels: ['S2'] },
    pricingPlans: [
      { label: 'Weekly', price: 500, durationValue: 1, durationUnit: 'weeks' },
      { _id: keepId, label: 'monthly', price: 2000, durationValue: 1, durationUnit: 'months' },
    ],
  });
  await course('Chemistry S5', { isPublished: false, schoolAccess: { levels: ['S5'] } });
  await course('Mathematics s4'); // level from the title
  await course('Chemistry Senior 5(S5)');
  await course('CPA Technical Level FA1.1', { price: 300000 }); // not P4–S6: keeps its price
  await course('Maths S1 and S2'); // two levels: unclear, left alone
  await course('Free intro', { price: 0 });

  const r = await applyPrices({ dryRun: false, log: quiet });
  assert.deepEqual([r.packsCreated, r.coursesUpdated, r.levelsSet, r.freeCourses], [3, 5, 2, 1]);
  assert.deepEqual(r.otherCourses, ['CPA Technical Level FA1.1 (RWF 300,000)', 'Maths S1 and S2 (RWF 3,000)']);
  assert.deepEqual((await Course.findOne({ title: 'Mathematics s4' }).lean()).schoolAccess.levels, ['S4']);
  assert.deepEqual((await Course.findOne({ title: 'Chemistry Senior 5(S5)' }).lean()).schoolAccess.levels, ['S5']);
  assert.equal((await Course.findOne({ title: 'CPA Technical Level FA1.1' }).lean()).price, 300000);
  assert.equal(await Course.countDocuments(bundles.courseFilter({ levels: ['S4', 'S5', 'S6'] })), 2);

  const packs = await CourseBundle.find().sort({ title: 1 }).lean();
  assert.deepEqual(packs.map((p) => p.title), ['A level (S4–S6)', 'O level (S1–S3)', 'Upper primary (P4–P6)']);
  for (const p of packs) {
    assert.equal(p.price, 2500);
    assert.equal(p.forPrivate, true);
    assert.equal(p.forSchools, false);
    assert.deepEqual(p.pricingPlans.map((x) => [x.label, x.price, x.durationValue, x.durationUnit]), [['Term', 5000, 3, 'months'], ['Monthly', 2500, 1, 'months']]);
  }

  for (const c of await Course.find({ price: { $gt: 0 }, 'schoolAccess.levels.0': { $exists: true } }).lean()) {
    assert.equal(c.price, 1050, c.title);
    assert.deepEqual(c.pricingPlans.map((x) => [x.label, x.price, x.durationValue, x.durationUnit]), [['Monthly', 1050, 1, 'months']]);
  }
  const physics = await Course.findOne({ title: 'Physics S2' }).lean();
  assert.equal(String(physics.pricingPlans[0]._id), String(keepId), 'the existing Monthly option keeps its id');
  assert.equal((await Course.findOne({ title: 'Free intro' }).lean()).price, 0);

  const again = await applyPrices({ dryRun: false, log: quiet });
  assert.deepEqual([again.packsCreated, again.packsUpdated, again.packsUnchanged, again.coursesUpdated], [0, 0, 3, 0]);
});

test('an existing pack for the same levels is updated, its school price kept', async () => {
  const termId = oid();
  const existing = await CourseBundle.create({
    title: 'Lower secondary', levels: ['S3', 'S1', 'S2'], forPrivate: true, forSchools: true, schoolPricePerStudent: 4000, isActive: false,
    pricingPlans: [
      { _id: termId, label: 'Term', price: 9000, durationValue: 3, durationUnit: 'months' },
      { label: 'Lifetime', price: 30000, durationValue: null },
    ],
    price: 9000,
  });
  const r = await applyPrices({ dryRun: false, log: quiet });
  assert.deepEqual([r.packsCreated, r.packsUpdated], [2, 1]);
  const b = await CourseBundle.findById(existing._id).lean();
  assert.equal(b.title, 'Lower secondary');
  assert.equal(b.isActive, true);
  assert.equal(b.price, 2500);
  assert.equal(b.forSchools, true);
  assert.equal(b.schoolPricePerStudent, 4000);
  assert.equal(b.pricingPlans.length, 2);
  assert.equal(String(b.pricingPlans[0]._id), String(termId));
});

test('class level from a title', () => {
  assert.equal(titleLevel('Physics-Senior 3(S3)'), 'S3');
  assert.equal(titleLevel('Senior 6 Economics – Rwanda REB Curriculum'), 'S6');
  assert.equal(titleLevel('English P5'), 'P5');
  assert.equal(titleLevel('Ennglish S4'), 'S4');
  assert.equal(titleLevel('Bursar pastpapers for job seekers'), null);
  assert.equal(titleLevel('Maths S1 and S2'), null);
});
