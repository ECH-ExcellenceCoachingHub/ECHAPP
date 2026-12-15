const mongoose = require('mongoose');

/**
 * Study time, one row per learner, course and day (Kigali date). The app sends
 * a heartbeat every minute while a lesson is open, and each heartbeat adds to
 * that day's row. School rows carry the school, class and term so reports can
 * ask "what did S3 A study this term?".
 *
 * Seconds are split by where the study happened:
 *   school  - a school student's own account (courses open only at school)
 *   home    - a parent's phone, studying for their child (credited to the child)
 *   private - everyone else (personal accounts)
 */
const learningDaySchema = new mongoose.Schema({
  userId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true },
  courseId: { type: mongoose.Schema.Types.ObjectId, ref: 'Course', required: true },
  day: { type: String, required: true, match: /^\d{4}-\d{2}-\d{2}$/ },
  seconds: { type: Number, default: 0, min: 0 },
  bySource: {
    school: { type: Number, default: 0, min: 0 },
    home: { type: Number, default: 0, min: 0 },
    private: { type: Number, default: 0, min: 0 },
  },
  lessonsCompleted: { type: Number, default: 0, min: 0 },
  schoolId: { type: mongoose.Schema.Types.ObjectId, ref: 'School', default: null },
  classroomId: { type: mongoose.Schema.Types.ObjectId, ref: 'Classroom', default: null },
  termId: { type: mongoose.Schema.Types.ObjectId, ref: 'SchoolTerm', default: null },
  lastLessonId: { type: mongoose.Schema.Types.ObjectId, ref: 'Lesson', default: null },
  lastAt: { type: Date, default: Date.now },
}, { timestamps: true });

learningDaySchema.index({ userId: 1, courseId: 1, day: 1 }, { unique: true });
learningDaySchema.index({ userId: 1, day: 1 });
learningDaySchema.index({ schoolId: 1, day: 1 });

module.exports = mongoose.model('LearningDay', learningDaySchema);
