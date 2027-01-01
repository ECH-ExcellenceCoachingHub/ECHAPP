import 'package:flutter/material.dart';

import '../../../config/app_theme.dart';
import '../../../models/course.dart';
import '../../../models/course_bundle.dart';
import '../../../services/admin_service.dart';
import '../../../services/api/bundle_service.dart';
import '../../../utils/learning_path.dart';

/// Give one learner course packs and/or several courses at once (admin, private students).
///
///   Free trial   — open for N days, no payment recorded
///   Already paid — paid outside the app: a payment is recorded and the course opens
///   Ask to pay   — a payment request; the course opens when it is approved
///
/// Packs (P4–P6, S1–S3, S4–S6) come first, the learner's class suggested; a
/// pack's courses are not picked or charged again one by one.
///
/// Returns true when at least one course or pack was given.
Future<bool?> showAssignCoursesDialog(
  BuildContext context, {
  required String studentId,
  required String studentName,
  String? studentPhone,
  String? studentLevel,
  required List<Course> courses,
  Set<String> enrolledCourseIds = const {},
  List<Map<String, dynamic>> packPasses = const [],
  BundleService? bundleService,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => AssignCoursesDialog(
      studentId: studentId,
      studentName: studentName,
      studentPhone: studentPhone,
      studentLevel: studentLevel,
      courses: courses,
      enrolled: enrolledCourseIds,
      packPasses: packPasses,
      bundleService: bundleService ?? BundleService(),
    ),
  );
}

class AssignCoursesDialog extends StatefulWidget {
  const AssignCoursesDialog({
    super.key,
    required this.studentId,
    required this.studentName,
    this.studentPhone,
    this.studentLevel,
    required this.courses,
    required this.enrolled,
    this.packPasses = const [],
    required this.bundleService,
    this.admin,
  });
  final String studentId;
  final String studentName;
  final String? studentPhone;
  /// The learner's class (P4…S6), to suggest the pack and filter the courses.
  final String? studentLevel;
  final List<Course> courses;
  final Set<String> enrolled;
  final List<Map<String, dynamic>> packPasses;
  final BundleService bundleService;
  final AdminService? admin;

  @override
  State<AssignCoursesDialog> createState() => _AssignCoursesDialogState();
}

class _AssignCoursesDialogState extends State<AssignCoursesDialog> {
  late final _admin = widget.admin ?? AdminService();
  final _search = TextEditingController();
  final _days = TextEditingController(text: '7');
  final _reference = TextEditingController();
  late final _contact = TextEditingController(text: widget.studentPhone ?? '');
  final Set<String> _picked = {};
  /// Payment option per course (courses with several options), paid / request modes.
  final Map<String, String> _planOf = {};
  String _mode = 'trial'; // trial | paid | request
  String _method = 'mtn_momo';
  bool _busy = false;
  List<Map<String, dynamic>>? _results;

  /// Packs on sale to private learners; null while loading.
  List<CourseBundle>? _packs;
  /// Picked packs: bundleId → planId ('' = cheapest / trial).
  final Map<String, String> _pickedPacks = {};
  /// Courses of each picked pack, loaded when it is picked.
  final Map<String, Set<String>> _packCourses = {};
  /// Course list filter by class; null = every course.
  late String? _level = LearningPath.allClasses.contains(widget.studentLevel) ? widget.studentLevel : null;

  @override
  void initState() {
    super.initState();
    widget.bundleService.adminList().then((all) {
      if (!mounted) return;
      final usable = all.where((b) => b.isActive && b.forPrivate && b.activePlans.isNotEmpty).toList();
      // The learner's own pack first.
      final lvl = widget.studentLevel;
      usable.sort((a, b) => (b.levels.contains(lvl) ? 1 : 0).compareTo(a.levels.contains(lvl) ? 1 : 0));
      setState(() => _packs = usable);
    }).catchError((_) {
      if (mounted) setState(() => _packs = const []);
    });
  }

  Set<String> get _coveredByPacks => {for (final id in _pickedPacks.keys) ...?_packCourses[id]};

  Future<void> _togglePack(CourseBundle b, bool on) async {
    if (!on) {
      setState(() => _pickedPacks.remove(b.id));
      return;
    }
    final cheapest = ([...b.activePlans]..sort((x, y) => x.price.compareTo(y.price))).first;
    setState(() => _pickedPacks[b.id] = cheapest.id ?? '');
    if (_packCourses[b.id] == null) {
      try {
        final d = await widget.bundleService.get(b.id);
        if (!mounted) return;
        setState(() {
          _packCourses[b.id] = {for (final c in d.courses) c.id};
          _picked.removeAll(_packCourses[b.id]!); // not given twice
        });
      } catch (_) {/* the server still skips them */}
    } else {
      setState(() => _picked.removeAll(_packCourses[b.id]!));
    }
  }

  CoursePlan? _packPlan(CourseBundle b) {
    final id = _pickedPacks[b.id];
    final plans = [...b.activePlans]..sort((x, y) => x.price.compareTo(y.price));
    if (plans.isEmpty) return null;
    return plans.firstWhere((p) => p.id == id, orElse: () => plans.first);
  }

  Map<String, dynamic>? _passOf(String bundleId) {
    for (final p in widget.packPasses) {
      if ('${p['bundleId']}' == bundleId) return p;
    }
    return null;
  }

  int get _count => _picked.length + _pickedPacks.length;

  @override
  void dispose() {
    _search.dispose();
    _days.dispose();
    _reference.dispose();
    _contact.dispose();
    super.dispose();
  }

  CoursePlan? _plan(Course c) {
    final plans = c.activePlans;
    if (plans.isEmpty) return null;
    final id = _planOf[c.id];
    return plans.firstWhere((p) => p.id == id, orElse: () => ([...plans]..sort((a, b) => a.price.compareTo(b.price))).first);
  }

  double get _total =>
      widget.courses.where((c) => _picked.contains(c.id)).fold(0.0, (n, c) => n + (_plan(c)?.price ?? c.price ?? 0)) +
      (_packs ?? const <CourseBundle>[]).where((b) => _pickedPacks.containsKey(b.id)).fold(0.0, (n, b) => n + (_packPlan(b)?.price ?? 0));

  String _money(num v) {
    final s = v.round().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return 'RWF $b';
  }

  Future<void> _submit() async {
    int? days;
    if (_mode == 'trial') {
      days = int.tryParse(_days.text.trim());
      if (days == null || days < 1 || days > 365) {
        _snack('The trial must last between 1 and 365 days.', error: true);
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final r = await _admin.assignCourses(
        widget.studentId,
        courseIds: [for (final c in widget.courses) if (_picked.contains(c.id)) c.id],
        mode: _mode,
        trialDays: days,
        paymentMethod: _mode == 'trial' ? null : _method,
        reference: _mode == 'paid' ? _reference.text : null,
        contactInfo: _contact.text,
        plans: _mode == 'trial'
            ? null
            : {for (final c in widget.courses) if (_picked.contains(c.id) && _plan(c)?.id != null) c.id: _plan(c)!.id!},
        bundles: {
          for (final b in _packs ?? const <CourseBundle>[])
            if (_pickedPacks.containsKey(b.id)) b.id: _mode == 'trial' ? '' : (_packPlan(b)?.id ?? ''),
        },
      );
      setState(() => _results = [for (final x in (r['results'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)]);
    } catch (e) {
      _snack(e.toString().replaceFirst('ApiException: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String m, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), backgroundColor: error ? Colors.red : null));
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return AlertDialog(
      title: Text(_results != null ? 'Courses for ${widget.studentName}' : 'Give courses to ${widget.studentName}'),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      content: SizedBox(
        width: width < 640 ? width * 0.92 : 560,
        child: _results != null ? _resultView() : _form(),
      ),
      actions: _results != null
          ? [
              FilledButton(
                onPressed: () => Navigator.pop(context, _results!.any((r) => r['ok'] == true)),
                child: const Text('Done'),
              ),
            ]
          : [
              TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppTheme.primaryGreen),
                key: const Key('assign-submit'),
                onPressed: _busy || _count == 0 ? null : _submit,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Icon(_mode == 'trial' ? Icons.timer_outlined : _mode == 'paid' ? Icons.check_circle_outline : Icons.send_outlined, size: 18),
                label: Text(switch (_mode) {
                  'trial' => 'Give trial ($_count)',
                  'paid' => 'Record paid ($_count)',
                  _ => 'Ask to pay ($_count)',
                }),
              ),
            ],
    );
  }

  Widget _form() {
    final q = _search.text.trim().toLowerCase();
    final covered = _coveredByPacks;
    final byLevel = _level == null ? widget.courses : widget.courses.where((c) => c.classLevels.map((l) => l.toUpperCase()).contains(_level)).toList();
    final shown = q.isEmpty
        ? byLevel
        : byLevel.where((c) => '${c.title} ${c.level} ${c.category?['name'] ?? ''}'.toLowerCase().contains(q)).toList();
    final secondary = AppTheme.getSecondaryTextColor(context);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // How the courses are given.
      SegmentedButton<String>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 'trial', icon: Icon(Icons.timer_outlined, size: 18), label: Text('Free trial')),
          ButtonSegment(value: 'paid', icon: Icon(Icons.payments_outlined, size: 18), label: Text('Already paid')),
          ButtonSegment(value: 'request', icon: Icon(Icons.send_outlined, size: 18), label: Text('Ask to pay')),
        ],
        selected: {_mode},
        onSelectionChanged: (v) => setState(() => _mode = v.first),
      ),
      const SizedBox(height: 8),
      Text(
        switch (_mode) {
          'trial' => 'The courses open for free for the days you choose. No payment is recorded. When the trial ends the learner must pay to continue.',
          'paid' => 'The learner paid outside the app. A payment is recorded for each course and the courses open now.',
          _ => 'A payment request is created for each course. The courses open when the payment is approved.',
        },
        style: TextStyle(fontSize: 12.5, color: secondary),
      ),
      const SizedBox(height: 10),
      if (_mode == 'trial')
        Wrap(spacing: 0, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final d in const [3, 7, 14, 30])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text('$d days'),
                selected: _days.text.trim() == '$d',
                onSelected: (_) => setState(() => _days.text = '$d'),
              ),
            ),
          const SizedBox(width: 4),
          SizedBox(
            width: 92,
            child: TextField(
              controller: _days,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Days', isDense: true, border: OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ])
      else
        Wrap(spacing: 10, runSpacing: 10, children: [
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<String>(
              initialValue: _method,
              isDense: true,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Payment method', isDense: true, border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'mtn_momo', child: Text('MTN MoMo')),
                DropdownMenuItem(value: 'airtel_money', child: Text('Airtel Money')),
                DropdownMenuItem(value: 'card', child: Text('Card / bank')),
              ],
              onChanged: (v) => setState(() => _method = v ?? 'mtn_momo'),
            ),
          ),
          if (_mode == 'paid')
            SizedBox(
              width: 190,
              child: TextField(controller: _reference, decoration: const InputDecoration(labelText: 'Reference (optional)', isDense: true, border: OutlineInputBorder())),
            ),
          SizedBox(
            width: 190,
            child: TextField(controller: _contact, decoration: const InputDecoration(labelText: 'Phone / contact', isDense: true, border: OutlineInputBorder())),
          ),
        ]),
      const SizedBox(height: 12),
      _packSection(),
      const SizedBox(height: 10),
      Text('Single courses', style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.getTextColor(context))),
      const SizedBox(height: 6),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(label: const Text('All classes'), selected: _level == null, onSelected: (_) => setState(() => _level = null)),
          ),
          for (final l in LearningPath.allClasses)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text(l == widget.studentLevel ? '$l ★' : l),
                selected: _level == l,
                onSelected: (_) => setState(() => _level = l),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _search,
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search courses', isDense: true, border: OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(
          child: Text(
            [
              if (_pickedPacks.isNotEmpty) '${_pickedPacks.length} pack${_pickedPacks.length == 1 ? '' : 's'}',
              '${_picked.length} course${_picked.length == 1 ? '' : 's'} selected',
              if (_count > 0 && _mode != 'trial') 'total ${_money(_total)}',
            ].join(' · '),
            key: const Key('assign-summary'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        if (_count > 0) TextButton(onPressed: () => setState(() { _picked.clear(); _pickedPacks.clear(); }), child: const Text('Clear')),
      ]),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: shown.isEmpty
              ? Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(_level != null && q.isEmpty ? 'No $_level courses' : 'No courses match your search')))
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final c = shown[i];
                    final has = widget.enrolled.contains(c.id);
                    final inPack = covered.contains(c.id);
                    final on = _picked.contains(c.id) || inPack;
                    final plans = c.activePlans;
                    final plan = _plan(c);
                    final choosePlan = on && _mode != 'trial' && plans.length > 1;
                    return Column(mainAxisSize: MainAxisSize.min, children: [
                      CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: on,
                        onChanged: inPack ? null : (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
                        title: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          inPack ? 'in the pack you picked' : [
                            plans.length > 1 && !choosePlan ? 'from ${_money(c.price ?? 0)} · ${plans.length} options' : _money(plan?.price ?? c.price ?? 0),
                            if (plan != null && !choosePlan && plans.length == 1) plan.period,
                            if (has) 'already enrolled',
                          ].join(' · '),
                          style: TextStyle(fontSize: 12, color: has ? Colors.orange.shade800 : secondary),
                        ),
                      ),
                      if (choosePlan)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(56, 0, 8, 8),
                          child: Wrap(spacing: 6, runSpacing: 6, children: [
                            for (final p in plans)
                              ChoiceChip(
                                label: Text('${p.label} · ${_money(p.price)}'),
                                selected: plan?.id == p.id,
                                onSelected: (_) => setState(() => _planOf[c.id] = p.id ?? ''),
                              ),
                          ]),
                        ),
                    ]);
                  },
                ),
        ),
      ),
      const SizedBox(height: 8),
    ]);
  }

  Widget _packSection() {
    final text = AppTheme.getTextColor(context);
    final muted = AppTheme.getSecondaryTextColor(context);
    final packs = _packs;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('Course packs', style: TextStyle(fontWeight: FontWeight.w700, color: text)),
        Text('· all courses of a level + Virtual Lab', style: TextStyle(fontSize: 12, color: muted)),
      ]),
      const SizedBox(height: 6),
      if (packs == null)
        const Padding(padding: EdgeInsets.all(8), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
      else if (packs.isEmpty)
        Text('No course packs on sale.', style: TextStyle(fontSize: 12.5, color: muted))
      else
        for (final b in packs) _packTile(b),
    ]);
  }

  Widget _packTile(CourseBundle b) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final on = _pickedPacks.containsKey(b.id);
    final suggested = widget.studentLevel != null && b.levels.contains(widget.studentLevel);
    final pass = _passOf(b.id);
    final active = pass?['active'] == true;
    final ends = pass?['endsAt'] != null ? DateTime.tryParse('${pass!['endsAt']}')?.toLocal() : null;
    final plans = [...b.activePlans]..sort((x, y) => x.price.compareTo(y.price));
    final plan = _packPlan(b);
    final lvl = suggested ? widget.studentLevel : null;
    final count = lvl != null && b.levelCounts[lvl] != null
        ? '${b.levelCounts[lvl]} $lvl courses · ${b.courseCount ?? 0} in all'
        : '${b.courseCount ?? 0} courses';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: on ? AppTheme.primaryGreen : AppTheme.getBorderColor(context), width: on ? 1.6 : 1),
        color: on ? AppTheme.primaryGreen.withValues(alpha: 0.06) : null,
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CheckboxListTile(
          key: Key('assign-pack-${b.id}'),
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: on,
          onChanged: (v) => _togglePack(b, v == true),
          title: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(b.title, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (suggested)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
                child: Text('Suggested · ${widget.studentLevel}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.deepOrange)),
              ),
          ]),
          subtitle: Text(
            [
              count,
              'Virtual Lab',
              if (active) ends == null ? 'has it for life' : 'has it until ${shortDate(ends)} (time is added after)',
              if (!on) plans.map((p) => '${p.label} ${_money(p.price)}').join(' / '),
            ].join(' · '),
            style: TextStyle(fontSize: 12, color: active ? Colors.green.shade700 : muted),
          ),
        ),
        if (on && _mode != 'trial')
          Padding(
            padding: const EdgeInsets.fromLTRB(56, 0, 8, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final p in plans)
                  ChoiceChip(
                    key: Key('assign-pack-plan-${p.id ?? p.label}'),
                    label: Text('${p.label} · ${_money(p.price)} · ${p.period}'),
                    selected: plan?.id == p.id,
                    onSelected: (_) => setState(() => _pickedPacks[b.id] = p.id ?? ''),
                  ),
              ]),
            ),
          ),
        if (on && _mode == 'trial')
          Padding(
            padding: const EdgeInsets.fromLTRB(56, 0, 8, 8),
            child: Text('Every course of the pack opens free for the trial days.', style: TextStyle(fontSize: 12, color: muted)),
          ),
      ]),
    );
  }

  Widget _resultView() {
    final ok = _results!.where((r) => r['ok'] == true).length;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('$ok of ${_results!.length} done', style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      Flexible(
        child: ListView(shrinkWrap: true, children: [
          for (final r in _results!)
            ListTile(
              dense: true,
              leading: Icon(
                r['bundleId'] != null ? Icons.inventory_2_rounded : (r['ok'] == true ? Icons.check_circle : Icons.info_outline),
                color: r['ok'] == true ? Colors.green : Colors.orange,
              ),
              title: Text('${r['title'] ?? r['courseId']}'),
              subtitle: Text('${r['message'] ?? ''}'),
            ),
        ]),
      ),
      const SizedBox(height: 8),
    ]);
  }
}
