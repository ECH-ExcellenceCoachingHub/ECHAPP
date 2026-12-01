import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../config/app_theme.dart';
import '../../../../services/api/school_service.dart';
import '../../../../widgets/school/school_ui.dart';
import '../school_admin_dashboard_screen.dart';

/// School admin view of attendance: which classes took attendance on which
/// days, how many students were present / absent / late, and per-student detail.
class AttendanceSection extends StatefulWidget {
  const AttendanceSection({super.key, required this.c});
  final SchoolCtx c;

  @override
  State<AttendanceSection> createState() => _AttendanceSectionState();
}

class _AttendanceSectionState extends State<AttendanceSection> {
  final _key = GlobalKey<AsyncBodyState<Map<String, dynamic>>>();
  String? _classId;
  String? _from;
  String? _to;

  @override
  Widget build(BuildContext context) {
    return AsyncBody<Map<String, dynamic>>(
      key: _key,
      load: () => widget.c.svc.schoolAttendance(schoolId: widget.c.schoolId, classId: _classId, from: _from, to: _to),
      builder: (context, d, reload) {
        final att = SchoolService.list(d['attendance']);
        final totalDays = att.length;
        final totalPresent = att.fold<int>(0, (n, a) => n + ((a['present'] as num?)?.toInt() ?? 0));
        final totalAbsent = att.fold<int>(0, (n, a) => n + ((a['absent'] as num?)?.toInt() ?? 0));
        final totalLate = att.fold<int>(0, (n, a) => n + ((a['late'] as num?)?.toInt() ?? 0));

        return SchoolPage(onRefresh: reload, children: [
          MiniStats(items: [
            MiniStat('$totalDays', 'Days recorded', tone: Tone.info),
            MiniStat('$totalPresent', 'Present', tone: Tone.good),
            MiniStat('$totalAbsent', 'Absent', tone: Tone.bad),
            MiniStat('$totalLate', 'Late', tone: Tone.warn),
          ]),
          ActionBar(
            primary: BarAction('Filters', Icons.filter_list, () async {
              final c2 = await showDialog<Map<String, dynamic>?>(context: context, builder: (_) => _FilterDialog(classId: _classId, from: _from, to: _to));
              if (mounted && c2 != null) {
                setState(() { _classId = c2['classId'] as String?; _from = c2['from'] as String?; _to = c2['to'] as String?; });
                reload();
              }
            }),
            more: [if (_classId != null || _from != null || _to != null) BarAction('Clear filters', Icons.clear_all, () { setState(() { _classId = null; _from = null; _to = null; }); reload(); })],
          ),
          if (_classId != null || _from != null || _to != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                T('Filters:', style: TextStyle(fontSize: 12.5, color: AppTheme.getSecondaryTextColor(context), fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                if (_classId != null) StatusPill('class $_classId', tone: Tone.info),
                if (_from != null) StatusPill('from ${fmtDay(_from)}', tone: Tone.info),
                if (_to != null) StatusPill('to ${fmtDay(_to)}', tone: Tone.info),
              ]),
            ),
          if (att.isEmpty)
            EmptyState(
              icon: Icons.event_busy_outlined,
              title: 'No attendance yet',
              message: 'Teachers take attendance in their classes; it appears here once submitted.',
            ),
          for (final a in att)
            EntityTile(
              dense: true,
              leading: CircleAvatar(radius: 16, backgroundColor: AppTheme.primary.withValues(alpha: 0.10), child: T('${a['className'] ?? ''}'.isNotEmpty ? '${a['className'] ?? ''}'[0] : '?', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AppTheme.primary))),
              title: '${a['subject'] ?? 'Subject'} · ${a['className'] ?? 'Class'}',
              subtitle: '${fmtDay(a['date'])} · ${a['teacher'] ?? ''}',
              pills: [
                StatusPill('${a['present']} present', tone: Tone.good),
                StatusPill('${a['absent']} absent', tone: Tone.bad),
                StatusPill('${a['late']} late', tone: Tone.warn),
              ],
              onTap: () => context.push('/school-admin/attendance/${a['id']}?school=${widget.c.schoolId}'),
            ),
          const SizedBox(height: 24),
        ]);
      },
    );
  }
}

class _FilterDialog extends StatefulWidget {
  const _FilterDialog({this.classId, this.from, this.to});
  final String? classId;
  final String? from;
  final String? to;

  @override
  State<_FilterDialog> createState() => _FilterDialogState();
}

class _FilterDialogState extends State<_FilterDialog> {
  String? _classId;
  String? _from;
  String? _to;
  final _classCtrl = TextEditingController();
  bool _busy = false;
  List<Map<String, dynamic>> _classes = const [];

  @override
  void initState() {
    super.initState();
    _classId = widget.classId;
    _from = widget.from;
    _to = widget.to;
    _classCtrl.text = widget.classId ?? '';
    _loadClasses();
  }

  @override
  void dispose() {
    _classCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadClasses() async {
    try {
      final list = await SchoolService().classes('me');
      if (mounted) setState(() => _classes = list);
    } catch (_) {}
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
      title: const T('Filter attendance'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          T('Class', style: TextStyle(fontSize: 12.5, color: AppTheme.getSecondaryTextColor(context))),
          const SizedBox(height: 6),
            DropdownButtonFormField<String>(
            decoration: const InputDecoration(labelText: 'Class'),
            items: [for (final cl in _classes) DropdownMenuItem(value: cl['id'], child: Text('${cl['name']}'))],
            initialValue: _classId,
            onChanged: (v) => setState(() => _classId = v),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.event), label: T('From ${_from == null ? 'date' : fmtDay(_from)}'), onPressed: () => _pickDate(true))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.event), label: T('To ${_to == null ? 'date' : fmtDay(_to)}'), onPressed: () => _pickDate(false))),
          ]),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const T('Cancel')),
        FilledButton(onPressed: _busy ? null : () => Navigator.pop(context, {'classId': _classId, 'from': _from, 'to': _to}), child: const T('Apply')),
      ],
    );
  }
}
