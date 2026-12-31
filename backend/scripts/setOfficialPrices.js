/**
 * Sets ECH's advertised prices for private learners (school prices are not touched):
 *   packs Upper primary (P4–P6), O level (S1–S3), A level (S4–S6): RWF 5,000 per term (3 months) or RWF 2,500 per month
 *   every paid P4–S6 course: one option, Monthly RWF 1,050 (free and other courses keep their price);
 *   a course with no class level gets the one its title names ("Mathematics s4" → S4)
 *
 *   node scripts/setOfficialPrices.js           # dry run: only shows what would change
 *   node scripts/setOfficialPrices.js --apply   # writes the changes
 *
 * Uses MONGODB_URI from .env. Safe to re-run. Learners keep the access they
 * already paid for; the new prices apply to their next payment.
 */
require('dotenv').config();
const mongoose = require('mongoose');

(async () => {
  const apply = process.argv.includes('--apply');
  if (!process.env.MONGODB_URI) throw new Error('MONGODB_URI is not set');
  await mongoose.connect(process.env.MONGODB_URI);
  console.log(`Database: ${mongoose.connection.host}/${mongoose.connection.name}${apply ? '' : '  (dry run)'}\n`);
  for (const m of ['User', 'Course', 'Enrollment', 'CourseBundle', 'BundlePass', 'Notification']) require(`../src/models/${m}`);
  const { applyPrices } = require('../src/services/officialPrices.service');
  const r = await applyPrices({ dryRun: !apply, log: (l) => console.log(' ', l) });

  console.log(`\nPacks: ${r.packsCreated} new, ${r.packsUpdated} changed, ${r.packsUnchanged} already right`);
  console.log(`Courses P4–S6: ${r.coursesUpdated} changed, ${r.coursesUnchanged} already right; ${r.levelsSet} got their class level from the title; ${r.freeCourses} free (left free)`);
  if (r.otherCourses.length) {
    console.log(`\n${r.otherCourses.length} paid course(s) are not for P4–S6, so they keep their price:`);
    for (const t of r.otherCourses) console.log('   -', t);
  }
  console.log(apply ? '\nDone.' : '\nDry run — nothing was written. Run again with --apply to save.');
  await mongoose.disconnect();
})().catch(async (e) => {
  console.error('Setting prices failed:', e.message);
  await mongoose.disconnect().catch(() => {});
  process.exit(1);
});
