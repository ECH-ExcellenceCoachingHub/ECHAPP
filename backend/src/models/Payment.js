const mongoose = require('mongoose');

const paymentSchema = new mongoose.Schema({
  userId: {
    type: mongoose.Schema.Types.ObjectId,
    ref: 'User',
    required: [true, 'User ID is required']
  },
  courseId: {
    type: mongoose.Schema.Types.ObjectId,
    ref: 'Course',
    // School-term payments are for a school, not a course.
    required: [function () { return !['school_term', 'course_bundle'].includes(this.purpose); }, 'Course ID is required']
  },
  // purpose 'school_term': the school and the term, then either how many
  // student seats are bought (per-student billing) or which courses
  // (per-course billing; each with the price the server set).
  schoolId: { type: mongoose.Schema.Types.ObjectId, ref: 'School' },
  termId: { type: mongoose.Schema.Types.ObjectId, ref: 'SchoolTerm' },
  seats: { type: Number, min: 0 },
  schoolCourses: [{
    _id: false,
    courseId: { type: mongoose.Schema.Types.ObjectId, ref: 'Course' },
    bundleId: { type: mongoose.Schema.Types.ObjectId, ref: 'CourseBundle' }, // a course pack line (no courseId)
    title: String,
    price: { type: Number, min: 0 }, // what this line costs in this payment
    unitPrice: { type: Number, min: 0 }, // per student (per-student course pricing)
    students: { type: Number, min: 0 }, // students this line pays for
    extraPlaces: { type: Boolean }, // more students on a course already paid on the term
  }],
  amount: {
    type: Number,
    required: [true, 'Amount is required'],
    min: [0, 'Amount cannot be negative']
  },
  currency: {
    type: String,
    default: 'RWF' // Rwanda Francs
  },
  paymentMethod: {
    type: String,
    required: [true, 'Payment method is required'],
    enum: ['mtn_momo', 'airtel_money', 'card', 'free']
  },
  transactionId: {
    type: String,
    required: [true, 'Transaction ID is required'],
    unique: true
  },
  status: {
    type: String,
    enum: ['pending', 'admin_review', 'approved', 'completed', 'failed', 'cancelled'],
    default: 'pending'
  },
  adminApproval: {
    approvedBy: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User'
    },
    approvedAt: {
      type: Date
    },
    adminNotes: {
      type: String
    }
  },
  // 'course' = student enrollment; 'teacher_guide' = teacher access to a course's guide;
  // 'school_term' = a school paying for student seats in a term
  // Course payments: the payment option the learner chose (copied, so later
  // changes to the course's options do not change what was bought).
  plan: {
    planId: { type: mongoose.Schema.Types.ObjectId },
    label: String,
    price: Number,
    durationValue: Number, // null = lifetime
    durationUnit: String,
  },
  // purpose 'course_bundle': a private learner buying a course pack (plan = the option chosen).
  bundleId: { type: mongoose.Schema.Types.ObjectId, ref: 'CourseBundle' },
  purpose: {
    type: String,
    enum: ['course', 'teacher_guide', 'school_term', 'course_bundle'],
    default: 'course'
  },
  contactInfo: {
    type: String,
    required: [true, 'Contact information is required for payment']
  },
  paymentDate: {
    type: Date
  },
  // Set when the payment goes through iTechPay (automatic). Manual payments
  // (admin approval) leave it empty. gateway.reference is the req_ref we
  // generated: the only id we trust when iTechPay or the app reports back.
  gateway: {
    provider: { type: String, enum: ['itecpay'] },
    reference: { type: String },
    gatewayId: String,
    paymentUrl: String,
    phone: String,
    lastStatus: String,
    lastCheckedAt: Date,
    checks: { type: Number, default: 0 },
    gatewayTransactionId: String,
    amountReported: Number,
    expectedAmount: Number,
    commissionRate: Number,
    commissionAccepted: Boolean,
    // Why a payment ended without being fulfilled ('timeout', 'declined', ...) or why fulfilment failed.
    failureReason: String,
    confirmedBy: { type: String, enum: ['callback', 'poll', 'sweeper', 'admin'] },
  }
}, {
  timestamps: true
});

// Index for better performance
paymentSchema.index({ userId: 1 });
paymentSchema.index({ courseId: 1 });
// transactionId already has unique index from schema definition
paymentSchema.index({ status: 1 });
paymentSchema.index({ 'gateway.reference': 1 }, { unique: true, sparse: true });
paymentSchema.index({ 'gateway.provider': 1, status: 1, createdAt: -1 });

module.exports = mongoose.model('Payment', paymentSchema);