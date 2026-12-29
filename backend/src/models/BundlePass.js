/**
 * A private learner's access to a course pack: until endsAt (null = lifetime).
 * Each pack course gets an Enrollment (viaBundle) with the same end date;
 * courses that join the pack later are added while the pass is running.
 */
const mongoose = require('mongoose');

const bundlePassSchema = new mongoose.Schema({
  userId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true },
  bundleId: { type: mongoose.Schema.Types.ObjectId, ref: 'CourseBundle', required: true },
  endsAt: { type: Date, default: null },
  payments: [{ type: mongoose.Schema.Types.ObjectId, ref: 'Payment' }],
  plan: { label: String, price: Number, durationValue: Number, durationUnit: String },
  // Reminders sent for the current end date (see course-expiration.service).
  expiryReminders: { for: Date, warnedDays: [Number], endedAt: Date },
}, { timestamps: true });

bundlePassSchema.index({ userId: 1, bundleId: 1 }, { unique: true });
bundlePassSchema.index({ bundleId: 1, endsAt: 1 });

bundlePassSchema.methods.isRunning = function (now = new Date()) {
  return !this.endsAt || this.endsAt > now;
};

module.exports = mongoose.model('BundlePass', bundlePassSchema);
