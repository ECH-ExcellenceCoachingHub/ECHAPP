const mongoose = require('mongoose');

/**
 * One school term (e.g. 2026 Term 2) and what the school paid for it.
 *
 * billing.model:
 *   'per_course'  — billing.courses lists the courses paid for this term
 *                   (each with the price it was paid at). Courses with
 *                   perStudent are priced per student: billing.studentsPaid
 *                   is then the number of students (places) paid for, the
 *                   same for every course of the term. 0 = no limit (older
 *                   terms paid one flat price per course).
 *   'per_student' — legacy (also when unset): billing.studentsPaid is the seat
 *                   limit while the term is current.
 */
const paidCourseSchema = new mongoose.Schema({
  courseId: { type: mongoose.Schema.Types.ObjectId, ref: 'Course', required: true },
  title: { type: String, trim: true, maxlength: 300 }, // kept for receipts if the course is renamed or removed
  price: { type: Number, min: 0, default: 0 },
  perStudent: { type: Boolean, default: false }, // price is per student (× billing.studentsPaid)
  addedAt: { type: Date, default: Date.now },
  source: { type: String, enum: ['online', 'manual', 'waived'], default: 'online' },
  paymentId: { type: mongoose.Schema.Types.ObjectId, ref: 'Payment', default: null },
}, { _id: false });

// A course pack paid on the term: every course of the pack is covered (worked
// out when needed, so courses added to the pack later are covered too).
const paidBundleSchema = new mongoose.Schema({
  bundleId: { type: mongoose.Schema.Types.ObjectId, ref: 'CourseBundle', required: true },
  title: { type: String, trim: true, maxlength: 300 },
  price: { type: Number, min: 0, default: 0 }, // per student (× billing.studentsPaid)
  addedAt: { type: Date, default: Date.now },
  source: { type: String, enum: ['online', 'manual', 'waived'], default: 'online' },
  paymentId: { type: mongoose.Schema.Types.ObjectId, ref: 'Payment', default: null },
}, { _id: false });

// Every payment applied to the term, once (also makes fulfilment idempotent).
const termPaymentSchema = new mongoose.Schema({
  paymentId: { type: mongoose.Schema.Types.ObjectId, ref: 'Payment' },
  reference: { type: String, trim: true, maxlength: 120 },
  amount: { type: Number, min: 0, default: 0 },
  courseIds: [{ type: mongoose.Schema.Types.ObjectId, ref: 'Course' }],
  bundleIds: [{ type: mongoose.Schema.Types.ObjectId, ref: 'CourseBundle' }],
  at: { type: Date, default: Date.now },
}, { _id: false });

const schoolTermSchema = new mongoose.Schema({
  schoolId: { type: mongoose.Schema.Types.ObjectId, ref: 'School', required: true, index: true },
  academicYear: { type: String, required: true, trim: true, maxlength: 20 }, // "2026" or "2025-2026"
  term: { type: Number, required: true, min: 1, max: 4 },
  startDate: { type: Date, required: true },
  endDate: { type: Date, required: true },
  billing: {
    model: { type: String, enum: ['per_student', 'per_course'] },
    courses: { type: [paidCourseSchema], default: [] },
    bundles: { type: [paidBundleSchema], default: [] },
    payments: { type: [termPaymentSchema], default: [] },
    studentsPaid: { type: Number, min: 0, default: 0 },
    pricePerStudent: { type: Number, min: 0, default: 0 },
    amount: { type: Number, min: 0, default: 0 },
    status: { type: String, enum: ['unpaid', 'pending', 'paid', 'waived'], default: 'unpaid' },
    method: { type: String, trim: true, maxlength: 40 },
    reference: { type: String, trim: true, maxlength: 120 },
    paidAt: Date,
    recordedBy: { type: mongoose.Schema.Types.ObjectId, ref: 'User' },
    notes: { type: String, trim: true, maxlength: 500 },
  },
}, { timestamps: true });

schoolTermSchema.index({ schoolId: 1, academicYear: 1, term: 1 }, { unique: true });
schoolTermSchema.index({ schoolId: 1, startDate: 1 });

schoolTermSchema.virtual('label').get(function () {
  return `${this.academicYear} Term ${this.term}`;
});

module.exports = mongoose.model('SchoolTerm', schoolTermSchema);
