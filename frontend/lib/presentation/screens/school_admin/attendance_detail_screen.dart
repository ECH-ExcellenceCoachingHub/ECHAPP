import 'package:flutter/material.dart';

import '../../../../config/app_theme.dart';
import '../../../../services/api/school_service.dart';
import '../../../../widgets/school/school_ui.dart';

/// School admin detail view of one attendance record: every student's status.
class SchoolAdminAttendanceDetailScreen extends StatefulWidget {
  const SchoolAdminAttendanceDetailScreen({super.key, required this.schoolId, required this.attendanceId});
  final String schoolId;
  final String attendanceId;

  @override
  State<SchoolAdminAttendanceDetailScreen> createState() => _SchoolAdminAttendanceDetailScreenState();
}

class _SchoolAdminAttendanceDetailScreenState extends State<SchoolAdminAttendanceDetailScreen> {
  final _svc = SchoolService();
  final _key = GlobalKey<AsyncBodyState<Map<String, dynamic>>>();

  Tone _tone(String status) => switch (status) {
    'present' => Tone.good,
    'late' => Tone.warn,
    _ => Tone.bad,
  };

  String _label(String status) => switch (status) {
    'present' => 'Present',
    'late' => 'Late',
    _ => 'Absent',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(title: const T('Attendance detail')),
      body: AsyncBody<Map<String, dynamic>>(
        key: _key,
        load: () => _svc.attendanceRecord(widget.schoolId, widget.attendanceId),
        builder: (context, d, reload) {
          final students = SchoolService.list(d['students']);
          final total = (d['total'] as num?)?.toInt() ?? students.length;
          final present = (d['present'] as num?)?.toInt() ?? 0;
          final absent = (d['absent'] as num?)?.toInt() ?? 0;
          final late = (d['late'] as num?)?.toInt() ?? 0;
          final date = fmtDay(d['date']);
          return SchoolPage(onRefresh: reload, children: [
            SectionCard(
              icon: Icons.event_note,
              title: '${d['subject'] ?? 'Subject'} · ${d['className'] ?? 'Class'}',
              subtitle: '$date · ${d['teacher'] ?? ''}',
              child: Row(children: [
                Expanded(child: StatusPill('$present present', tone: Tone.good, icon: Icons.check_circle_outline)),
                Expanded(child: StatusPill('$absent absent', tone: Tone.bad, icon: Icons.close)),
                Expanded(child: StatusPill('$late late', tone: Tone.warn, icon: Icons.access_time_outlined)),
              ]),
            ),
            SectionCard(
              title: 'Students',
              subtitle: '$total of $total marked',
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: students.isEmpty
                  ? T('No students recorded.', style: TextStyle(color: AppTheme.getSecondaryTextColor(context)))
                  : Column(children: [
                      for (final s in students)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(radius: 16, backgroundColor: toneColor(context, _tone(s['status'])).withValues(alpha: 0.13), child: T('${s['fullName']}'.isNotEmpty ? '${s['fullName']}'[0] : '?', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.primary))),
                          title: T('${s['fullName']}', style: TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: (s['studentCode'] as String?)?.isNotEmpty == true ? T('Code ${s['studentCode']}', style: TextStyle(fontSize: 11.5, color: AppTheme.getSecondaryTextColor(context))) : null,
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: toneColor(context, _tone(s['status'])).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                            child: T(_label(s['status']), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: toneColor(context, _tone(s['status'])))),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ]),
            ),
            const SizedBox(height: 24),
          ]);
        },
      ),
    );
  }
}
