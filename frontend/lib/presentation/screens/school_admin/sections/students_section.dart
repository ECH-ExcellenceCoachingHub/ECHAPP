import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../services/api/school_service.dart';
import '../../../../widgets/school/login_cards_pdf.dart';
import '../../../../widgets/school/pickers.dart';
import '../../../../widgets/school/school_reports_pdf.dart';
import '../../../../widgets/school/school_ui.dart';
import '../../school/class_detail_screen.dart';
import '../../school/student_detail_screen.dart';
import '../../school/student_form_screen.dart';
import '../school_admin_dashboard_screen.dart';
import 'plan_students_screen.dart';

/// Every student of the school: search, filter by class, register, move, new PIN.
class StudentsSection extends StatefulWidget {
  const StudentsSection({super.key, required this.c});
  final SchoolCtx c;

  @override
  State<StudentsSection> createState() => _StudentsSectionState();
}

class _StudentsSectionState extends State<StudentsSection> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _classes = [];
  List<Map<String, dynamic>> _students = [];
  int _total = 0;
  String? _classId;
  String _filter = 'all'; // all | unassigned | removed
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      _classes = await widget.c.svc.classes(widget.c.schoolId);
    } catch (_) {}
    await _load();
  }

  Future<void> _load() async {
    setState(() { _loading = _students.isEmpty; _error = null; });
    try {
      final r = await widget.c.svc.students(
        widget.c.schoolId,
        classId: _filter == 'all' ? _classId : null,
        search: _search.text.trim(),
        unassigned: _filter == 'unassigned',
        active: _filter == 'removed' ? 'false' : 'true',
      );
      setState(() {
        _students = SchoolService.list(r['students']);
        _total = (r['total'] as num?)?.toInt() ?? _students.length;
        _loading = false;
      });
    } catch (e) {
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Future<void> _register() async {
    if (_classes.isEmpty) {
      showSnack(context, 'Create a class first (Classes → Add classes).', error: true);
      widget.c.go('classes');
      return;
    }
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StudentFormScreen(schoolId: widget.c.schoolId, classes: _classes)));
    if (ok == true) { _init(); widget.c.reloadSchool(); }
  }

  Future<void> _import() async {
    if (_classes.isEmpty) return _register();
    final cl = await showDialog<Map<String, dynamic>>(context: context, builder: (ctx) => SimpleDialog(
      title: const T('Import into which class?'),
      children: [for (final c in _classes) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, c), child: T('${c['name']}'))],
    ));
    if (cl == null || !mounted) return;
    final done = await showDialog<bool>(context: context, builder: (_) => ImportStudentsDialog(svc: widget.c.svc, schoolId: widget.c.schoolId, classroomId: '${cl['id']}', className: '${cl['name']}'));
    if (done == true) { _init(); widget.c.reloadSchool(); }
  }

  /// Login cards for students the admin picks from the whole school (any classes).
  Future<void> _printCards() async {
    List<Map<String, dynamic>> all;
    try {
      all = SchoolService.list((await widget.c.svc.planStudents(widget.c.schoolId))['students']);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
      return;
    }
    if (!mounted) return;
    final withClass = all.where((s) => s['classroom'] != null).map((s) => {
          ...s,
          'studentCode': '${s['studentCode'] ?? ''} · ${(s['classroom'] as Map)['name']}',
        }).toList();
    if (withClass.isEmpty) {
      showSnack(context, 'Put students in a class first: cards are printed per class.', error: true);
      return;
    }
    final ids = await pickStudents(context, students: withClass, title: 'Print login cards for', confirmLabel: 'Print cards');
    if (ids == null || ids.isEmpty || !mounted) return;
    await _printFor(all.where((s) => ids.contains('${s['id']}')).toList());
  }

  Future<void> _printFor(List<Map<String, dynamic>> students) async {
    final byClass = <String, LoginCardGroup>{};
    for (final s in students) {
      final c = s['classroom'] as Map?;
      if (c == null) continue;
      final id = '${c['id']}';
      final g = byClass[id];
      byClass[id] = LoginCardGroup(classId: id, className: '${c['name']}', studentIds: [...?g?.studentIds, '${s['id']}']);
    }
    if (byClass.isEmpty) {
      showSnack(context, 'Put the student in a class first: cards are printed per class.', error: true);
      return;
    }
    await printLoginCards(context, widget.c.svc, groups: byClass.values.toList(), title: students.length == 1 ? '${students.first['fullName']}' : null);
  }

  Future<void> _openPlan() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => PlanStudentsScreen(svc: widget.c.svc, schoolId: widget.c.schoolId)));
    if (changed == true) { _load(); widget.c.reloadSchool(); }
  }

  @override
  Widget build(BuildContext context) {
    final sub = Map<String, dynamic>.from(widget.c.school['subscription'] as Map? ?? {});
    final limit = sub['studentLimit'];
    final students = (widget.c.school['studentCount'] as num?)?.toInt() ?? 0;
    return SchoolPage(onRefresh: _load, children: [
      MiniStats(items: [
        MiniStat('${widget.c.school['studentCount'] ?? 0}', 'Students', tone: Tone.info),
        MiniStat(limit == null ? 'No limit' : '$limit', 'Paid places', tone: limit is num && students > limit ? Tone.warn : Tone.neutral),
        if (limit is num && students > limit)
          MiniStat('${widget.c.school['inPlanCount'] ?? limit}', 'In the plan', tone: Tone.good)
        else
          MiniStat('${_classes.length}', 'Classes'),
      ]),
      if (limit is num && students > limit)
        InkWell(
          onTap: _openPlan,
          borderRadius: BorderRadius.circular(12),
          child: InfoBanner(
            tone: Tone.warn,
            text: 'You have $students students but $limit paid places. Only the students in the plan get the school\'s courses. Tap here to choose them.',
          ),
        ),
      ActionBar(
        primary: BarAction('Register student', Icons.person_add_alt_1_outlined, _register),
        more: [
          BarAction('Import a list', Icons.playlist_add_outlined, _import),
          BarAction('Print login cards', Icons.badge_outlined, _printCards),
          BarAction('Students in the plan', Icons.verified_user_outlined, _openPlan),
          BarAction('School report (PDF)', Icons.picture_as_pdf_outlined, () => downloadSchoolReport(context, widget.c.svc, schoolId: widget.c.schoolId, schoolName: '${widget.c.school['name'] ?? 'school'}')),
        ],
      ),
      SectionCard(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 640;
          final search = TextField(
            controller: _search,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: trSchool(context, 'Name or student code'), isDense: true),
            onChanged: (_) { _debounce?.cancel(); _debounce = Timer(const Duration(milliseconds: 350), _load); },
          );
          final cls = DropdownButtonFormField<String?>(
            initialValue: _classId,
            isExpanded: true,
            isDense: true,
            decoration: const InputDecoration(labelText: 'Class', isDense: true),
            items: [const DropdownMenuItem(value: null, child: T('All classes')), for (final c in _classes) DropdownMenuItem(value: '${c['id']}', child: T('${c['name']}'))],
            onChanged: (v) { setState(() { _classId = v; _filter = 'all'; }); _load(); },
          );
          final status = SegmentedButton<String>(
            style: schoolSegmentStyle(context),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'all', label: T('Active')),
              ButtonSegment(value: 'unassigned', label: T('No class')),
              ButtonSegment(value: 'removed', label: T('Removed')),
            ],
            selected: {_filter},
            onSelectionChanged: (v) { setState(() => _filter = v.first); _load(); },
          );
          if (wide) {
            return Row(children: [Expanded(flex: 3, child: search), const SizedBox(width: 10), Expanded(flex: 2, child: cls), const SizedBox(width: 10), status]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [search, const SizedBox(height: 10), cls, const SizedBox(height: 10), status]);
        }),
      ),
      if (_loading)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
      else if (_error != null)
        ErrorRetry(message: _error!, onRetry: _load)
      else if (_students.isEmpty)
        const EmptyState(icon: Icons.groups_outlined, title: 'No students found')
      else
        SectionCard(
          icon: Icons.groups_outlined,
          title: plural(_total, 'student'),
          padding: const EdgeInsets.fromLTRB(14, 16, 8, 6),
          child: Column(children: [
            for (var i = 0; i < _students.length; i++) ...[if (i > 0) const RowDivider(), _tile(_students[i])],
          ]),
        ),
    ]);
  }

  Future<bool> Function() _editFn(Map<String, dynamic> s) => () async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StudentFormScreen(schoolId: widget.c.schoolId, existing: s, classes: _classes))) == true;

  Widget _tile(Map<String, dynamic> s) {
    final g = (s['guardians'] as List?) ?? const [];
    return EntityTile(
      leading: InitialsAvatar('${s['fullName']}', tone: s['isActive'] == false ? Tone.neutral : null),
      title: '${s['fullName']}',
      subtitle: '${s['studentCode'] ?? ''}',
      pills: [
        if (s['classroom']?['name'] != null) StatusPill('${s['classroom']['name']}', tone: Tone.info, icon: Icons.meeting_room_outlined) else const StatusPill('No class', tone: Tone.warn),
        if (g.isNotEmpty) StatusPill('Parent: ${g.first['name'] ?? g.first['phone'] ?? ''}', tone: g.first['hasAccount'] == true ? Tone.good : Tone.neutral, icon: Icons.family_restroom_outlined),
        if (s['isActive'] == false) const StatusPill('Removed', tone: Tone.bad),
      ],
      onTap: () async {
        final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StudentDetailScreen(
              schoolId: widget.c.schoolId,
              studentId: '${s['id']}',
              name: '${s['fullName']}',
              onEdit: _editFn(s),
            )));
        if (changed == true) _load();
      },
      trailing: PopupMenuButton<String>(
        onSelected: (v) async {
          final svc = widget.c.svc;
          try {
            if (v == 'edit') {
              if (await _editFn(s)()) _load();
            } else if (v == 'card') {
              await _printFor([s]);
            } else if (v == 'pin') {
              if (!await confirm(context, title: 'New PIN for ${s['fullName']}?', message: 'The old PIN stops working and the student is signed out everywhere.', confirmLabel: 'Create new PIN')) return;
              final r = await svc.resetCredentials(widget.c.schoolId, '${s['id']}');
              final c = Map<String, dynamic>.from(r['credentials'] as Map);
              if (mounted) await showCredentialsDialog(context, title: 'New sign-in for ${s['fullName']}', rows: [MapEntry('Student code', '${c['studentCode']}'), MapEntry('PIN', '${c['pin']}')]);
            } else if (v == 'move') {
              final to = await showDialog<Map<String, dynamic>>(context: context, builder: (ctx) => SimpleDialog(
                title: T('Class of ${s['fullName']}'),
                children: [for (final c in _classes) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, c), child: T('${c['name']}'))],
              ));
              if (to == null) return;
              await svc.updateMember(widget.c.schoolId, '${s['id']}', {'classroomId': to['id']});
              _load();
            } else if (v == 'toggle') {
              final active = s['isActive'] != false;
              if (active && !await confirm(context, title: 'Remove ${s['fullName']}?', message: 'Frees a paid place. History is kept; you can reactivate later.', confirmLabel: 'Remove', destructive: true)) return;
              await svc.updateMember(widget.c.schoolId, '${s['id']}', {'isActive': !active});
              _load();
              widget.c.reloadSchool();
            }
          } catch (e) {
            if (mounted) showSnack(context, e.toString(), error: true);
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: T('Edit details')),
          const PopupMenuItem(value: 'pin', child: T('New PIN')),
          if (s['isActive'] != false && s['classroom'] != null) const PopupMenuItem(value: 'card', child: T('Print login card')),
          const PopupMenuItem(value: 'move', child: T('Change class')),
          PopupMenuItem(value: 'toggle', child: Text(s['isActive'] == false ? 'Reactivate' : 'Remove from school')),
        ],
      ),
    );
  }
}
