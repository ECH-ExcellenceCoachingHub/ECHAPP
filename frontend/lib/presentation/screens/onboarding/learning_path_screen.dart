import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/storage_manager.dart';
import '../../../models/category.dart' as models;
import '../../../models/course_bundle.dart';
import '../../../utils/category_utils.dart';
import '../../../utils/learning_path.dart';
import '../../../utils/responsive_utils.dart';
import '../../../widgets/course/learning_plan_chooser.dart';
import '../../providers/auth_provider.dart';
import '../../providers/course_provider.dart';
import '../../providers/enrollment_provider.dart';
import '../../router/post_auth_navigation.dart';
import '../../widgets/desktop_brand_panel.dart';
import '../courses/course_bundles.dart' show courseBundlesProvider;

const _bg = Color(0xFF071810);
const _accent = Color(0xFF10B981);
const _muted = Color(0xFF94A3B8);

enum _Step { track, stage, schoolClass, plan, topics }

/// First thing a private learner chooses (and can change later):
///   School Learning → Primary / Secondary → class → their plan
///   Skills & Careers → topics
/// The courses page then shows only that path.
class LearningPathScreen extends ConsumerStatefulWidget {
  const LearningPathScreen({super.key, this.isEditMode = false});

  /// Opened from the courses page or profile to change the path.
  final bool isEditMode;

  @override
  ConsumerState<LearningPathScreen> createState() => _LearningPathScreenState();
}

class _LearningPathScreenState extends ConsumerState<LearningPathScreen> {
  _Step _step = _Step.track;
  bool? _primary;
  String? _classLevel;
  final Set<String> _topics = {};
  bool _saving = false;
  bool _checkedEntry = false;

  bool get _rw => Localizations.localeOf(context).languageCode == 'rw';

  @override
  void initState() {
    super.initState();
    final user = ref.read(authProvider).user;
    if (user != null) {
      _classLevel = user.classLevel;
      if (_classLevel != null) _primary = LearningPath.isPrimary(_classLevel!);
      if (user.learningTrack == LearningPath.skills) _topics.addAll(user.interests ?? const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.go('/auth-selection');
      });
      return const SizedBox.shrink();
    }
    // Only private students choose a path; anyone else (or someone who already
    // chose, arriving here by an old link) moves on.
    if (!_checkedEntry) {
      _checkedEntry = true;
      if (user.role != 'student' || isSchoolAccount(user) || (!widget.isEditMode && !userNeedsLearningPath(user))) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) continueAfterAuth(context, ref);
        });
        return const SizedBox.shrink();
      }
    }

    final isDesktop = ResponsiveBreakpoints.isDesktop(context);
    final content = AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      transitionBuilder: (child, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0.04, 0), end: Offset.zero).animate(a), child: child)),
      child: KeyedSubtree(key: ValueKey(_step), child: _stepBody()),
    );

    return PopScope(
      canPop: _step == _Step.track,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: _bg,
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF071A0F), Color(0xFF0A2415), Color(0xFF071810)]),
          ),
          child: SafeArea(
            child: isDesktop
                ? Row(children: [
                    const Expanded(flex: 45, child: DesktopBrandPanel(headline: 'Your', title: 'Learning\nPath', tagline: 'Only the courses that fit you.')),
                    Expanded(flex: 55, child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: _frame(content)))),
                  ])
                : Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: _frame(content))),
          ),
        ),
      ),
    );
  }

  Widget _frame(Widget content) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 44,
            child: Row(children: [
              if (_step != _Step.track || widget.isEditMode)
                IconButton(
                  tooltip: 'Back',
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                )
              else
                const SizedBox(width: 48),
              const Spacer(),
              _dots(),
              const Spacer(),
              const SizedBox(width: 48),
            ]),
          ),
          const SizedBox(height: 8),
          Expanded(child: content),
        ]),
      );

  /// Steps of the current path, for the progress dots.
  List<_Step> get _path => _step == _Step.topics ? const [_Step.track, _Step.topics] : const [_Step.track, _Step.stage, _Step.schoolClass, _Step.plan];

  Widget _dots() {
    final steps = _path;
    final at = steps.indexOf(_step);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < steps.length; i++)
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: i == at ? 22 : 8,
          height: 8,
          decoration: BoxDecoration(color: i <= at ? _accent : Colors.white24, borderRadius: BorderRadius.circular(4)),
        ),
    ]);
  }

  void _back() {
    if (_step == _Step.track) {
      if (widget.isEditMode) context.canPop() ? context.pop() : context.go('/courses');
      return;
    }
    setState(() {
      switch (_step) {
        case _Step.track:
          break;
        case _Step.stage:
        case _Step.topics:
          _step = _Step.track;
          break;
        case _Step.schoolClass:
          _step = _Step.stage;
          break;
        case _Step.plan:
          _step = _Step.schoolClass;
          break;
      }
    });
  }

  Widget _stepBody() {
    switch (_step) {
      case _Step.track:
        return _trackStep();
      case _Step.stage:
        return _stageStep();
      case _Step.schoolClass:
        return _classStep();
      case _Step.plan:
        return _planStep();
      case _Step.topics:
        return _topicsStep();
    }
  }

  // ── Step 1: the two paths ────────────────────────────────────────────────

  Widget _trackStep() => ListView(children: [
        _title(_rw ? 'Ushaka kwiga iki?' : 'What do you want to learn?', 'Choose one. You can change it later.'),
        _bigCard(
          key: const Key('track-school'),
          icon: Icons.backpack_outlined,
          color: const Color(0xFF3B82F6),
          title: _rw ? "Amasomo y'ishuri" : 'School Learning',
          subtitle: 'Primary & Secondary · P4 – S6',
          detail: 'Mathematics, Sciences, English and all your class subjects',
          onTap: () => setState(() => _step = _Step.stage),
        ),
        const SizedBox(height: 14),
        _bigCard(
          key: const Key('track-skills'),
          icon: Icons.work_outline_rounded,
          color: const Color(0xFFF59E0B),
          title: _rw ? "Ubumenyi n'Umwuga" : 'Skills & Careers',
          subtitle: 'Languages · Tech · Business · Jobs',
          detail: 'Practical courses for work and life, at any age',
          onTap: () => setState(() => _step = _Step.topics),
        ),
      ]);

  // ── Step 2a: primary or secondary ────────────────────────────────────────

  Widget _stageStep() => ListView(children: [
        _title('Which level?', 'We will show you the subjects of your class.'),
        _bigCard(
          key: const Key('stage-primary'),
          icon: Icons.child_care_outlined,
          color: const Color(0xFF10B981),
          title: _rw ? 'Amashuri abanza' : 'Primary',
          subtitle: 'P4 · P5 · P6',
          selected: _primary == true,
          onTap: () => setState(() {
            if (_primary != true) _classLevel = null;
            _primary = true;
            _step = _Step.schoolClass;
          }),
        ),
        const SizedBox(height: 14),
        _bigCard(
          key: const Key('stage-secondary'),
          icon: Icons.school_outlined,
          color: const Color(0xFF8B5CF6),
          title: _rw ? 'Amashuri yisumbuye' : 'Secondary',
          subtitle: 'O-Level S1–S3 · A-Level S4–S6',
          selected: _primary == false,
          onTap: () => setState(() {
            if (_primary != false) _classLevel = null;
            _primary = false;
            _step = _Step.schoolClass;
          }),
        ),
      ]);

  // ── Step 3a: the class ───────────────────────────────────────────────────

  Widget _classStep() {
    final groups = _primary == true
        ? {'Upper primary': LearningPath.primaryClasses}
        : {'O-Level': LearningPath.oLevelClasses, 'A-Level': LearningPath.aLevelClasses};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(children: [
          _title(_rw ? 'Wiga mu wa kangahe?' : 'Which class are you in?', 'You will see only the courses for this class.'),
          for (final g in groups.entries) ...[
            _groupLabel(g.key),
            Row(children: [
              for (var i = 0; i < g.value.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: _classButton(g.value[i])),
              ],
            ]),
            const SizedBox(height: 18),
          ],
        ]),
      ),
      _primaryButton(
        key: const Key('class-continue'),
        label: _rw ? 'Komeza' : 'Continue',
        onPressed: _classLevel == null || _saving ? null : _saveClass,
      ),
    ]);
  }

  Widget _classButton(String level) {
    final selected = _classLevel == level;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Class $level',
      child: InkWell(
        key: Key('class-$level'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => _classLevel = level),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? _accent.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? _accent : Colors.white.withValues(alpha: 0.12), width: selected ? 2 : 1),
          ),
          child: Text(level, style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
        ),
      ),
    );
  }

  Future<void> _saveClass() async {
    final level = _classLevel;
    if (level == null) return;
    setState(() => _saving = true);
    try {
      await ref.read(authProvider.notifier).updateProfile(learningTrack: LearningPath.school, classLevel: level);
      await StorageManager().saveUserInterests(const []);
      if (mounted) setState(() => _step = _Step.plan);
    } catch (e) {
      _error(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Step 4a: their plan ──────────────────────────────────────────────────

  Widget _planStep() {
    final level = _classLevel ?? '';
    final packs = ref.watch(courseBundlesProvider(null));
    final pack = LearningPath.packFor(packs.valueOrNull ?? const [], level);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(children: [
          _title('Your plan · $level', 'Start free, then choose how to pay when you are ready.'),
          if (packs.isLoading)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: _accent)))
          else if (pack != null)
            _packCard(pack, level),
          const SizedBox(height: 12),
          _infoRow(Icons.card_giftcard_rounded, const Color(0xFFF472B6), 'Start free', 'The first lesson of every subject is free. Try before you pay.'),
          const SizedBox(height: 10),
          _infoRow(Icons.menu_book_rounded, const Color(0xFF60A5FA), 'Or pay for one subject', 'Open a single course by the month, from its page.'),
        ]),
      ),
      _primaryButton(key: const Key('plan-start'), label: _rw ? 'Tangira kwiga' : 'Start learning', onPressed: _saving ? null : _finish),
    ]);
  }

  Widget _packCard(CourseBundle pack, String level) {
    final plans = pack.activePlans..sort((a, b) => a.price.compareTo(b.price));
    final pass = pack.myPass;
    final active = pass != null && pass.active;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [_accent.withValues(alpha: 0.22), _accent.withValues(alpha: 0.08)]),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _accent.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.star_rounded, color: Color(0xFFFBBF24)),
          const SizedBox(width: 6),
          Expanded(
            child: Text('${LearningPath.bandName(level)} pack (${LearningPath.bandRange(level)})',
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ]),
        const SizedBox(height: 4),
        Text('All ${pack.courseCount ?? ''} courses of ${LearningPath.bandRange(level)} for one price'.replaceAll('  ', ' '),
            style: const TextStyle(color: _muted, fontSize: 13)),
        const SizedBox(height: 10),
        for (final p in plans)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              const Icon(Icons.check_rounded, color: _accent, size: 18),
              const SizedBox(width: 6),
              Text('${rwf(p.price)} · ${planPeriod(p)}', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
            ]),
          ),
        const SizedBox(height: 10),
        if (active)
          Text(pass.endsAt == null ? '✓ Your pack is active' : '✓ Your pack is active until ${pass.endsAt!.day}/${pass.endsAt!.month}/${pass.endsAt!.year}',
              style: const TextStyle(color: _accent, fontWeight: FontWeight.w700))
        else
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              key: const Key('plan-get-pack'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: _accent, width: 1.5),
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () => _buyPack(pack),
              child: const Text('Get the pack', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ),
      ]),
    );
  }

  Future<void> _buyPack(CourseBundle pack) async {
    final r = await chooseAndPayPlan(context, ref, pack: pack);
    if (!mounted) return;
    ref.invalidate(courseBundlesProvider);
    if (r?.paid == true) {
      ref.invalidate(enrolledCoursesProvider);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(backgroundColor: Colors.green, content: Text('Payment received. Your courses are open.')));
      await _finish();
    }
  }

  // ── Step 2b: Skills & Careers topics ─────────────────────────────────────

  Widget _topicsStep() {
    final cats = ref.watch(backendCategoriesProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(children: [
          _title('What would you like to learn?', 'Pick one or more topics.'),
          cats.when(
            loading: () => const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: _accent))),
            error: (_, __) => Center(
              child: TextButton(onPressed: () => ref.invalidate(backendCategoriesProvider), child: const Text('Could not load topics. Try again', style: TextStyle(color: _accent))),
            ),
            data: (all) {
              final topics = all.where((c) => !LearningPath.isSchoolCategory(c.name)).toList();
              return Column(children: [
                for (var i = 0; i < topics.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(child: _topicCard(topics[i])),
                        const SizedBox(width: 10),
                        Expanded(child: i + 1 < topics.length ? _topicCard(topics[i + 1]) : const SizedBox.shrink()),
                      ]),
                    ),
                  ),
              ]);
            },
          ),
        ]),
      ),
      _primaryButton(
        key: const Key('topics-continue'),
        label: _rw ? 'Komeza' : 'Continue',
        onPressed: _topics.isEmpty || _saving ? null : _saveSkills,
      ),
    ]);
  }

  Widget _topicCard(models.Category c) {
    final selected = _topics.contains(c.name);
    final color = CategoryUtils.getCategoryColor(c.id, name: c.name);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => selected ? _topics.remove(c.name) : _topics.add(c.name)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? color : Colors.white.withValues(alpha: 0.1), width: selected ? 1.5 : 1),
        ),
        child: Row(children: [
          Icon(CategoryUtils.getCategoryIcon(c.id, name: c.name), color: selected ? color : _muted, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(c.name.replaceAll(RegExp(r'\s+and\s+', caseSensitive: false), ' & '),
                maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13.5)),
          ),
          if (selected) Icon(Icons.check_circle, color: color, size: 18),
        ]),
      ),
    );
  }

  Future<void> _saveSkills() async {
    setState(() => _saving = true);
    try {
      await ref.read(authProvider.notifier).updateProfile(learningTrack: LearningPath.skills, interests: _topics.toList());
      await _finish();
    } catch (e) {
      _error(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Done ─────────────────────────────────────────────────────────────────

  Future<void> _finish() async {
    if (!mounted) return;
    if (widget.isEditMode) {
      context.go('/courses');
      return;
    }
    final user = ref.read(authProvider).user;
    if (user != null && !userHasPhone(user)) {
      context.go('/phone-collection');
      return;
    }
    await markOnboardingComplete(ref);
    if (mounted) context.go('/courses');
  }

  void _error(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: Colors.red, content: Text('Could not save: ${'$e'.replaceFirst('Exception: ', '')}')));
  }

  // ── Pieces ───────────────────────────────────────────────────────────────

  Widget _title(String title, String subtitle) => Padding(
        padding: const EdgeInsets.only(bottom: 20, top: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800, height: 1.2, letterSpacing: -0.4)),
          const SizedBox(height: 6),
          Text(subtitle, style: const TextStyle(color: _muted, fontSize: 14, height: 1.4)),
        ]),
      );

  Widget _groupLabel(String s) => Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 2),
        child: Text(s.toUpperCase(), style: const TextStyle(color: _accent, fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
      );

  Widget _bigCard({Key? key, required IconData icon, required Color color, required String title, required String subtitle, String? detail, bool selected = false, required VoidCallback onTap}) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Ink(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: selected ? color.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: selected ? color : Colors.white.withValues(alpha: 0.12), width: selected ? 2 : 1),
            ),
            child: Row(children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(16)),
                child: Icon(icon, color: color, size: 30),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Text(subtitle, style: TextStyle(color: color, fontSize: 13.5, fontWeight: FontWeight.w700)),
                  if (detail != null) ...[
                    const SizedBox(height: 4),
                    Text(detail, style: const TextStyle(color: _muted, fontSize: 12.5, height: 1.35)),
                  ],
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, Color color, String title, String text) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: 0.08))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 2),
              Text(text, style: const TextStyle(color: _muted, fontSize: 13, height: 1.35)),
            ]),
          ),
        ]),
      );

  Widget _primaryButton({Key? key, required String label, VoidCallback? onPressed}) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: FilledButton(
          key: key,
          style: FilledButton.styleFrom(
            backgroundColor: _accent,
            disabledBackgroundColor: const Color(0xFF334155),
            minimumSize: const Size.fromHeight(54),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: onPressed,
          child: _saving
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 8),
                  const Icon(Icons.arrow_forward_rounded, size: 20),
                ]),
        ),
      );
}
