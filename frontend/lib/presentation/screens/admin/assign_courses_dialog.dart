import 'package:flutter/material.dart';

import '../../../config/app_theme.dart';
import '../../../models/course.dart';
import '../../../services/admin_service.dart';

/// Give one learner several courses at once (admin, private students).
///
///   Free trial   — open for N days, no payment recorded
///   Already paid — paid outside the app: a payment is recorded and the course opens
///   Ask to pay   — a payment request; the course opens when it is approved
///
/// Returns true when at least one course was given.
Future<bool?> showAssignCoursesDialog(
  BuildContext context, {
  required String studentId,
  required String studentName,
  String? studentPhone,
  required List<Course> courses,
  Set<String> enrolledCourseIds = const {},
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => _AssignCoursesDialog(
      studentId: studentId,
      studentName: studentName,
      studentPhone: studentPhone,
      courses: courses,
      enrolled: enrolledCourseIds,
    ),
  );
}

class _AssignCoursesDialog extends StatefulWidget {
  const _AssignCoursesDialog({required this.studentId, required this.studentName, this.studentPhone, required this.courses, required this.enrolled});
  final String studentId;
  final String studentName;
  final String? studentPhone;
  final List<Course> courses;
  final Set<String> enrolled;

  @override
  State<_AssignCoursesDialog> createState() => _AssignCoursesDialogState();
}

class _AssignCoursesDialogState extends State<_AssignCoursesDialog> {
  final _admin = AdminService();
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

  double get _total => widget.courses.where((c) => _picked.contains(c.id)).fold(0.0, (n, c) => n + (_plan(c)?.price ?? c.price ?? 0));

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
                onPressed: _busy || _picked.isEmpty ? null : _submit,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Icon(_mode == 'trial' ? Icons.timer_outlined : _mode == 'paid' ? Icons.check_circle_outline : Icons.send_outlined, size: 18),
                label: Text(switch (_mode) {
                  'trial' => 'Give trial (${_picked.length})',
                  'paid' => 'Record paid (${_picked.length})',
                  _ => 'Ask to pay (${_picked.length})',
                }),
              ),
            ],
    );
  }

  Widget _form() {
    final q = _search.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? widget.courses
        : widget.courses.where((c) => '${c.title} ${c.level} ${c.category?['name'] ?? ''}'.toLowerCase().contains(q)).toList();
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
        Row(children: [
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
      TextField(
        controller: _search,
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search courses', isDense: true, border: OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: Text('${_picked.length} selected${_picked.isEmpty || _mode == 'trial' ? '' : ' · ${_money(_total)}'}', style: const TextStyle(fontWeight: FontWeight.w600))),
        if (_picked.isNotEmpty) TextButton(onPressed: () => setState(_picked.clear), child: const Text('Clear')),
      ]),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: shown.isEmpty
              ? const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No courses match your search')))
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final c = shown[i];
                    final has = widget.enrolled.contains(c.id);
                    final on = _picked.contains(c.id);
                    final plans = c.activePlans;
                    final plan = _plan(c);
                    final choosePlan = on && _mode != 'trial' && plans.length > 1;
                    return Column(mainAxisSize: MainAxisSize.min, children: [
                      CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: on,
                        onChanged: (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
                        title: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [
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
              leading: Icon(r['ok'] == true ? Icons.check_circle : Icons.info_outline, color: r['ok'] == true ? Colors.green : Colors.orange),
              title: Text('${r['title'] ?? r['courseId']}'),
              subtitle: Text('${r['message'] ?? ''}'),
            ),
        ]),
      ),
      const SizedBox(height: 8),
    ]);
  }
}
