/**
 * One-time backfill when per-course billing ships (safe to run on every start:
 * it only touches schools/terms that have no billing model yet).
 *
 *   A school that already bills per student (a per-student price, or a term
 *   with places/payment) keeps per_student, and so do its terms.
 *   Any other school becomes per_course, and its unpaid terms with no places
 *   become per_course terms. A term that was paid stays per_student.
 */
const School = require('../../models/School');
const SchoolTerm = require('../../models/SchoolTerm');

async function backfillBillingModels() {
  const schools = await School.find({ billingModel: { $in: [null] } }).select('_id pricePerStudentPerTerm').lean();
  let perStudent = 0;
  let perCourse = 0;
  for (const s of schools) {
    const usedSeats = await SchoolTerm.exists({
      schoolId: s._id,
      $or: [{ 'billing.studentsPaid': { $gt: 0 } }, { 'billing.status': { $in: ['paid', 'waived', 'pending'] } }],
    });
    const model = (s.pricePerStudentPerTerm > 0 || usedSeats) ? 'per_student' : 'per_course';
    await School.updateOne({ _id: s._id, billingModel: { $in: [null] } }, { $set: { billingModel: model } });
    if (model === 'per_student') {
      perStudent++;
      await SchoolTerm.updateMany({ schoolId: s._id, 'billing.model': { $in: [null] } }, { $set: { 'billing.model': 'per_student' } });
    } else {
      perCourse++;
      await SchoolTerm.updateMany(
        { schoolId: s._id, 'billing.model': { $in: [null] }, 'billing.status': 'unpaid', 'billing.studentsPaid': { $in: [0, null] } },
        { $set: { 'billing.model': 'per_course' } },
      );
      await SchoolTerm.updateMany({ schoolId: s._id, 'billing.model': { $in: [null] } }, { $set: { 'billing.model': 'per_student' } });
    }
  }
  if (schools.length) console.log(`[billing] billing model set: ${perStudent} per student, ${perCourse} per course`);
  return { perStudent, perCourse };
}

module.exports = { backfillBillingModels };
