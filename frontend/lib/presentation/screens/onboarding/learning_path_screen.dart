import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/storage_manager.dart';
import '../../../models/category.dart' as models;
import '../../../models/course.dart';
import '../../../models/course_bundle.dart';
import '../../../services/api/course_service.dart';
import '../../../utils/category_utils.dart';
import '../../../utils/learning_path.dart';
import '../../../utils/responsive_utils.dart';
import '../../../widgets/course/learning_plan_chooser.dart';
import '../courses/path_courses_screen.dart' show showPaidSnack;
import '../../providers/auth_provider.dart';
import '../../providers/course_provider.dart';
import '../../providers/enrollment_provider.dart';
import '../../router/post_auth_navigation.dart';
import '../../widgets/desktop_brand_panel.dart';
import '../courses/course_bundles.dart' show courseBundlesProvider;

/// The courses of one class, for the one-subject price on the plan step.
final _levelCoursesProvider = FutureProvider.autoDispose.family<List<Course>, String>(
    (ref, level) => CourseService().getPathCourses(classLevel: level));

const _bg = Color(0xFF071810);
const _accent = Color(0xFF10B981);
const _muted = Color(0xFF94A3B8);

enum _Step { track, schoolClass, plan, topics }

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
  List<_Step> get _path => _step == _Step.topics ? const [_Step.track, _Step.topics] : const [_Step.track, _Step.schoolClass, _Step.plan];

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
        case _Step.topics:
        case _Step.schoolClass:
          _step = _Step.track;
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
          onTap: () => setState(() => _step = _Step.schoolClass),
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

  // ── Step 3a: the class ───────────────────────────────────────────────────

  /// Every class on one screen (Primary, O-Level, A-Level): tapping one saves
  /// it and moves on, so there is no separate "Primary or Secondary?" step
  /// and no Continue button.
  Widget _classStep() {
    final groups = {
      _rw ? 'Amashuri abanza' : 'Primary': LearningPath.primaryClasses,
      'O-Level': LearningPath.oLevelClasses,
      'A-Level': LearningPath.aLevelClasses,
    };
    return ListView(children: [
      _title(_rw ? 'Wiga mu wa kangahe?' : 'Which class are you in?',
          _rw ? 'Kanda ku ishuri ryawe. Uzabona amasomo yaryo gusa.' : 'Tap your class. You will see only its courses.'),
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
        onTap: _saving
            ? null
            : () {
                setState(() => _classLevel = level);
                _saveClass();
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? _accent.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? _accent : Colors.white.withValues(alpha: 0.12), width: selected ? 2 : 1),
          ),
          child: selected && _saving
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: _accent))
              : Text(level, style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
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
    final courses = ref.watch(_levelCoursesProvider(level)).valueOrNull;
    final one = courses == null ? null : cheapestCoursePlan(courses);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(children: [
          _title(_rw ? 'Gahunda yawe · $level' : 'Your plan · $level',
              _rw ? 'Hitamo uko wiga. Ushobora guhindura igihe cyose.' : 'Choose how you learn. You can change any time.'),
          if (packs.isLoading)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: _accent)))
          else if (pack != null)
            _packCard(pack, level),
          const SizedBox(height: 12),
          _optionCard(
            key: const Key('plan-one-subject'),
            icon: Icons.menu_book_rounded,
            color: const Color(0xFF60A5FA),
            title: _rw ? 'Isomo rimwe' : 'One subject',
            line: _rw ? 'Wishyura gusa isomo uhisemo.' : 'Pay only for the subject you choose.',
            price: one == null ? null : rwf(one.price),
            priceSub: one == null ? null : _perText(one),
            button: _rw ? 'Hitamo isomo' : 'Choose a subject',
            buttonKey: const Key('plan-one-subject-button'),
            onTap: _saving ? null : _finish,
          ),
          const SizedBox(height: 12),
          _optionCard(
            icon: Icons.card_giftcard_rounded,
            color: const Color(0xFFF472B6),
            title: _rw ? 'Tangira ku buntu' : 'Start free',
            line: _rw ? 'Isomo rya mbere rya buri somo ni ubuntu.' : 'The first lesson of every subject is free.',
            price: _rw ? 'Ubuntu' : 'Free',
            button: _rw ? 'Tangira ku buntu' : 'Start free',
            buttonKey: const Key('plan-start'),
            onTap: _saving ? null : _finish,
          ),
          const SizedBox(height: 16),
        ]),
      ),
    ]);
  }

  /// "/ month" under a one-month price, else the period ("3 months").
  String _perText(CoursePlan p) {
    if (p.durationValue == 1 && p.durationUnit.startsWith('month')) return _rw ? 'ku kwezi' : '/ month';
    if (p.durationValue == 1 && p.durationUnit.startsWith('week')) return _rw ? 'ku cyumweru' : '/ week';
    return planPeriodText(context, p);
  }

  /// One plan-step option: icon, title, one line, price on the right and an
  /// optional button, laid out like the pack card so the three read alike.
  Widget _optionCard({
    Key? key,
    required IconData icon,
    required Color color,
    required String title,
    required String line,
    String? price,
    String? priceSub,
    String? button,
    Key? buttonKey,
    VoidCallback? onTap,
  }) {
    return _tappable(key: key, onTap: onTap, child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 3),
              Text(line, style: const TextStyle(color: _muted, fontSize: 13, height: 1.35)),
            ]),
          ),
          if (price != null) ...[
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(price, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 16)),
              if (priceSub != null) Text(priceSub, style: const TextStyle(color: _muted, fontSize: 12)),
            ]),
          ],
        ]),
        if (button != null) ...[
          const SizedBox(height: 12),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: color, width: 1.5),
              minimumSize: const Size.fromHeight(46),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            key: buttonKey,
            onPressed: onTap,
            child: Text(button, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
        ],
      ]),
    ));
  }

  /// The whole card answers a tap, not only its button.
  Widget _tappable({Key? key, VoidCallback? onTap, required Widget child}) => Semantics(
        button: onTap != null,
        child: Material(
          color: Colors.transparent,
          child: InkWell(key: key, borderRadius: BorderRadius.circular(18), onTap: onTap, child: child),
        ),
      );

  Widget _packCard(CourseBundle pack, String level) {
    final plans = pack.activePlans..sort((a, b) => a.price.compareTo(b.price));
    final pass = pack.myPass;
    final active = pass != null && pass.active;
    return _tappable(key: const Key('plan-pack-card'), onTap: active ? _finish : () => _buyPack(pack), child: Container(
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
            child: Text(PackWording.headline(context, pack, level),
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ]),
        const SizedBox(height: 4),
        Text('${PackWording.countLine(context, pack, level)} · ${_rw ? 'igiciro kimwe' : 'one price'}',
            style: const TextStyle(color: _muted, fontSize: 13)),
        const SizedBox(height: 10),
        const PackIncludes(color: _muted),
        const SizedBox(height: 10),
        for (final p in plans)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              const Icon(Icons.check_rounded, color: _accent, size: 18),
              const SizedBox(width: 6),
              Text('${rwf(p.price)} · ${planPeriodText(context, p)}', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
            ]),
          ),
        const SizedBox(height: 10),
        if (active)
          Text(pass.endsAt == null ? (_rw ? '✓ Ipaki yawe irakora' : '✓ Your pack is active') : (_rw ? '✓ Ipaki yawe irakora kugeza ${shortDate(pass.endsAt!)}' : '✓ Your pack is active until ${shortDate(pass.endsAt!)}'),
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
              child: Text(_rw ? 'Reba ibiciro by\'ipaki' : 'See the pack plans', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ),
      ]),
    ));
  }

  Future<void> _buyPack(CourseBundle pack) async {
    final r = await chooseAndPayPlan(context, ref, pack: pack, level: _classLevel);
    if (!mounted) return;
    ref.invalidate(courseBundlesProvider);
    if (r?.paid == true) {
      ref.invalidate(enrolledCoursesProvider);
      showPaidSnack(context, pack: true);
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
