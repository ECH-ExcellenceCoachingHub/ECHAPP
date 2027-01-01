import 'dart:async';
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

/// The best-value option: the pack option that costs least per day (the term), else the first.
PlanOption? defaultOption(List<PlanOption> options) {
  if (options.isEmpty) return null;
  final packs = options.where((o) => o.isPack && o.perDay != null).toList();
  if (packs.isEmpty) return options.first;
  packs.sort((a, b) => a.perDay!.compareTo(b.perDay!));
  return packs.first;
}

/// Selected when the chooser opens: what the learner tapped. From a course,
/// that course; from a pack banner, the best-value pack option.
PlanOption? startOption(List<PlanOption> options) {
  if (options.isEmpty) return null;
  final course = options.where((o) => !o.isPack);
  return course.isNotEmpty ? course.first : defaultOption(options);
}

class PlanPurchase {
  const PlanPurchase({required this.paid, required this.pack});
  final bool paid;
  /// The learner bought the pack (all its courses), not only this course.
  final bool pack;
}

/// When an option's access would end: after the current access when it is still running.
DateTime? optionEnds(PlanOption o, {DateTime? courseEnd}) {
  final pass = o.pack?.myPass;
  final from = o.isPack ? (pass != null && pass.active ? pass.endsAt : null) : courseEnd;
  return planEnds(o.plan, from: from);
}

/// Lets the learner choose how to pay for [course] and/or [pack] on one
/// screen, then takes the payment. Null when they closed it without paying.
/// [currentEnd]: they already have the course until then; the time is added after.
/// [level]: the class the pack is shown for (default: the learner's class).
Future<PlanPurchase?> chooseAndPayPlan(BuildContext context, WidgetRef ref, {Course? course, CourseBundle? pack, DateTime? currentEnd, String? level}) async {
  final options = planOptions(course: course, pack: pack);
  if (options.isEmpty) return null;
  final user = ref.read(authProvider).user;
  final focus = level ?? user?.classLevel ?? (course?.classLevels.isNotEmpty == true ? course!.classLevels.first : null);
  final chosen = await showModalBottomSheet<PlanOption>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppTheme.getCardColor(context),
    builder: (_) => PlanChooserSheet(options: options, course: course, pack: pack, currentEnd: currentEnd, level: focus),
  );
  if (chosen == null || !context.mounted) return null;
  return payPlanOption(context, ref, chosen, currentEnd: currentEnd, level: focus);
}

/// Takes the payment for one option (checkout sheet, with its confirmation step).
Future<PlanPurchase?> payPlanOption(BuildContext context, WidgetRef ref, PlanOption chosen, {DateTime? currentEnd, String? level}) async {
  final user = ref.read(authProvider).user;
  final focus = level ?? user?.classLevel;
  final p = chosen.plan;
  final ends = optionEnds(chosen, courseEnd: currentEnd);
  final period = capFirst(planPeriodText(context, p));
  final access = ends == null ? period : '$period · ${tr(context, 'until', 'kugeza')} ${shortDate(ends)}';
  final result = await showCheckoutSheet(
    context,
    item: chosen.isPack ? CheckoutItem.bundle(chosen.pack!.id, planId: p.id) : CheckoutItem.course(chosen.course!.id, planId: p.id),
    title: chosen.isPack ? PackWording.headline(context, chosen.pack!, focus) : chosen.course!.title,
    subtitle: chosen.isPack ? '${PackWording.countLine(context, chosen.pack!, focus)} · ${tr(context, 'Virtual Lab included', 'Virtual Lab irimo')}' : null,
    accessText: access,
    amount: p.price,
    defaultPhone: user?.phone,
    defaultEmail: user?.email,
  );
  // The number they paid with is now their profile phone, if they had none.
  if (user != null && (user.phone?.trim().isEmpty ?? true)) {
    unawaited(ref.read(authProvider.notifier).refreshPhoneAfterPayment());
  }
  return PlanPurchase(paid: result?.isPaid == true, pack: chosen.isPack);
}

/// What every pack gives, with the Virtual Lab marked: 🎥 Videos · 📝 Notes · 📄 Past papers · 🧪 Virtual Lab.
class PackIncludes extends StatelessWidget {
  const PackIncludes({super.key, this.color, this.dense = false});
  final Color? color;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.getSecondaryTextColor(context);
    final size = dense ? 11.5 : 12.5;
    Widget item(IconData icon, String text, {bool lab = false}) => Container(
          padding: lab ? const EdgeInsets.symmetric(horizontal: 7, vertical: 2) : EdgeInsets.zero,
          decoration: lab ? BoxDecoration(color: const Color(0xFF7C3AED).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)) : null,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: size + 3, color: lab ? const Color(0xFF8B5CF6) : c),
            const SizedBox(width: 4),
            Flexible(child: Text(text, style: TextStyle(fontSize: size, color: lab ? const Color(0xFF8B5CF6) : c, fontWeight: lab ? FontWeight.w700 : FontWeight.w500))),
          ]),
        );
    return Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      item(Icons.play_circle_outline_rounded, tr(context, 'Video lessons', 'Amasomo ya video')),
      item(Icons.notes_rounded, tr(context, 'Notes', 'Notes')),
      item(Icons.description_outlined, tr(context, 'Past papers', 'Ibizamini byashize')),
      item(Icons.science_rounded, 'Virtual Lab', lab: true),
    ]);
  }
}

/// "Every pack includes: 🎥 Video lessons · 📝 Notes · 📄 Past papers · 🧪 Virtual Lab", shown once under the pack options.
class PackIncludesLine extends StatelessWidget {
  const PackIncludesLine({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr(context, 'The pack includes:', 'Ipaki irimo:'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.getSecondaryTextColor(context))),
          const SizedBox(height: 6),
          const PackIncludes(dense: true),
        ]),
      );
}

class PlanChooserSheet extends StatefulWidget {
  const PlanChooserSheet({super.key, required this.options, this.course, this.pack, this.currentEnd, this.level});
  final List<PlanOption> options;
  final Course? course;
  final CourseBundle? pack;
  final DateTime? currentEnd;
  /// The class the pack is shown for ("All P6 courses").
  final String? level;

  @override
  State<PlanChooserSheet> createState() => _PlanChooserSheetState();
}

class _PlanChooserSheetState extends State<PlanChooserSheet> {
  late PlanOption _chosen = startOption(widget.options)!;
  bool _showCourses = false;
  Future<CourseBundle>? _packDetail;

  String get _focus => (widget.pack == null ? null : PackWording.focus(widget.pack!, widget.level)) ?? '';

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final text = AppTheme.getTextColor(context);
    final pack = widget.pack;
    final best = widget.options.length > 1 ? defaultOption(widget.options) : null;
    final pass = pack?.myPass;
    final courseEnd = widget.currentEnd != null && widget.currentEnd!.isAfter(DateTime.now()) ? widget.currentEnd : null;
    final courseOptions = widget.options.where((o) => !o.isPack).toList();
    final packOptions = widget.options.where((o) => o.isPack).toList();

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9, maxWidth: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr(context, 'Choose how you want to learn', 'Hitamo uko ushaka kwiga'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: text)),
            if (courseEnd != null && !_chosen.isPack)
              _note(tr(context, 'You have this course until ${shortDate(courseEnd)}. The time you buy is added after that date.',
                  'Ufite iri somo kugeza ${shortDate(courseEnd)}. Igihe ugura cyongerwa nyuma y\'iyo tariki.')),
            if (pass != null && pass.active && pass.endsAt != null && _chosen.isPack)
              _note(tr(context, 'Your pack is open until ${shortDate(pass.endsAt!)}. The time you buy is added after that date.',
                  'Ipaki yawe irafunguye kugeza ${shortDate(pass.endsAt!)}. Igihe ugura cyongerwa nyuma y\'iyo tariki.')),
            const SizedBox(height: 12),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                if (courseOptions.isNotEmpty && packOptions.isNotEmpty) _section(tr(context, 'The course you chose', 'Isomo wahisemo')),
                for (final o in courseOptions) ...[
                  _option(o, selected: identical(o, _chosen), best: identical(o, best)),
                  const SizedBox(height: 10),
                ],
                if (packOptions.isNotEmpty && courseOptions.isNotEmpty)
                  _section(_focus.isEmpty ? tr(context, 'Save more with the pack', 'Zigama ukoresheje ipaki') : tr(context, 'Save more: all $_focus courses', 'Zigama: amasomo yose ya $_focus'), top: 6),
                for (final o in packOptions) ...[
                  _option(o, selected: identical(o, _chosen), best: identical(o, best)),
                  const SizedBox(height: 10),
                ],
                if (packOptions.isNotEmpty) const PackIncludesLine(),
                if (pack != null) _packCourses(pack),
              ]),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('plan-continue'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), backgroundColor: AppTheme.primaryGreen, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              onPressed: () => Navigator.pop(context, _chosen),
              child: Text('${tr(context, 'Continue', 'Komeza')} · ${rwf(_chosen.plan.price)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 6),
            Text(tr(context, 'You will check everything before you pay. MTN MoMo, Airtel Money or card.', 'Urabanza urebe byose mbere yo kwishyura. MTN MoMo, Airtel Money cyangwa ikarita.'),
                textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }

  Widget _section(String s, {double top = 0}) => Padding(
        padding: EdgeInsets.only(top: top, bottom: 8, left: 2),
        child: Text(s.toUpperCase(), style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w800, color: AppTheme.getSecondaryTextColor(context))),
      );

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

  Widget _option(PlanOption o, {required bool selected, required bool best}) => PlanOptionTile(
        option: o,
        selected: selected,
        best: best,
        level: widget.level,
        currentEnd: widget.currentEnd,
        onTap: () => setState(() => _chosen = o),
      );

  Widget _packCourses(CourseBundle pack) {
    final muted = AppTheme.getSecondaryTextColor(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: AppTheme.primaryGreen, padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(48, 44)),
        onPressed: () => setState(() {
          _showCourses = !_showCourses;
          _packDetail ??= BundleService().get(pack.id);
        }),
        icon: Icon(_showCourses ? Icons.expand_less : Icons.expand_more),
        label: Text(_showCourses ? tr(context, 'Hide the courses', 'Hisha amasomo') : tr(context, 'See the courses in the pack', 'Reba amasomo ari mu ipaki')),
      ),
      if (_showCourses)
        FutureBuilder<CourseBundle>(
          future: _packDetail,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))));
            }
            final courses = snap.data?.courses ?? const <BundleCourse>[];
            if (courses.isEmpty) return Padding(padding: const EdgeInsets.all(8), child: Text(tr(context, 'Could not load the list.', 'Urutonde ntirwabonetse.'), style: TextStyle(color: muted)));
            // The learner's class first, then the revision classes.
            final groups = <String, List<BundleCourse>>{};
            final order = [if (_focus.isNotEmpty) _focus, ...pack.levels.where((l) => l != _focus)];
            for (final c in courses) {
              final key = order.firstWhere((l) => c.levels.map((x) => x.toUpperCase()).contains(l), orElse: () => '');
              groups.putIfAbsent(key, () => []).add(c);
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final l in [...order, ''])
                  if (groups[l]?.isNotEmpty == true) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 2),
                      child: Text(
                        l.isEmpty ? tr(context, 'Also included', 'Ibindi birimo') : (l == _focus ? l : '$l · ${tr(context, 'for revision', 'yo gusubiramo')}'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                      ),
                    ),
                    for (final c in groups[l]!)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(children: [
                          const Icon(Icons.check_circle, size: 16, color: AppTheme.primaryGreen),
                          const SizedBox(width: 8),
                          Expanded(child: Text(c.title, style: const TextStyle(fontSize: 13.5))),
                        ]),
                      ),
                  ],
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    const Icon(Icons.science_rounded, size: 16, color: Color(0xFF8B5CF6)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tr(context, 'Virtual Lab: science experiments in 3D', 'Virtual Lab: igerageza rya siyansi muri 3D'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                  ]),
                ),
              ]),
            );
          },
        ),
    ]);
  }
}

/// One way to pay, as a selectable card: what it opens, for how long, until
/// when, and the price. Used by the plan chooser and the course page.
class PlanOptionTile extends StatelessWidget {
  const PlanOptionTile({super.key, required this.option, required this.selected, this.best = false, this.level, this.currentEnd, required this.onTap});
  final PlanOption option;
  final bool selected;
  final bool best;
  final String? level;
  final DateTime? currentEnd;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final o = option;
    final muted = AppTheme.getSecondaryTextColor(context);
    final text = AppTheme.getTextColor(context);
    final p = o.plan;
    final period = planPeriodText(context, p);
    final ends = optionEnds(o, courseEnd: currentEnd);
    final String title;
    final String sub;
    if (o.isPack) {
      title = PackWording.headline(context, o.pack!, level);
      sub = PackWording.countLine(context, o.pack!, level);
    } else {
      title = tr(context, 'Only this course', 'Iri somo gusa');
      sub = o.course!.title;
    }
    // "1 month · until 1/2/2027": how long, and the day it ends.
    final when = [capFirst(period), if (ends != null) tr(context, 'until ${shortDate(ends)}', 'kugeza ${shortDate(ends)}')].join(' · ');
    final perMonth = o.perMonth;
    final border = selected ? AppTheme.primaryGreen : AppTheme.getBorderColor(context);
    return Semantics(
      selected: selected,
      button: true,
      label: '$title · $when, ${rwf(p.price)}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('plan-option-${o.isPack ? 'pack' : 'course'}-${p.id ?? p.label}'),
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            constraints: const BoxConstraints(minHeight: 64),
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
                        child: Text(tr(context, 'Best value', 'Bihendutse kurusha'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.deepOrange)),
                      ),
                  ]),
                  const SizedBox(height: 3),
                  Text(when, style: TextStyle(fontSize: 13.5, color: text, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: muted)),
                  if (perMonth != null) ...[
                    const SizedBox(height: 2),
                    Text('= ${rwf(perMonth)} ${tr(context, '/ month', 'ku kwezi')}', style: const TextStyle(fontSize: 12.5, color: AppTheme.primaryGreen, fontWeight: FontWeight.w600)),
                  ],
                ]),
              ),
              const SizedBox(width: 8),
              Text(rwf(p.price), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: text)),
            ]),
          ),
        ),
      ),
    );
  }

}
