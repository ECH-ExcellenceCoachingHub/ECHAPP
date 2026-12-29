/**
 * A course pack: a group of courses sold at one price, e.g. "Upper primary
 * (P4–P6)" or "O level (S1–S3)".
 *
 * The courses are every published course marked for one of `levels`
 * (Course.schoolAccess.levels) plus the hand-picked `courseIds`, worked out
 * when needed: a course added later for those levels joins the pack by itself.
 *
 *   private learners  pricingPlans (weekly / monthly / term / lifetime…), like a course;
 *                     buying gives a BundlePass and every course of the pack until its end
 *   schools           schoolPricePerStudent for one term, × the students chosen
 */
const mongoose = require('mongoose');

const planSchema = new mongoose.Schema({
  label: { type: String, trim: true, maxlength: 40, required: true },
  price: { type: Number, min: 0, required: true },
  durationValue: { type: Number, min: 1, default: null }, // null = lifetime
  durationUnit: { type: String, enum: ['days', 'weeks', 'months', 'years'], default: 'days' },
  isActive: { type: Boolean, default: true },
});

const courseBundleSchema = new mongoose.Schema({
  title: { type: String, trim: true, required: true, maxlength: 120 },
  description: { type: String, trim: true, maxlength: 2000, default: '' },
  thumbnail: { type: String, default: null },
  levels: [{ type: String, trim: true, uppercase: true, maxlength: 20 }], // N1…P6, S1…S6, L3…L5
  courseIds: [{ type: mongoose.Schema.Types.ObjectId, ref: 'Course' }],
  forPrivate: { type: Boolean, default: true },
  forSchools: { type: Boolean, default: false },
  pricingPlans: [planSchema],
  price: { type: Number, default: 0, min: 0 }, // lowest active private option ("from")
  schoolPricePerStudent: { type: Number, default: 0, min: 0 }, // per student per term
  isActive: { type: Boolean, default: true },
  createdBy: { type: mongoose.Schema.Types.ObjectId, ref: 'User' },
}, { timestamps: true });

courseBundleSchema.index({ isActive: 1, forPrivate: 1 });
courseBundleSchema.index({ isActive: 1, forSchools: 1 });
courseBundleSchema.index({ levels: 1 });
courseBundleSchema.index({ courseIds: 1 });

module.exports = mongoose.model('CourseBundle', courseBundleSchema);
