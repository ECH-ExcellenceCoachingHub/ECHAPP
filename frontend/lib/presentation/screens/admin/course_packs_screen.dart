import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../config/app_theme.dart';
import '../../../models/course.dart';
import '../../../models/course_bundle.dart';
import '../../../services/api/bundle_service.dart';
import '../../../services/api/course_service.dart';
import '../../../widgets/course/payment_options_editor.dart';
import '../courses/course_bundles.dart' show levelsLabel, rwf;

/// Admin: course packs — several courses sold at one price, e.g. every Upper
/// primary course, or every O level course. Private learners choose one of the
/// pack's payment options; schools pay a price per student per term.
class CoursePacksScreen extends StatefulWidget {
  const CoursePacksScreen({super.key, this.service});
  final BundleService? service;

  @override
  State<CoursePacksScreen> createState() => _CoursePacksScreenState();
}

class _CoursePacksScreenState extends State<CoursePacksScreen> {
  late final BundleService _svc = widget.service ?? BundleService();
  List<CourseBundle>? _packs;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await _svc.adminList();
      if (mounted) setState(() => _packs = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _edit([CourseBundle? pack]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CoursePackEditor(service: _svc, pack: pack)));
    if (saved == true) _load();
  }

  Future<void> _toggle(CourseBundle p) async {
    try {
      await _svc.save({'isActive': !p.isActive}, id: p.id);
      _load();
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _remove(CourseBundle p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${p.title}?'),
        content: const Text('If learners or schools already bought it, it is switched off instead: they keep what they paid for.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      _snack(await _svc.remove(p.id));
      _load();
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  void _snack(String m, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), backgroundColor: error ? Colors.red : null));
  }

  @override
  Widget build(BuildContext context) {
    final packs = _packs;
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(
        title: const Text('Course packs'),
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => context.canPop() ? context.pop() : context.go('/admin/courses')),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('new-pack'),
        onPressed: () => _edit(),
        backgroundColor: AppTheme.primaryGreen,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New pack'),
      ),
      body: _error != null
          ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text(_error!), const SizedBox(height: 8), OutlinedButton(onPressed: _load, child: const Text('Try again'))]))
          : packs == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
                    Text(
                      'Sell several courses at one price, for example every Upper primary course (P4–P6) or every O level course (S1–S3). '
                      'Courses added later for those levels join the pack by themselves.',
                      style: TextStyle(color: AppTheme.getSecondaryTextColor(context), height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    if (packs.isEmpty)
                      const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No course pack yet. Tap "New pack".'))),
                    for (final p in packs) _tile(p),
                  ]),
                ),
    );
  }

  Widget _tile(CourseBundle p) {
    final muted = AppTheme.getSecondaryTextColor(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _edit(p),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(p.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  if (!p.isActive) const Chip(label: Text('Off'), visualDensity: VisualDensity.compact),
                ]),
                if (p.levels.isNotEmpty) Text(levelsLabel(p.levels), style: TextStyle(color: muted)),
                const SizedBox(height: 4),
                Wrap(spacing: 12, runSpacing: 2, children: [
                  if (p.forPrivate) Text('Learners: ${p.courseCount ?? 0} courses · from ${rwf(p.price)}', style: const TextStyle(fontSize: 13)),
                  if (p.forSchools) Text('Schools: ${p.schoolCourseCount ?? 0} courses · ${rwf(p.schoolPricePerStudent)} per student per term', style: const TextStyle(fontSize: 13)),
                  if ((p.passes ?? 0) > 0) Text('${p.passes} learner${p.passes == 1 ? '' : 's'} with the pack now', style: TextStyle(fontSize: 13, color: muted)),
                ]),
              ]),
            ),
            PopupMenuButton<String>(
              onSelected: (v) => v == 'toggle' ? _toggle(p) : _remove(p),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'toggle', child: Text(p.isActive ? 'Stop selling' : 'Sell again')),
                const PopupMenuItem(value: 'remove', child: Text('Remove', style: TextStyle(color: Colors.red))),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}

/// Create or edit one pack.
class CoursePackEditor extends StatefulWidget {
  const CoursePackEditor({super.key, required this.service, this.pack, this.courseService});
  final BundleService service;
  final CourseBundle? pack;
  final CourseService? courseService;

  @override
  State<CoursePackEditor> createState() => _CoursePackEditorState();
}

class _CoursePackEditorState extends State<CoursePackEditor> {
  late final _title = TextEditingController(text: widget.pack?.title ?? '');
  late final _description = TextEditingController(text: widget.pack?.description ?? '');
  late final _schoolPrice = TextEditingController(text: (widget.pack?.schoolPricePerStudent ?? 0) > 0 ? widget.pack!.schoolPricePerStudent.round().toString() : '');
  late final Set<String> _levels = {...?widget.pack?.levels};
  late final Set<String> _courseIds = {...?widget.pack?.courseIds};
  late bool _forPrivate = widget.pack?.forPrivate ?? true;
  late bool _forSchools = widget.pack?.forSchools ?? false;
  late List<CoursePlan> _plans = [...?widget.pack?.pricingPlans];
  List<Course>? _allCourses;
  Map<String, dynamic>? _preview;
  Timer? _debounce;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _refreshPreview();
    (widget.courseService ?? CourseService()).getAllCourses().then((c) {
      if (mounted) setState(() => _allCourses = c);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _title.dispose();
    _description.dispose();
    _schoolPrice.dispose();
    super.dispose();
  }

  void _refreshPreview() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (_levels.isEmpty && _courseIds.isEmpty) {
        if (mounted) setState(() => _preview = {'courseCount': 0, 'schoolCourseCount': 0, 'courses': []});
        return;
      }
      try {
        final p = await widget.service.preview(levels: _levels.toList(), courseIds: _courseIds.toList());
        if (mounted) setState(() => _preview = p);
      } catch (_) {}
    });
  }

  void _toggleGroup(LevelGroup g) {
    setState(() {
      final all = g.levels.every(_levels.contains);
      if (all) {
        _levels.removeAll(g.levels);
      } else {
        _levels.addAll(g.levels);
      }
      if (_title.text.trim().isEmpty && !all) _title.text = '${g.label} (${g.levels.first}–${g.levels.last})';
    });
    _refreshPreview();
  }

  Future<void> _pickCourses() async {
    final all = _allCourses;
    if (all == null) return;
    final picked = await showDialog<Set<String>>(context: context, builder: (_) => _CoursePickDialog(courses: all, selected: _courseIds));
    if (picked == null) return;
    setState(() {
      _courseIds
        ..clear()
        ..addAll(picked);
    });
    _refreshPreview();
  }

  String? _problem() {
    if (_title.text.trim().isEmpty) return 'Give the pack a name';
    if (_levels.isEmpty && _courseIds.isEmpty) return 'Choose class levels or courses';
    if (!_forPrivate && !_forSchools) return 'Sell it to learners, to schools, or both';
    if (_forPrivate) {
      if (_plans.where((p) => p.isActive && p.price > 0).isEmpty) return 'Add at least one payment option for learners';
      final p = paymentOptionsProblem(_plans);
      if (p != null) return p;
    }
    if (_forSchools && !((double.tryParse(_schoolPrice.text.trim()) ?? 0) > 0)) return 'Enter the price per student per term for schools';
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem), backgroundColor: Colors.red));
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.service.save({
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        'levels': _levels.toList(),
        'courseIds': _courseIds.toList(),
        'forPrivate': _forPrivate,
        'forSchools': _forSchools,
        'pricingPlans': _forPrivate ? _plans.map((p) => p.toJson()).toList() : (widget.pack?.pricingPlans ?? const []).map((p) => p.toJson()).toList(),
        'schoolPricePerStudent': _forSchools ? (double.tryParse(_schoolPrice.text.trim()) ?? 0) : (widget.pack?.schoolPricePerStudent ?? 0),
      }, id: widget.pack?.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final picked = (_allCourses ?? const <Course>[]).where((c) => _courseIds.contains(c.id)).toList();
    final pv = _preview;
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(title: Text(widget.pack == null ? 'New course pack' : 'Edit course pack')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Upper primary (P4–P6)')),
          const SizedBox(height: 10),
          TextField(controller: _description, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'Description (optional)')),
          const SizedBox(height: 18),
          const Text('Class levels', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text('Every published course for these levels is in the pack, now and later.', style: TextStyle(color: muted, fontSize: 12.5)),
          const SizedBox(height: 8),
          for (final g in LevelGroup.all)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ActionChip(
                  avatar: Icon(g.levels.every(_levels.contains) ? Icons.check_circle : Icons.add_circle_outline, size: 18,
                      color: g.levels.every(_levels.contains) ? AppTheme.primaryGreen : muted),
                  label: Text(g.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  onPressed: () => _toggleGroup(g),
                ),
                for (final l in g.levels)
                  FilterChip(
                    label: Text(l),
                    selected: _levels.contains(l),
                    visualDensity: VisualDensity.compact,
                    onSelected: (v) {
                      setState(() => v ? _levels.add(l) : _levels.remove(l));
                      _refreshPreview();
                    },
                  ),
              ]),
            ),
          const SizedBox(height: 12),
          Row(children: [
            const Expanded(child: Text('Other courses', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            TextButton.icon(onPressed: _allCourses == null ? null : _pickCourses, icon: const Icon(Icons.playlist_add), label: Text(_courseIds.isEmpty ? 'Add courses' : 'Change')),
          ]),
          Text('Optional: courses to include whatever their level.', style: TextStyle(color: muted, fontSize: 12.5)),
          if (picked.isNotEmpty)
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final c in picked)
                InputChip(
                  label: Text(c.title, overflow: TextOverflow.ellipsis),
                  onDeleted: () {
                    setState(() => _courseIds.remove(c.id));
                    _refreshPreview();
                  },
                ),
            ]),
          const SizedBox(height: 10),
          if (pv != null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AppTheme.primaryGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${pv['courseCount'] ?? 0} courses for learners · ${pv['schoolCourseCount'] ?? 0} offered to schools',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                if (((pv['courses'] as List?) ?? const []).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    ((pv['courses'] as List).take(8).map((c) => '${(c as Map)['title']}').join(', ')) +
                        ((pv['courses'] as List).length > 8 ? ' and ${(pv['courses'] as List).length - 8} more' : ''),
                    style: TextStyle(color: muted, fontSize: 12.5),
                  ),
                ],
              ]),
            ),
          const Divider(height: 32),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _forPrivate,
            onChanged: (v) => setState(() => _forPrivate = v),
            title: const Text('Sell to learners', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('They choose one of the options below (weekly, monthly, term…)'),
          ),
          if (_forPrivate) PaymentOptionsEditor(initial: _plans, onChanged: (p) => _plans = p),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _forSchools,
            onChanged: (v) => setState(() => _forSchools = v),
            title: const Text('Sell to schools', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Only courses marked for schools are included'),
          ),
          if (_forSchools)
            TextField(
              controller: _schoolPrice,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Price per student per term (RWF)', prefixText: 'RWF '),
            ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('save-pack'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: AppTheme.primaryGreen),
            onPressed: _saving ? null : _save,
            child: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Save pack'),
          ),
        ]),
      ),
    );
  }
}

class _CoursePickDialog extends StatefulWidget {
  const _CoursePickDialog({required this.courses, required this.selected});
  final List<Course> courses;
  final Set<String> selected;

  @override
  State<_CoursePickDialog> createState() => _CoursePickDialogState();
}

class _CoursePickDialogState extends State<_CoursePickDialog> {
  late final Set<String> _sel = {...widget.selected};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final shown = widget.courses.where((c) => q.isEmpty || c.title.toLowerCase().contains(q)).toList();
    return AlertDialog(
      title: const Text('Courses in the pack'),
      content: SizedBox(
        width: 480,
        height: 460,
        child: Column(children: [
          TextField(
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search courses', isDense: true),
            onChanged: (v) => setState(() => _q = v.trim()),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(children: [
              for (final c in shown)
                CheckboxListTile(
                  dense: true,
                  value: _sel.contains(c.id),
                  onChanged: (v) => setState(() => v == true ? _sel.add(c.id) : _sel.remove(c.id)),
                  title: Text(c.title),
                  subtitle: Text((c.price ?? 0) > 0 ? rwf(c.price!) : 'Free'),
                ),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, _sel), child: Text('Done (${_sel.length})')),
      ],
    );
  }
}
