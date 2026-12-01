const mongoose = require('mongoose');

/**
 * One day of attendance for one class subject (one teacher's lesson with one
 * class). Each student is marked present / absent / late. A record starts as
 * 'draft' while the teacher ticks students and becomes 'submitted' when the
 * teacher finishes — then the school admin sees the report.
 */
const attendanceSchema = new mongoose.Schema({
  schoolId: { type: mongoose.Schema.Types.ObjectId, ref: 'School', required: true, index: true },
  classroomId: { type: mongoose.Schema.Types.ObjectId, ref: 'Classroom', required: true, index: true },
  classSubjectId: { type: mongoose.Schema.Types.ObjectId, ref: 'ClassSubject', required: true, index: true },
  teacherId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true, index: true },
  termId: { type: mongoose.Schema.Types.ObjectId, ref: 'SchoolTerm' },
  // Calendar date stored at midnight UTC of the local school day.
  date: { type: Date, required: true, index: true },
  status: { type: String, enum: ['draft', 'submitted'], default: 'submitted', index: true },
  students: [{
    studentId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true },
    status: { type: String, enum: ['present', 'absent', 'late'], required: true },
    note: { type: String, trim: true, maxlength: 200 },
  }],
}, { timestamps: true });

// One attendance record per class subject per day (a draft can be replaced).
attendanceSchema.index({ classSubjectId: 1, date: 1 }, { unique: true });

attendanceSchema.pre('validate', function () {
  if (this.date) {
    const d = new Date(this.date);
    d.setUTCHours(0, 0, 0, 0);
    this.date = d;
  }
});

module.exports = mongoose.model('Attendance', attendanceSchema);
