import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/app_theme.dart';
import '../../../models/course_bundle.dart';
import '../../../services/api/bundle_service.dart';
import '../../../services/api/checkout_service.dart';
import '../../../widgets/course/course_plan_picker.dart';
import '../../../widgets/payments/checkout_sheet.dart';
import '../../providers/auth_provider.dart';
import '../../providers/enrollment_provider.dart';

/// Packs on sale to private learners (null) or the packs holding one course.
final courseBundlesProvider = FutureProvider.autoDispose.family<List<CourseBundle>, String?>((ref, courseId) async {
  final user = ref.watch(authProvider).user;
  // School students get their courses from the school.
  if (user?.isSchoolStudent == true) return const [];
  return BundleService().list(courseId: courseId);
});

final _bundleProvider = FutureProvider.autoDispose.family<CourseBundle, String>((ref, id) => BundleService().get(id));

String rwf(num v) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return 'RWF $b';
}

String _date(DateTime d) => '${d.day}/${d.month}/${d.year}';

String levelsLabel(List<String> levels) {
  if (levels.isEmpty) return '';
  for (final g in LevelGroup.all) {
    if (levels.length == g.levels.length && g.levels.every(levels.contains)) return '${g.label} (${g.levels.first}–${g.levels.last})';
  }
  return levels.join(', ');
}

void openBundle(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => BundleDetailScreen(bundleId: id)));

/// "Course packs" strip for the courses page: hidden when there are none.
class CourseBundlesStrip extends ConsumerWidget {
  const CourseBundlesStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packs = ref.watch(courseBundlesProvider(null)).valueOrNull ?? const [];
    if (packs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.inventory_2_outlined, color: AppTheme.primaryGreen, size: 20),
          const SizedBox(width: 6),
          Text('Course packs', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppTheme.getTextColor(context))),
          const SizedBox(width: 8),
          Flexible(child: Text('Many courses, one price', overflow: TextOverflow.ellipsis, style: TextStyle(color: AppTheme.getSecondaryTextColor(context), fontSize: 12.5))),
        ]),
        const SizedBox(height: 10),
        SizedBox(
          height: 128,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: packs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, i) => SizedBox(width: 250, child: BundleCard(bundle: packs[i])),
          ),
        ),
      ]),
    );
  }
}

class BundleCard extends StatelessWidget {
  const BundleCard({super.key, required this.bundle, this.compact = false});
  final CourseBundle bundle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final b = bundle;
    final muted = AppTheme.getSecondaryTextColor(context);
    final pass = b.myPass;
    return Material(
      color: AppTheme.primaryGreen.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => openBundle(context, b.id),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.35))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(b.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: AppTheme.getTextColor(context))),
            const SizedBox(height: 4),
            Text(
              [if (b.levels.isNotEmpty) levelsLabel(b.levels), '${b.courseCount ?? 0} courses'].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 12.5),
            ),
            if (!compact) const Spacer() else const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: pass != null && pass.active
                    ? Text(pass.endsAt == null ? 'Yours for life' : 'Yours until ${_date(pass.endsAt!)}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primaryGreen))
                    : Text('From ${rwf(b.price)}', style: TextStyle(fontWeight: FontWeight.w800, color: AppTheme.getTextColor(context))),
              ),
              const Icon(Icons.chevron_right, color: AppTheme.primaryGreen),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// On a course page: the packs that include this course ("save with a pack").
class CourseInBundlesCard extends ConsumerWidget {
  const CourseInBundlesCard({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packs = ref.watch(courseBundlesProvider(courseId)).valueOrNull ?? const [];
    if (packs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Also in ${packs.length == 1 ? 'a course pack' : 'these course packs'}',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppTheme.getTextColor(context))),
        const SizedBox(height: 2),
        Text('Get this course with the others of the pack for one price.', style: TextStyle(color: AppTheme.getSecondaryTextColor(context), fontSize: 12.5)),
        const SizedBox(height: 8),
        for (final p in packs) Padding(padding: const EdgeInsets.only(bottom: 8), child: BundleCard(bundle: p, compact: true)),
      ]),
    );
  }
}

/// One pack: its courses, what it saves, and buying / renewing it.
class BundleDetailScreen extends ConsumerStatefulWidget {
  const BundleDetailScreen({super.key, required this.bundleId});
  final String bundleId;

  @override
  ConsumerState<BundleDetailScreen> createState() => _BundleDetailScreenState();
}

class _BundleDetailScreenState extends ConsumerState<BundleDetailScreen> {
  Future<void> _buy(CourseBundle b) async {
    final pass = b.myPass;
    final plan = await showPlanPicker(context, title: b.title, plans: b.activePlans, currentEnd: pass?.active == true ? pass?.endsAt : null);
    if (plan == null || !mounted) return;
    final user = ref.read(authProvider).user;
    final result = await showCheckoutSheet(
      context,
      item: CheckoutItem.bundle(b.id, planId: plan.id),
      title: b.title,
      subtitle: '${plan.label} · ${plan.isLifetime ? 'lifetime access' : 'access for ${plan.period}'} · ${b.courseCount ?? b.courses.length} courses',
      amount: plan.price,
      defaultPhone: user?.phone,
      defaultEmail: user?.email,
    );
    if (!mounted) return;
    ref.invalidate(_bundleProvider(b.id));
    ref.invalidate(courseBundlesProvider);
    if (result?.isPaid == true) {
      ref.invalidate(enrolledCoursesProvider);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: Colors.green,
        content: Text(pass?.active == true ? 'Payment received. Your pack was extended.' : 'Payment received. All the courses of the pack are open in My Courses.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_bundleProvider(widget.bundleId));
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(title: const Text('Course pack')),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('$e', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: () => ref.invalidate(_bundleProvider(widget.bundleId)), child: const Text('Try again')),
            ]),
          ),
        ),
        data: (b) => _body(b),
      ),
    );
  }

  Widget _body(CourseBundle b) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final pass = b.myPass;
    final hasLife = pass != null && pass.active && pass.endsAt == null;
    final saving = (b.separatePrice ?? 0) - b.price;
    final canBuy = b.activePlans.isNotEmpty && !hasLife;
    final buyLabel = pass == null ? 'Choose a plan · from ${rwf(b.price)}' : (pass.active ? 'Extend the pack' : 'Renew the pack');

    return SafeArea(
      child: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            Text(b.title, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppTheme.getTextColor(context))),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 6, children: [
              if (b.levels.isNotEmpty) Chip(label: Text(levelsLabel(b.levels)), visualDensity: VisualDensity.compact),
              Chip(label: Text('${b.courses.length} courses'), visualDensity: VisualDensity.compact),
            ]),
            if (b.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(b.description, style: TextStyle(color: muted, height: 1.4)),
            ],
            const SizedBox(height: 12),
            if (pass != null)
              _note(
                pass.active ? Icons.verified_outlined : Icons.lock_clock,
                pass.active ? AppTheme.primaryGreen : Colors.red,
                pass.active
                    ? (pass.endsAt == null ? 'You have this pack for life.' : 'Your pack is open until ${_date(pass.endsAt!)}. Extending adds time after that date.')
                    : 'Your pack ended on ${_date(pass.endsAt!)}. Your progress is saved: renew to continue.',
              )
            else if (saving > 0)
              _note(Icons.savings_outlined, Colors.deepOrange, 'Bought one by one these courses cost ${rwf(b.separatePrice!)}. The pack starts at ${rwf(b.price)}.'),
            _note(Icons.auto_awesome_outlined, Colors.blueGrey, 'New courses added to this pack open for you automatically while your pack is running.'),
            const SizedBox(height: 8),
            Text('Courses in this pack', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppTheme.getTextColor(context))),
            const SizedBox(height: 4),
            for (final c in b.courses)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 52,
                    height: 40,
                    child: c.thumbnail != null && c.thumbnail!.isNotEmpty
                        ? Image.network(c.thumbnail!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _thumb())
                        : _thumb(),
                  ),
                ),
                title: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: c.levels.isNotEmpty ? Text(c.levels.join(', ')) : null,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/course/${c.id}'),
              ),
          ]),
        ),
        if (canBuy)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: AppTheme.primaryGreen),
              onPressed: () => _buy(b),
              icon: const Icon(Icons.shopping_bag_outlined),
              label: Text(buyLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
      ]),
    );
  }

  Widget _thumb() => Container(color: AppTheme.primaryGreen.withValues(alpha: 0.12), child: const Icon(Icons.menu_book_outlined, color: AppTheme.primaryGreen));

  Widget _note(IconData icon, Color color, String text) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
        ]),
      );
}

