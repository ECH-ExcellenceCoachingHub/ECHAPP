/**
 * ECH's advertised prices for private learners (set 2026-12-30, from the
 * "Online Coaching Subscription" ad). School prices are not touched.
 *
 *   Pack P4–P6, S1–S3, S4–S6   RWF 5,000 per term (3 months) or RWF 2,500 per month — every published course of those levels
 *   One course (P4–S6)          RWF 1,050 per month — its only payment option; other courses keep their price
 *
 * applyPrices() makes the database match. Run it with scripts/setOfficialPrices.js.
 * Safe to run again: it only changes what differs. Payment option ids are kept
 * where the option already existed (Monthly on a course, Term on a pack), so
 * payments in progress still match. Free courses stay free.
 */
const CourseBundle = require('../models/CourseBundle');
const Course = require('../models/Course');
const bundles = require('./bundles.service');

const FEATURES = 'Video lessons for all subjects, learning notes and summary notes, past examination papers, virtual labs. Learn at your own pace.';

const PACKS = [
  { title: 'Upper primary (P4–P6)', levels: ['P4', 'P5', 'P6'] },
  { title: 'O level (S1–S3)', levels: ['S1', 'S2', 'S3'] },
  { title: 'A level (S4–S6)', levels: ['S4', 'S5', 'S6'] },
].map((p) => ({ ...p, description: `All ${p.title} courses. ${FEATURES}` }));

const PACK_PLANS = [
  { label: 'Term', price: 5000, durationValue: 3, durationUnit: 'months', isActive: true },
  { label: 'Monthly', price: 2500, durationValue: 1, durationUnit: 'months', isActive: true },
];
const COURSE_PLAN = { label: 'Monthly', price: 1050, durationValue: 1, durationUnit: 'months', isActive: true };

const sameLevels = (a, b) => [...a].sort().join(',') === [...b].map((l) => String(l).toUpperCase()).sort().join(',');
const rwf = (n) => `RWF ${Number(n || 0).toLocaleString('en-US')}`;

/** Exactly the options `plans`, keeping the ids of existing options with the same names. */
function onlyPlans(existing, plans) {
  return plans.map((plan) => {
    const keep = (existing || []).find((p) => String(p.label || '').trim().toLowerCase() === plan.label.toLowerCase());
    return { ...(keep?._id ? { _id: keep._id } : {}), ...plan };
  });
}

/** Already exactly these options, with `price` the lowest? */
function hasOnly(existing, plans, price) {
  const list = existing || [];
  return price === Math.min(...plans.map((p) => p.price)) && list.length === plans.length
    && plans.every((plan, i) => list[i].label === plan.label && list[i].price === plan.price
      && list[i].durationValue === plan.durationValue && list[i].durationUnit === plan.durationUnit
      && list[i].isActive !== false);
}

const planText = (plans) => plans.map((p) => `${p.label} ${rwf(p.price)}`).join(' + ');

const isPaid = (c) => (c.price || 0) > 0 || (c.pricingPlans || []).some((p) => p.isActive !== false && p.price > 0);
const AD_LEVELS = new Set(PACKS.flatMap((p) => p.levels));

/**
 * The one class level a title names ("Mathematics s4", "Chemistry Senior 5(S5)",
 * "Senior 6 Economics", "English P5"), or null when it names none or several.
 */
function titleLevel(title) {
  const t = String(title || '');
  const found = new Set();
  for (const m of t.matchAll(/\b([PS])\s*([1-6])\b/gi)) found.add(m[1].toUpperCase() + m[2]);
  for (const m of t.matchAll(/\b(senior|primary)\s*([1-6])\b/gi)) found.add((m[1].toLowerCase() === 'senior' ? 'S' : 'P') + m[2]);
  return found.size === 1 ? [...found][0] : null;
}

/**
 * Makes the database match the advertised prices. Only courses for P4–S6
 * (by class level, or by title when no level is set) get the 1,050 price;
 * other courses (CPA, job seekers…) keep theirs. A course with no class level
 * gets the one its title names, so the packs include it.
 */
async function applyPrices({ dryRun = true, actorId = null, log = console.log } = {}) {
  const out = {
    packsCreated: 0, packsUpdated: 0, packsUnchanged: 0,
    coursesUpdated: 0, coursesUnchanged: 0, freeCourses: 0, levelsSet: 0,
    otherCourses: [], // paid courses outside P4–S6: price kept
  };

  // ── Courses first, so the packs see the levels set from titles ──
  const courses = await Course.find({}).select('title price pricingPlans isPublished schoolAccess').lean();
  const effective = []; // { isPublished, levels } after this run
  for (const c of courses) {
    let levels = (c.schoolAccess?.levels || []).map((l) => String(l).toUpperCase());
    if (!levels.length) {
      const lv = titleLevel(c.title);
      if (lv && AD_LEVELS.has(lv)) {
        log(`+ level ${lv} from the title of "${c.title}"`);
        if (!dryRun) await Course.updateOne({ _id: c._id }, { $set: { 'schoolAccess.levels': [lv] } });
        levels = [lv];
        out.levelsSet++;
      }
    }
    effective.push({ isPublished: c.isPublished, levels });
    if (!isPaid(c)) { out.freeCourses++; continue; }
    if (!levels.some((l) => AD_LEVELS.has(l))) { out.otherCourses.push(`${c.title} (${rwf(c.price)})`); continue; }
    if (hasOnly(c.pricingPlans, [COURSE_PLAN], c.price)) { out.coursesUnchanged++; continue; }
    const was = (c.pricingPlans || []).length
      ? c.pricingPlans.map((p) => `${p.label} ${rwf(p.price)}`).join(', ')
      : rwf(c.price);
    log(`~ course "${c.title}": ${was} → Monthly ${rwf(COURSE_PLAN.price)}`);
    if (!dryRun) {
      // updateOne: older course documents may miss fields today's schema requires.
      await Course.updateOne({ _id: c._id }, { $set: { pricingPlans: onlyPlans(c.pricingPlans, [COURSE_PLAN]), price: COURSE_PLAN.price } });
    }
    out.coursesUpdated++;
  }

  // ── Packs ──
  const all = await CourseBundle.find({}).lean();
  for (const spec of PACKS) {
    const found = all.find((b) => sameLevels(spec.levels, b.levels || []) && !(b.courseIds || []).length)
      || all.find((b) => b.title === spec.title);
    const courseCount = effective.filter((c) => c.isPublished && c.levels.some((l) => spec.levels.includes(l))).length;
    if (!found) {
      log(`+ pack "${spec.title}" ${planText(PACK_PLANS)} — ${courseCount} course(s)`);
      if (!dryRun) {
        const data = bundles.normalize({ ...spec, forPrivate: true, forSchools: false, isActive: true, pricingPlans: PACK_PLANS, schoolPricePerStudent: 0 });
        bundles.validate(data);
        await CourseBundle.create({ ...data, createdBy: actorId });
      }
      out.packsCreated++;
      continue;
    }
    const same = hasOnly(found.pricingPlans, PACK_PLANS, found.price) && found.isActive && found.forPrivate
      && sameLevels(spec.levels, found.levels || []);
    if (same) {
      log(`= pack "${found.title}" already ${planText(PACK_PLANS)} — ${courseCount} course(s)`);
      out.packsUnchanged++;
      if (!dryRun && out.levelsSet) await bundles.syncBundle(found); // running passes get the newly levelled courses
      continue;
    }
    const was = (found.pricingPlans || []).map((p) => `${p.label} ${rwf(p.price)}`).join(', ') || 'no options';
    log(`~ pack "${found.title}": ${was}${found.isActive ? '' : ' (off)'} → ${planText(PACK_PLANS)} — ${courseCount} course(s)`);
    if (!dryRun) {
      const doc = await CourseBundle.findById(found._id);
      // forSchools and the school price stay as they were: schools keep their own prices.
      doc.set(bundles.normalize({ levels: spec.levels, forPrivate: true, isActive: true, pricingPlans: onlyPlans(found.pricingPlans, PACK_PLANS) }, { partial: true }));
      bundles.validate(doc);
      await doc.save();
      await bundles.syncBundle(doc);
    }
    out.packsUpdated++;
  }
  return out;
}

module.exports = { PACKS, PACK_PLANS, COURSE_PLAN, applyPrices, titleLevel };
