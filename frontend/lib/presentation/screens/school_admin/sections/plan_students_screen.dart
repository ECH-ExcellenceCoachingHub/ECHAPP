import 'package:flutter/material.dart';

import '../../../../config/app_theme.dart';
import '../../../../services/api/school_service.dart';
import '../../../../widgets/school/school_ui.dart';

/// The school paid for a number of student places: the school admin chooses
/// which registered students are in the plan (get the school's courses).
/// Pops true when the choice was saved.
class PlanStudentsScreen extends StatefulWidget {
  const PlanStudentsScreen({super.key, required this.svc, required this.schoolId});
  final SchoolService svc;
  final String schoolId;

  @override
  State<PlanStudentsScreen> createState() => _PlanStudentsScreenState();
}

class _PlanStudentsScreenState extends State<PlanStudentsScreen> {
  Map<String, dynamic>? _d;
  String? _error;
  final Set<String> _picked = {};
  String _q = '';
  String? _classId;
  bool _onlyPicked = false;
  bool _saving = false;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await widget.svc.planStudents(widget.schoolId);
      setState(() {
        _d = d;
        _picked
          ..clear()
          ..addAll(SchoolService.list(d['students']).where((s) => s['inPlan'] == true).map((s) => '${s['id']}'));
        _dirty = false;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  int? get _limit => (_d?['limit'] as num?)?.toInt();

  void _toggle(String id, bool on) {
    final limit = _limit;
    if (on && limit != null && _picked.length >= limit) {
      showSnack(context, 'All $limit paid places are taken. Untick a student first.', error: true);
      return;
    }
    setState(() {
      on ? _picked.add(id) : _picked.remove(id);
      _dirty = true;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final all = SchoolService.list(_d!['students']);
      await widget.svc.setPlanStudents(widget.schoolId, [for (final s in all) if (_picked.contains('${s['id']}')) '${s['id']}']);
      if (!mounted) return;
      showSnack(context, '${_picked.length} students in the plan');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await confirm(context, title: 'Leave without saving?', message: 'Your changes to the students in the plan are not saved.', confirmLabel: 'Leave', destructive: true);
        if (leave && context.mounted) {
          setState(() => _dirty = false);
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const T('Students in the plan')),
        body: _error != null
            ? ErrorRetry(message: _error!, onRetry: _load)
            : _d == null
                ? const Center(child: CircularProgressIndicator())
                : _body(),
        bottomNavigationBar: _d == null || _limit == null || _d!['everyone'] == true && !_dirty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton.icon(
                    onPressed: _saving || !_dirty ? null : _save,
                    icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check),
                    label: Text('${trSchool(context, 'Save')} (${_picked.length} / $_limit)'),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _body() {
    final all = SchoolService.list(_d!['students']);
    final limit = _limit;
    final total = all.length;

    if (limit == null) {
      return SchoolPage(onRefresh: _load, children: [
        InfoBanner(tone: Tone.good, icon: Icons.verified_outlined, text: 'Your plan has no student limit: all $total students get the school\'s courses.'),
      ]);
    }

    final classes = <String, String>{};
    for (final s in all) {
      final c = s['classroom'] as Map?;
      if (c != null) classes['${c['id']}'] = '${c['name']}';
    }
    final q = _q.trim().toLowerCase();
    final shown = all.where((s) {
      if (_onlyPicked && !_picked.contains('${s['id']}')) return false;
      if (_classId != null && '${(s['classroom'] as Map?)?['id']}' != _classId) return false;
      if (q.isNotEmpty && !'${s['fullName']} ${s['studentCode']}'.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
    final left = limit - _picked.length;
    final shownIds = shown.map((s) => '${s['id']}').toList();
    final allShownPicked = shown.isNotEmpty && shownIds.every(_picked.contains);

    return SchoolPage(onRefresh: _load, children: [
      MiniStats(items: [
        MiniStat('$limit', 'Paid places', tone: Tone.info),
        MiniStat('${_picked.length}', 'In the plan', tone: Tone.good),
        MiniStat('$total', 'Students'),
        MiniStat('${left < 0 ? 0 : left}', 'Places left', tone: left > 0 ? Tone.warn : Tone.neutral),
      ]),
      InfoBanner(
        text: total <= limit && !_dirty
            ? 'You have fewer students than paid places, so every student is in the plan. You only need to choose when you have more students than places.'
            : 'Tick the students who get the school\'s courses this term (at most $limit). The others can still sign in for homework and class groups, but cannot open the courses.'
                '${_d!['chosen'] != true ? ' Until you save, the students registered first fill the places.' : ''}',
      ),
      SectionCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: trSchool(context, 'Name or student code'), isDense: true),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                initialValue: _classId,
                isExpanded: true,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Class', isDense: true),
                items: [
                  const DropdownMenuItem(value: null, child: T('All classes')),
                  for (final e in classes.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _classId = v),
              ),
            ),
            const SizedBox(width: 10),
            FilterChip(label: const T('Only in plan'), selected: _onlyPicked, onSelected: (v) => setState(() => _onlyPicked = v)),
          ]),
        ]),
      ),
      if (shown.isEmpty)
        const EmptyState(icon: Icons.groups_outlined, title: 'No students found')
      else
        SectionCard(
          padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
          child: Column(children: [
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              value: allShownPicked,
              title: T(q.isEmpty && _classId == null ? 'Select all' : 'Select all shown', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: T('${shown.length} shown', style: TextStyle(color: AppTheme.getSecondaryTextColor(context), fontSize: 12)),
              onChanged: (v) {
                if (v == true) {
                  final add = shownIds.where((id) => !_picked.contains(id)).toList();
                  final room = limit - _picked.length;
                  if (add.length > room) {
                    showSnack(context, 'Only $room place${room == 1 ? '' : 's'} left: the first $room shown were added.', error: true);
                  }
                  setState(() {
                    _picked.addAll(add.take(room < 0 ? 0 : room));
                    _dirty = true;
                  });
                } else {
                  setState(() {
                    _picked.removeAll(shownIds);
                    _dirty = true;
                  });
                }
              },
            ),
            const RowDivider(),
            for (final s in shown)
              CheckboxListTile(
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                value: _picked.contains('${s['id']}'),
                title: Text('${s['fullName']}'),
                subtitle: Text([s['studentCode'], (s['classroom'] as Map?)?['name']].where((x) => x != null && '$x'.isNotEmpty).join(' · ')),
                onChanged: (v) => _toggle('${s['id']}', v == true),
              ),
          ]),
        ),
    ]);
  }
}
