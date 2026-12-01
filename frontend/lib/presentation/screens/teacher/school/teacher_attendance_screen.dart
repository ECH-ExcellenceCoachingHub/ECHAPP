import 'package:flutter/material.dart';

import '../../../../config/app_theme.dart';
import '../../../../services/api/school_service.dart';
import '../../../../widgets/school/school_ui.dart';

/// Take attendance for one class subject on one day. The teacher ticks each
/// student Present / Absent / Late and submits; the report is then visible to
/// the school admin.
class TeacherAttendanceScreen extends StatefulWidget {
  const TeacherAttendanceScreen({super.key, required this.classSubjectId});
  final String classSubjectId;

  @override
  State<TeacherAttendanceScreen> createState() => _TeacherAttendanceScreenState();
}

class _TeacherAttendanceScreenState extends State<TeacherAttendanceScreen> {
  final _svc = SchoolService();
  Map<String, dynamic>? _info;
  List<Map<String, dynamic>> _students = const [];
  Map<String, String> _picks = {}; // studentId -> status
  DateTime _day = DateTime.now();
  bool _submitting = false;
  String? _error;

  static const _statuses = ['present', 'absent', 'late'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final day = DateTime(_day.year, _day.month, _day.day).toIso8601String();
      final [info, dayData] = await Future.wait([_svc.syllabus(widget.classSubjectId), _svc.attendanceDay(widget.classSubjectId, day)]);
      if (!mounted) return;
      final cs = Map<String, dynamic>.from(info['classSubject'] as Map);
      final students = SchoolService.list(dayData['students']);
      final picks = <String, String>{};
      for (final s in students) {
        picks[s['id'] as String] = s['status'] as String? ?? 'absent';
      }
      setState(() {
        _info = cs;
        _students = students;
        _picks = picks;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Map<String, dynamic> get _cs => Map<String, dynamic>.from(_info!['classSubject'] as Map);

  void _pick(String studentId, String status) {
    setState(() => _picks[studentId] = status);
  }

  int get _nPresent => _picks.values.where((s) => s == 'present').length;
  int get _nAbsent => _picks.values.where((s) => s == 'absent').length;
  int get _nLate => _picks.values.where((s) => s == 'late').length;

  Tone _toneFor(String status) => switch (status) {
    'present' => Tone.good,
    'late' => Tone.warn,
    _ => Tone.bad,
  };

  String _labelFor(String status) => switch (status) {
    'present' => 'Present',
    'late' => 'Late',
    _ => 'Absent',
  };

  Future<void> _submit() async {
    setState(() { _submitting = true; _error = null; });
    try {
      final day = DateTime(_day.year, _day.month, _day.day).toIso8601String();
      await _svc.markAttendance(widget.classSubjectId, date: day, students: _picks.entries.map((e) => {'studentId': e.key, 'status': e.value}).toList());
      if (!mounted) return;
      showSnack(context, 'Attendance recorded — the head teacher can now see it.');
      _load();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_info == null) {
      return Scaffold(
        appBar: AppBar(title: const T('Attendance')),
        body: _error == null ? const Center(child: CircularProgressIndicator()) : ErrorRetry(message: _error!, onRetry: _load),
      );
    }
    final cs = _cs;
    final muted = AppTheme.getSecondaryTextColor(context);
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(
        title: T('${cs['subject']} · ${cs['className']}'),
      ),
      body: SchoolPage(onRefresh: _load, children: [
        SectionCard(
          icon: Icons.class_outlined,
          title: 'Class',
          subtitle: '${cs['subject']} · ${plural(_students.length, 'student')}',
          trailing: OutlinedButton.icon(
            icon: const Icon(Icons.event),
            label: T(fmtDay(_day)),
            onPressed: () async {
              final d = await showDatePicker(context: context, firstDate: DateTime.now().subtract(const Duration(days: 60)), lastDate: DateTime.now().add(const Duration(days: 1)), initialDate: _day);
              if (d != null && d != _day) setState(() { _day = d; _picks = {}; });
            },
          ),
          child: Row(children: [
            Expanded(child: StatusPill('$_nPresent present', tone: Tone.good, icon: Icons.check_circle_outline)),
            Expanded(child: StatusPill('$_nAbsent absent', tone: Tone.bad, icon: Icons.close)),
            Expanded(child: StatusPill('$_nLate late', tone: Tone.warn, icon: Icons.access_time_outlined)),
          ]),
        ),
        if (_error != null) Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Material(color: AppTheme.errorColor.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10), child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [const Icon(Icons.error_outline, color: AppTheme.errorColor, size: 20), const SizedBox(width: 10), Expanded(child: Text(_error!, style: TextStyle(color: AppTheme.errorColor, fontSize: 13)))]))),
        ),
        SectionCard(
          title: 'Mark each student',
          subtitle: 'Defaults to Present — tap Absent or Late for the students who are not here.',
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: _students.isEmpty
              ? T('No students in this class yet.', style: TextStyle(color: muted))
              : Column(children: [
                  for (final s in _students)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Material(
                        color: AppTheme.getCardColor(context),
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            final cur = _picks[s['id'] as String] ?? 'present';
                            final next = _statuses[(_statuses.indexOf(cur) + 1) % _statuses.length];
                            _pick(s['id'] as String, next);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Row(children: [
                              CircleAvatar(radius: 18, backgroundColor: AppTheme.primary.withValues(alpha: 0.10), child: T('${s['fullName']}'.isNotEmpty ? '${s['fullName']}'[0] : '?', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppTheme.primary))),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  T('${s['fullName']}', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppTheme.getTextColor(context))),
                                  if ((s['studentCode'] as String?)?.isNotEmpty ?? false) T('Code ${s['studentCode']}', style: TextStyle(fontSize: 11.5, color: muted)),
                                ]),
                              ),
                              Wrap(
                                spacing: 6,
                                children: _statuses.map((status) {
                                  final picked = _picks[s['id'] as String] == status;
                                  return ChoiceChip(
                                    label: Text(_labelFor(status), style: const TextStyle(fontSize: 11)),
                                    selected: picked,
                                    onSelected: (_) => _pick(s['id'] as String, status),
                                    selectedColor: toneColor(context, _toneFor(status)),
                                    showCheckmark: false,
                                    side: BorderSide(color: picked ? toneColor(context, _toneFor(status)) : AppTheme.getBorderColor(context).withValues(alpha: 0.5)),
                                  );
                                }).toList(),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                ]),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _students.isEmpty || _submitting ? null : _submit,
          icon: _submitting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send),
          label: T(_submitting ? 'Recording…' : 'Submit attendance'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}
