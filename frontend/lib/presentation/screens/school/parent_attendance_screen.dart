import 'package:flutter/material.dart';

import '../../../config/app_theme.dart';
import '../../../services/api/school_service.dart';
import '../../../widgets/school/school_ui.dart';

/// Parent view of one child's attendance: per-day status (present / absent /
/// late) pulled from the attendance records the teachers submitted.
class ParentAttendanceScreen extends StatefulWidget {
  const ParentAttendanceScreen({super.key, required this.childId});
  final String childId;

  @override
  State<ParentAttendanceScreen> createState() => _ParentAttendanceScreenState();
}

class _ParentAttendanceScreenState extends State<ParentAttendanceScreen> {
  final _svc = SchoolService();
  final _key = GlobalKey<AsyncBodyState<Map<String, dynamic>>>();
  String? _from;
  String? _to;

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
      appBar: AppBar(title: const T("My child's attendance")),
      body: AsyncBody<Map<String, dynamic>>(
        key: _key,
        load: () => _svc.childAttendance(widget.childId, from: _from, to: _to),
        builder: (context, d, reload) {
          final child = Map<String, dynamic>.from(d['child'] as Map? ?? {});
          final att = SchoolService.list(d['attendance']);
          final totalDays = att.length;
          final present = att.fold<int>(0, (n, a) => n + ((a['status'] as String) == 'present' ? 1 : 0));
          final absent = att.fold<int>(0, (n, a) => n + ((a['status'] as String) == 'absent' ? 1 : 0));
          final late = att.fold<int>(0, (n, a) => n + ((a['status'] as String) == 'late' ? 1 : 0));
          final rate = totalDays > 0 ? ((present * 100) ~/ totalDays) : null;
          return SchoolPage(onRefresh: reload, children: [
            SectionCard(
              icon: Icons.person_outline,
              title: '${child['fullName'] ?? 'Your child'}',
              subtitle: 'Code ${child['studentCode'] ?? '—'} · ${child['classroomId'] != null ? 'Class ${child['classroomId']}' : ''}',
              child: Row(children: [
                Expanded(child: StatusPill('$present present', tone: Tone.good, icon: Icons.check_circle_outline)),
                Expanded(child: StatusPill('$absent absent', tone: Tone.bad, icon: Icons.close)),
                Expanded(child: StatusPill('$late late', tone: Tone.warn, icon: Icons.access_time_outlined)),
              ]),
            ),
            if (rate != null)
              SectionCard(
                title: 'Attendance rate',
                subtitle: '$totalDays day${totalDays == 1 ? '' : 's'} recorded this term',
                child: ProgressLine(percent: rate, label: '$rate% present'),
              ),
            ActionBar(
              primary: BarAction('Filters', Icons.filter_list, () async {
                final c2 = await showDialog<Map<String, dynamic>?>(context: context, builder: (_) => _FilterDialog(from: _from, to: _to));
                if (mounted && c2 != null) {
                  setState(() { _from = c2['from'] as String?; _to = c2['to'] as String?; });
                  reload();
                }
              }),
              more: [if (_from != null || _to != null) BarAction('Clear filters', Icons.clear_all, () { setState(() { _from = null; _to = null; }); reload(); })],
            ),
            if (_from != null || _to != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(children: [
                  T('Filters:', style: TextStyle(fontSize: 12.5, color: AppTheme.getSecondaryTextColor(context), fontWeight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  if (_from != null) StatusPill('from ${fmtDay(_from)}', tone: Tone.info),
                  if (_to != null) StatusPill('to ${fmtDay(_to)}', tone: Tone.info),
                ]),
              ),
            if (att.isEmpty)
              EmptyState(
                icon: Icons.event_busy_outlined,
                title: 'No attendance yet',
                message: 'Teachers take attendance in class. It will appear here once submitted.',
              ),
            for (final a in att)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                leading: CircleAvatar(
                  radius: 16,
                  backgroundColor: toneColor(context, _tone(a['status'] as String)).withValues(alpha: 0.13),
                  child: T('${a['date']}'.isNotEmpty ? '${a['date']}'[5] : '?', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.primary)),
                ),
                title: T(fmtDay(a['date'])),
                subtitle: T('${a['present']} present · ${a['absent']} absent · ${a['late']} late in class'),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: toneColor(context, _tone(a['status'] as String)).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                  child: T(_label(a['status'] as String), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: toneColor(context, _tone(a['status'] as String)))),
                ),
              ),
            const SizedBox(height: 24),
          ]);
        },
      ),
    );
  }
}

class _FilterDialog extends StatefulWidget {
  const _FilterDialog({this.from, this.to});
  final String? from;
  final String? to;

  @override
  State<_FilterDialog> createState() => _FilterDialogState();
}

class _FilterDialogState extends State<_FilterDialog> {
  String? _from;
  String? _to;

  @override
  void initState() {
    super.initState();
    _from = widget.from;
    _to = widget.to;
  }

  Future<void> _pickDate(bool start) async {
    final d = await showDatePicker(context: context, firstDate: DateTime.now().subtract(const Duration(days: 365)), lastDate: DateTime.now(), initialDate: (start ? _from : _to) != null ? DateTime.tryParse(start ? _from! : _to!) ?? DateTime.now() : DateTime.now());
    if (d != null) setState(() {
      if (start) _from = DateTime(d.year, d.month, d.day).toIso8601String();
      else _to = DateTime(d.year, d.month, d.day).toIso8601String();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const T('Filter by date'),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.event), label: T('From ${_from == null ? 'date' : fmtDay(_from)}'), onPressed: () => _pickDate(true))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.event), label: T('To ${_to == null ? 'date' : fmtDay(_to)}'), onPressed: () => _pickDate(false))),
          ]),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const T('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, {'from': _from, 'to': _to}), child: const T('Apply')),
      ],
    );
  }
}
