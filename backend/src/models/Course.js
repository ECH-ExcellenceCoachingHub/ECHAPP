const mongoose = require('mongoose');

const courseSchema = new mongoose.Schema({
  title: {
    type: String,
    required: [true, 'Course title is required'],
    trim: true,
    maxlength: [200, 'Title cannot exceed 200 characters']
  },
  description: {
    type: String,
    required: [true, 'Course description is required'],
    maxlength: [2000, 'Description cannot exceed 2000 characters']
  },
  price: {
    type: Number,
    required: [true, 'Price is required'],
    min: [0, 'Price cannot be negative']
  },
  duration: {
    type: Number,
    required: [true, 'Duration is required'],
    min: [0, 'Duration cannot be negative']
  },
  durationUnit: {
    type: String,
    enum: ['minutes', 'hours', 'days', 'weeks', 'months'],
    default: 'minutes'
  },
  level: {
    type: String,
    required: [true, 'Level is required'],
    enum: ['beginner', 'intermediate', 'advanced']
  },
  thumbnail: {
    type: String,
    default: null
  },
  instructorName: {
    type: String,
    trim: true,
    default: null
  },
  isPublished: {
    type: Boolean,
    default: false
  },
  createdBy: {
    type: mongoose.Schema.Types.ObjectId,
    ref: 'User',
    required: true
  },
  category: {
    type: mongoose.Schema.Types.ObjectId,
    ref: 'Category'
  },
  type: {
    type: String,
    required: false // Making it optional to avoid breaking existing functionality
  },
  learningObjectives: [{
    type: String
  }],
  requirements: [{
    type: String
  }],
  accessDuration: {
    type: Number,
    default: null, // null means unlimited access
    min: [1, 'Access duration must be at least 1']
  },
  accessDurationUnit: {
    type: String,
    enum: ['hours', 'days', 'weeks', 'months', 'years'],
    default: 'days'
  },
  accessDurationDays: {
    type: Number,
    default: null, // null means unlimited access
    min: [1, 'Access duration must be at least 1 day']
  },
  // Payment options for private learners (weekly, monthly, term…); the learner
  // picks one when paying. Empty = the single price + accessDuration above.
  // See services/payments/coursePlans.service.js.
  pricingPlans: [{
    label: { type: String, trim: true, maxlength: 40, required: true },
    price: { type: Number, min: 0, required: true },
    durationValue: { type: Number, min: 1, default: null }, // null = lifetime
    durationUnit: { type: String, enum: ['days', 'weeks', 'months', 'years'], default: 'days' },
    isActive: { type: Boolean, default: true },
  }],
  enrollmentCount: {
    type: Number,
    default: 0
  },
  averageRating: {
    type: Number,
    default: 0
  },
  assignedTeacherIds: [{
    type: mongoose.Schema.Types.ObjectId,
    ref: 'User'
  }],
  // Lesson-video generation paused by an admin: its videos wait in the queue
  // and workers make other courses' videos instead.
  videoGeneration: {
    paused: { type: Boolean, default: false },
    pausedAt: { type: Date, default: null },
    pausedBy: { type: mongoose.Schema.Types.ObjectId, ref: 'User', default: null }
  },
  // Teacher's guide sold to teachers (separate from the student price).
  // Content lives in the CourseBuildItems of `buildJobId` (purpose 'teacher_guide').
  // Free for school students of these class levels while their school's term
  // is paid (set by the super admin). A course a class subject uses as its
  // syllabus is also free for that class.
  schoolAccess: {
    enabled: { type: Boolean, default: false },
    levels: [{ type: String, trim: true, uppercase: true, maxlength: 20 }], // N1…P6, S1…S6, L3…L5
    subject: { type: String, trim: true, maxlength: 80, default: '' },
  },
  teacherGuide: {
    enabled: { type: Boolean, default: false },
    price: { type: Number, default: 0, min: 0 },
    classLevels: [{ type: String, trim: true }],
    subject: { type: String, trim: true, default: '' },
    description: { type: String, trim: true, default: '' },
    buildJobId: { type: mongoose.Schema.Types.ObjectId, ref: 'CourseBuildJob', default: null },
    publishedAt: { type: Date, default: null }
  }
}, {
  timestamps: true
});

// Index for better search performance
courseSchema.index({ title: 'text', description: 'text' });
courseSchema.index({ level: 1 });
courseSchema.index({ price: 1 });
courseSchema.index({ isPublished: 1 });
courseSchema.index({ assignedTeacherIds: 1 });
courseSchema.index({ 'teacherGuide.enabled': 1 });
courseSchema.index({ 'schoolAccess.enabled': 1, 'schoolAccess.levels': 1 });

module.exports = mongoose.model('Course', courseSchema);