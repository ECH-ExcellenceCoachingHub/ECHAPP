import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_theme.dart';
import '../../models/course.dart';
import '../../models/course_bundle.dart';
import '../../presentation/providers/auth_provider.dart';
import '../../services/api/bundle_service.dart';
import '../../services/api/checkout_service.dart';
import '../../utils/learning_path.dart';
import '../payments/checkout_sheet.dart';

/// One way to pay, as shown in the plan chooser.
class PlanOption {
  const PlanOption({required this.plan, this.course, this.pack});
  final CoursePlan plan;
  final Course? course;
  final CourseBundle? pack;
  bool get isPack => pack != null;

  double? get perMonth {
    final m = planMonths(plan);
    return m != null && m > 1.5 ? plan.price / m : null;
  }

  double? get perDay {
    final m = planMonths(plan);
    return m != null && m > 0 ? plan.price / (m * 30) : null;
  }
}

/// The options in a fixed order: this course first, then the pack by price.
List<PlanOption> planOptions({Course? course, CourseBundle? pack}) {
  final out = <PlanOption>[];
  if (course != null) {
    final plans = course.activePlans..sort((a, b) => a.price.compareTo(b.price));
    if (plans.isNotEmpty) {
      out.addAll(plans.map((p) => PlanOption(plan: p, course: course)));
    } else if ((course.price ?? 0) > 0) {
      // Older courses without payment options: one price.
      out.add(PlanOption(plan: CoursePlan(label: 'Course access', price: course.price!, durationValue: course.accessDurationDays, durationUnit: 'days'), course: course));
    }
  }
  if (pack != null) {
    final plans = pack.activePlans..sort((a, b) => a.price.compareTo(b.price));
    out.addAll(plans.map((p) => PlanOption(plan: p, pack: pack)));
  }
  return out;
}

/// Preselected: the pack option that costs least per day (the term), else the first.
PlanOption? defaultOption(List<PlanOption> options) {
  if (options.isEmpty) return null;
  final packs = options.where((o) => o.isPack && o.perDay != null).toList();
  if (packs.isEmpty) return options.first;
  packs.sort((a, b) => a.perDay!.compareTo(b.perDay!));
  return packs.first;
}

class PlanPurchase {
  const PlanPurchase({required this.paid, required this.pack});
  final bool paid;
  /// The learner bought the pack (all its courses), not only this course.
  final bool pack;
}

/// Lets the learner choose how to pay for [course] and/or [pack] on one
/// screen, then takes the payment. Null when they closed it without paying.
/// [currentEnd]: they already have access until then; the time is added after.
Future<PlanPurchase?> chooseAndPayPlan(BuildContext context, WidgetRef ref, {Course? course, CourseBundle? pack, DateTime? currentEnd}) async {
  final options = planOptions(course: course, pack: pack);
  if (options.isEmpty) return null;
  final chosen = await showModalBottomSheet<PlanOption>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppTheme.getCardColor(context),
    builder: (_) => PlanChooserSheet(options: options, course: course, pack: pack, currentEnd: currentEnd),
  );
  if (chosen == null || !context.mounted) return null;
  final user = ref.read(authProvider).user;
  final p = chosen.plan;
  final result = await showCheckoutSheet(
    context,
    item: chosen.isPack ? CheckoutItem.bundle(chosen.pack!.id, planId: p.id) : CheckoutItem.course(chosen.course!.id, planId: p.id),
    title: chosen.isPack ? chosen.pack!.title : chosen.course!.title,
    subtitle: chosen.isPack
        ? '${chosen.pack!.courseCount ?? 0} courses · ${planPeriod(p)}'
        : '${p.label} · ${p.isLifetime ? 'lifetime access' : 'access for ${p.period}'}',
    amount: p.price,
    defaultPhone: user?.phone,
    defaultEmail: user?.email,
  );
  return PlanPurchase(paid: result?.isPaid == true, pack: chosen.isPack);
}

class PlanChooserSheet extends StatefulWidget {
  const PlanChooserSheet({super.key, required this.options, this.course, this.pack, this.currentEnd});
  final List<PlanOption> options;
  final Course? course;
  final CourseBundle? pack;
  final DateTime? currentEnd;

  @override
  State<PlanChooserSheet> createState() => _PlanChooserSheetState();
}

class _PlanChooserSheetState extends State<PlanChooserSheet> {
  late PlanOption _chosen = defaultOption(widget.options)!;
  bool _showCourses = false;
  Future<CourseBundle>? _packDetail;

  String _d(DateTime x) => '${x.day}/${x.month}/${x.year}';

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final text = AppTheme.getTextColor(context);
    final pack = widget.pack;
    final level = pack == null ? '' : _packName(pack);
    final best = widget.options.length > 1 ? defaultOption(widget.options) : null;
    final pass = pack?.myPass;
    final courseEnd = widget.currentEnd != null && widget.currentEnd!.isAfter(DateTime.now()) ? widget.currentEnd : null;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9, maxWidth: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Choose how you want to learn', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: text)),
            if (level.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(level, style: TextStyle(color: muted, fontSize: 13)),
            ],
            if (courseEnd != null && !_chosen.isPack) _note('You have this course until ${_d(courseEnd)}. The time you buy is added after that date.'),
            if (pass != null && pass.active && pass.endsAt != null && _chosen.isPack) _note('Your pack is open until ${_d(pass.endsAt!)}. The time you buy is added after that date.'),
            const SizedBox(height: 12),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final o in widget.options) ...[
                  _option(o, selected: identical(o, _chosen), best: identical(o, best)),
                  const SizedBox(height: 10),
                ],
                if (pack != null) _packCourses(pack),
              ]),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('plan-continue'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), backgroundColor: AppTheme.primaryGreen, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              onPressed: () => Navigator.pop(context, _chosen),
              child: Text('Continue to payment · ${rwf(_chosen.plan.price)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 6),
            Text('Pay with MTN MoMo, Airtel Money or card.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }

  String _packName(CourseBundle p) {
    final l = p.levels.isEmpty ? null : p.levels.first;
    if (l != null && LearningPath.bandName(l).isNotEmpty) return '${LearningPath.bandName(l)} · ${LearningPath.bandRange(l)}';
    return p.title;
  }

  Widget _note(String s) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AppTheme.primaryGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          const Icon(Icons.update, size: 18, color: AppTheme.primaryGreen),
          const SizedBox(width: 8),
          Expanded(child: Text(s, style: const TextStyle(fontSize: 12.5, height: 1.3))),
        ]),
      );

  Widget _option(PlanOption o, {required bool selected, required bool best}) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final text = AppTheme.getTextColor(context);
    final p = o.plan;
    final String title;
    final String sub;
    if (o.isPack) {
      final l = o.pack!.levels.isEmpty ? null : o.pack!.levels.first;
      title = l != null && LearningPath.bandName(l).isNotEmpty ? 'All ${LearningPath.bandName(l)} courses (${LearningPath.bandRange(l)})' : o.pack!.title;
      sub = '${o.pack!.courseCount ?? 0} courses · ${planPeriod(p)}';
    } else {
      title = 'This course only';
      sub = '${o.course!.title} · ${planPeriod(p)}';
    }
    final perMonth = o.perMonth;
    final border = selected ? AppTheme.primaryGreen : AppTheme.getBorderColor(context);
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _chosen = o),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: selected ? 2 : 1),
            color: selected ? AppTheme.primaryGreen.withValues(alpha: 0.07) : null,
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? AppTheme.primaryGreen : muted),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5, color: text)),
                  if (best)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
                      child: const Text('Best value', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.deepOrange)),
                    ),
                ]),
                const SizedBox(height: 3),
                Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: muted)),
                if (perMonth != null) ...[
                  const SizedBox(height: 2),
                  Text('= ${rwf(perMonth)} / month', style: const TextStyle(fontSize: 12.5, color: AppTheme.primaryGreen, fontWeight: FontWeight.w600)),
                ],
              ]),
            ),
            const SizedBox(width: 8),
            Text(rwf(p.price), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: text)),
          ]),
        ),
      ),
    );
  }

  Widget _packCourses(CourseBundle pack) {
    final muted = AppTheme.getSecondaryTextColor(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: AppTheme.primaryGreen, padding: const EdgeInsets.symmetric(horizontal: 4)),
        onPressed: () => setState(() {
          _showCourses = !_showCourses;
          _packDetail ??= BundleService().get(pack.id);
        }),
        icon: Icon(_showCourses ? Icons.expand_less : Icons.expand_more),
        label: Text(_showCourses ? 'Hide the courses' : 'See the ${pack.courseCount ?? ''} courses included'.replaceAll('  ', ' ')),
      ),
      if (_showCourses)
        FutureBuilder<CourseBundle>(
          future: _packDetail,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))));
            }
            final courses = snap.data?.courses ?? const <BundleCourse>[];
            if (courses.isEmpty) return Padding(padding: const EdgeInsets.all(8), child: Text('Could not load the list.', style: TextStyle(color: muted)));
            return Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final c in courses)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      const Icon(Icons.check_circle, size: 16, color: AppTheme.primaryGreen),
                      const SizedBox(width: 8),
                      Expanded(child: Text(c.title, style: const TextStyle(fontSize: 13.5))),
                    ]),
                  ),
              ]),
            );
          },
        ),
    ]);
  }
}
