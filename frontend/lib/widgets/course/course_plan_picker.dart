import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../models/course.dart';

String _rwf(num v) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return 'RWF $b';
}

/// Price per day of a plan, to show which option is the best value.
double? _perDay(CoursePlan p) {
  final v = p.durationValue;
  if (v == null) return null;
  final days = switch (p.durationUnit) {
    'weeks' => v * 7,
    'months' => v * 30,
    'years' => v * 365,
    _ => v,
  };
  return days > 0 ? p.price / days : null;
}

/// The learner chooses how to pay for [course] (weekly, monthly, term…).
/// [renewing]: they already have access with an end date; the period is added to it.
/// Returns the chosen plan, or null when cancelled.
Future<CoursePlan?> showCoursePlanPicker(BuildContext context, Course course, {DateTime? currentEnd}) =>
    showPlanPicker(context, title: course.title, plans: course.activePlans, currentEnd: currentEnd);

/// Same picker for anything sold with payment options (a course, a course pack).
Future<CoursePlan?> showPlanPicker(BuildContext context, {required String title, required List<CoursePlan> plans, DateTime? currentEnd}) {
  final sorted = [...plans]..sort((a, b) => a.price.compareTo(b.price));
  return showModalBottomSheet<CoursePlan>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _PlanSheet(title: title, plans: sorted, currentEnd: currentEnd),
  );
}

class _PlanSheet extends StatefulWidget {
  const _PlanSheet({required this.title, required this.plans, this.currentEnd});
  final String title;
  final List<CoursePlan> plans;
  final DateTime? currentEnd;

  @override
  State<_PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<_PlanSheet> {
  late CoursePlan _chosen = widget.plans.first;

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final renewing = widget.currentEnd != null && widget.currentEnd!.isAfter(DateTime.now());
    // Best value: the lowest price per day among plans with an end.
    final perDay = {for (final p in widget.plans) p: _perDay(p)};
    final timed = perDay.values.whereType<double>().toList();
    final best = timed.length > 1 ? timed.reduce((a, b) => a < b ? a : b) : null;
    String d(DateTime x) => '${x.day}/${x.month}/${x.year}';

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(renewing ? 'Extend your access' : 'Choose how you pay', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              renewing
                  ? 'Your access ends on ${d(widget.currentEnd!)}. The time you choose is added after that date.'
                  : widget.title,
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 14),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final p in widget.plans)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _option(p, selected: identical(p, _chosen), best: best != null && perDay[p] == best),
                  ),
              ]),
            ),
            const SizedBox(height: 6),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: AppTheme.primaryGreen),
              onPressed: () => Navigator.pop(context, _chosen),
              child: Text('Pay ${_rwf(_chosen.price)} · ${_chosen.label}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _option(CoursePlan p, {required bool selected, required bool best}) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final color = selected ? AppTheme.primaryGreen : AppTheme.getBorderColor(context);
    final perDay = _perDay(p);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => _chosen = p),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color, width: selected ? 2 : 1),
          color: selected ? AppTheme.primaryGreen.withValues(alpha: 0.06) : null,
        ),
        child: Row(children: [
          Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? AppTheme.primaryGreen : muted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(p.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                if (best)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
                    child: const Text('Best value', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.deepOrange)),
                  ),
              ]),
              const SizedBox(height: 2),
              Text(
                p.isLifetime ? 'Access with no end date' : 'Access for ${p.period}${perDay != null ? ' · about ${_rwf(perDay)} a day' : ''}',
                style: TextStyle(fontSize: 12.5, color: muted),
              ),
            ]),
          ),
          Text(_rwf(p.price), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        ]),
      ),
    );
  }
}
