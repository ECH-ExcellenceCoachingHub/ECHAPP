import 'package:excellencecoachinghub/presentation/screens/courses/course_bundles.dart' show courseBundlesProvider;
import 'package:excellencecoachinghub/presentation/screens/courses/path_courses_screen.dart' show showPaidSnack;
import 'package:excellencecoachinghub/models/course_bundle.dart';
import 'package:excellencecoachinghub/services/api/course_service.dart';
import 'package:excellencecoachinghub/utils/learning_path.dart';
import 'package:excellencecoachinghub/widgets/course/learning_plan_chooser.dart';
import 'dart:async';

import 'package:excellencecoachinghub/config/app_theme.dart';
import 'package:excellencecoachinghub/models/course.dart';
import 'package:excellencecoachinghub/presentation/providers/course_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/enrollment_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/course_payment_providers.dart';
import 'package:excellencecoachinghub/presentation/providers/wishlist_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/course_stats_provider.dart';
import 'package:excellencecoachinghub/widgets/network_image_widget.dart';
import 'package:excellencecoachinghub/widgets/countdown_timer.dart';
import 'package:excellencecoachinghub/presentation/providers/auth_provider.dart';
import 'package:excellencecoachinghub/utils/responsive_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:excellencecoachinghub/l10n/app_localizations.dart';

/// Section and lesson titles of a course (and its free lesson), for its page.
final courseOutlineProvider = FutureProvider.autoDispose.family<CourseOutline, String>((ref, courseId) => CourseService().getCourseOutline(courseId));

class CourseDetailScreen extends ConsumerStatefulWidget {
  final String courseId;

  const CourseDetailScreen({super.key, required this.courseId});

  @override
  _CourseDetailScreenState createState() => _CourseDetailScreenState();
}

class _CourseDetailScreenState extends ConsumerState<CourseDetailScreen>
    with WidgetsBindingObserver {
  // State variables
  bool _hasRedirected = false;
  /// Came back from the lessons with nothing to go back to: show the course.
  bool _backFromLearning = false;
  bool _isPaymentLoading = false;
  bool _isEnrollmentLoading = false;

  // Payment status refresh
  static const Duration _paymentPollInterval = Duration(seconds: 10);
  Timer? _paymentPollTimer;
  bool _isRefreshing = false;
  bool _hasPendingPayment = false;
  bool _isForeground = true;
  DateTime? _lastCheckedAt;

  /// 0 = About, 1 = Lessons.
  int _tab = 0;
  /// The way to pay picked on the page (null = the course itself, preselected).
  PlanOption? _picked;

  // Localization
  AppLocalizations? get l10n => AppLocalizations.of(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _paymentPollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool isForeground = state == AppLifecycleState.resumed;
    if (isForeground == _isForeground) return;
    _isForeground = isForeground;

    // Coming back from the MoMo prompt is the most likely moment for the
    // payment to have been approved, so check straight away instead of waiting
    // for the next poll tick.
    if (isForeground && _hasPendingPayment) {
      _refreshStatus();
    }
    _syncAutoRefresh();
  }

  // ─── Payment Status Refresh ─────────────────────────────────────────────

  /// Polls only while a payment is actually awaiting approval and the screen is
  /// in the foreground - there is nothing to watch for otherwise.
  void _syncAutoRefresh() {
    final bool shouldPoll = _hasPendingPayment && _isForeground && !_hasRedirected;

    if (shouldPoll) {
      _paymentPollTimer ??= Timer.periodic(
        _paymentPollInterval,
        (_) => _refreshStatus(),
      );
    } else {
      _paymentPollTimer?.cancel();
      _paymentPollTimer = null;
    }
  }

  /// Re-checks payment, enrollment and course data. Used by the manual refresh
  /// button, pull-to-refresh and the background poll.
  Future<void> _refreshStatus({bool showFeedback = false}) async {
    if (_isRefreshing || !mounted) return;
    setState(() => _isRefreshing = true);

    final bool wasPending = _hasPendingPayment;

    try {
      ref.invalidate(hasPendingPaymentProvider(widget.courseId));
      ref.invalidate(isEnrolledInCourseProvider(widget.courseId));
      ref.invalidate(courseAccessProvider(widget.courseId));
      ref.invalidate(enrollmentStatusProvider(widget.courseId));
      ref.invalidate(courseStatsProvider(widget.courseId));
      ref.invalidate(_courseProvider(widget.courseId));

      final results = await Future.wait([
        ref.read(hasPendingPaymentProvider(widget.courseId).future),
        ref.read(isEnrolledInCourseProvider(widget.courseId).future),
      ]);
      final bool hasPending = results[0];
      final bool isEnrolled = results[1];

      if (!mounted) return;
      _lastCheckedAt = DateTime.now();

      // The redirect to the learning screen is driven by the enrollment watch
      // in build(); here we only explain what changed.
      if (wasPending && !hasPending && !isEnrolled) {
        _showStatusMessage(
          'Your payment is no longer pending. Please contact support if it was not approved.',
          Colors.orange,
        );
      } else if (showFeedback && !isEnrolled) {
        _showStatusMessage(
          hasPending
              ? 'Payment is still awaiting approval.'
              : 'Status updated.',
          hasPending ? Colors.orange : AppTheme.primaryGreen,
        );
      }
    } catch (e) {
      if (showFeedback && mounted) {
        _showStatusMessage('Could not refresh status: $e', Colors.red);
      }
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  void _showStatusMessage(String message, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  String _lastCheckedLabel() {
    final checkedAt = _lastCheckedAt;
    if (checkedAt == null) return 'Checking automatically';
    final seconds = DateTime.now().difference(checkedAt).inSeconds;
    if (seconds < 60) return 'Checked ${seconds}s ago';
    return 'Checked ${DateTime.now().difference(checkedAt).inMinutes}m ago';
  }

  // Course provider
  static final _courseProvider = FutureProvider.family<Course, String>((ref, courseId) async {
    final repository = ref.watch(courseRepositoryProvider);
    return await repository.getCourseById(courseId);
  });

  // ─── Helper Methods ─────────────────────────────────────────────────────

  String _formatDuration(Course course) {
    return course.formattedDuration;
  }

  // ─── Action Handlers ─────────────────────────────────────────────────────

  void _handleEnrollment(WidgetRef ref, String courseId) async {
    setState(() => _isEnrollmentLoading = true);
    ref.read(courseContentProvider(courseId).future);
    
    final enrollmentNotifier = ref.read(enrollmentNotifierProvider.notifier);
    
    ScaffoldMessenger.of(ref.context).showSnackBar(
      const SnackBar(
        content: Text('Enrolling you in the course...'),
        backgroundColor: Colors.blue,
        duration: Duration(seconds: 1),
      ),
    );

    try {
      await enrollmentNotifier.enrollInCourse(courseId);
      
      if (ref.context.mounted && !_hasRedirected) {
        setState(() => _hasRedirected = true);
        ref.context.push('/learning/$courseId');
      }
    } catch (e) {
      if (ref.context.mounted) {
        ScaffoldMessenger.of(ref.context).showSnackBar(
          SnackBar(
            content: Text('Enrollment failed: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isEnrollmentLoading = false);
      }
    }
  }

  /// One screen with every way to pay: this course, or the pack holding it.
  /// Pays: [option] straight to checkout (picked on the page), else the chooser sheet.
  void _handlePayment(WidgetRef ref, Course course, {DateTime? currentEnd, PlanOption? option}) async {
    setState(() => _isPaymentLoading = true);
    PlanPurchase? result;
    try {
      result = option != null
          ? await payPlanOption(context, ref, option, currentEnd: currentEnd, level: _packLevel(course))
          : await chooseAndPayPlan(context, ref, course: course, pack: _packFor(course), currentEnd: currentEnd, level: _packLevel(course));
    } finally {
      if (mounted) setState(() => _isPaymentLoading = false);
    }
    if (!mounted || result == null) return;
    // Paid, waiting or failed: the enrollment and pending state changed server-side.
    ref.invalidate(hasPendingPaymentProvider(course.id));
    ref.invalidate(isEnrolledInCourseProvider(course.id));
    ref.invalidate(enrollmentStatusProvider(course.id));
    ref.invalidate(courseAccessProvider(course.id));
    ref.invalidate(courseBundlesProvider);
    if (result.paid) ref.invalidate(enrolledCoursesProvider);
    if (result.paid && result.pack) showPaidSnack(context, pack: true);
    if (result.paid && currentEnd != null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment received. Your access was extended.'), backgroundColor: Colors.green));
      return;
    }
    if (result.paid && !_hasRedirected) {
      setState(() => _hasRedirected = true);
      ref.read(courseContentProvider(course.id).future);
      context.push('/learning/${course.id}');
    }
  }

  void _handleShare(Course course) async {
    final String shareText = 'Check out this amazing course: ${course.title}\n'
        'By: ${course.displayInstructor}\n'
        'Price: ${(course.price ?? 0) == 0 ? 'Free' : 'RWF ${(course.price ?? 0).toStringAsFixed(0)}'}\n'
        'Level: ${course.level}\n'
        'Duration: ${_formatDuration(course)}\n\n'
        'Download the Excellence Coaching Hub app: https://play.google.com/store/apps/details?id=com.excellencecoachinghub.app&pcampaignid=web_share';
    
    await Share.share(shareText, subject: 'Course Recommendation: ${course.title}');
  }

  // ─── Build Method ─────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final courseAsync = ref.watch(_courseProvider(widget.courseId));
    final isEnrolledAsync = ref.watch(isEnrolledInCourseProvider(widget.courseId));
    final pendingPaymentAsync = ref.watch(hasPendingPaymentProvider(widget.courseId));

    // Keep the auto-refresh in step with the pending payment state.
    _hasPendingPayment = pendingPaymentAsync.valueOrNull ?? _hasPendingPayment;
    _syncAutoRefresh();

    // Pre-fetch course content if enrolled
    isEnrolledAsync.whenData((isEnrolled) {
      if (isEnrolled) {
        ref.read(courseContentProvider(widget.courseId).future);
      }
    });

    // Auto-redirect if enrolled
    isEnrolledAsync.whenData((isEnrolled) {
      if (isEnrolled && context.mounted && !_hasRedirected && !_backFromLearning) {
        setState(() => _hasRedirected = true);
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!context.mounted) return;
          final router = GoRouter.of(context);
          await router.push('/learning/${widget.courseId}');
          // Back from the lessons: leave this "redirecting" page too, so the
          // learner returns where they came from instead of a spinner.
          if (!mounted) return;
          if (router.canPop()) {
            router.pop();
          } else {
            setState(() {
              _backFromLearning = true;
              _hasRedirected = false;
            });
          }
        });
      }
    });

    // Redirect loading state
    if (_hasRedirected) {
      return _buildRedirectLoading();
    }

    return courseAsync.when(
      data: (course) => _buildCourseContent(course, isEnrolledAsync),
      loading: () => _buildLoading(),
      error: (error, stack) => _buildError(error),
    );
  }

  // ─── Loading States ─────────────────────────────────────────────────────

  Widget _buildRedirectLoading() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF5F7FA);
    final textColor = isDark ? Colors.white : const Color(0xFF1F2937);
    final accentColor = const Color(0xFF10B981);
    
    return Scaffold(
      backgroundColor: backgroundColor,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: accentColor, strokeWidth: 3),
            const SizedBox(height: 16),
            Text(
              'Redirecting to learning...',
              style: TextStyle(
                color: textColor,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoading() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF5F7FA);
    final accentColor = const Color(0xFF10B981);
    
    return Scaffold(
      backgroundColor: backgroundColor,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: accentColor, strokeWidth: 3),
            const SizedBox(height: 16),
            Text(
              'Loading course...',
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF1F2937),
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(Object error) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF5F7FA);
    final cardColor = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF1F2937);
    final accentColor = const Color(0xFF10B981);
    
    return Scaffold(
      backgroundColor: backgroundColor,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE5E7EB), width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(isDark ? 0.15 : 0.08),
                  blurRadius: 20,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, color: const Color(0xFFEF4444), size: 48),
                const SizedBox(height: 16),
                Text(
                  'Error loading course',
                  style: TextStyle(color: textColor, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  error.toString(),
                  style: TextStyle(
                    color: isDark ? Colors.white70 : const Color(0xFF6B7280),
                    fontSize: 14,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (context) => CourseDetailScreen(courseId: widget.courseId),
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── Main Content Builder ─────────────────────────────────────────────

  /// The pack sold with this course: the learner's own level first.
  CourseBundle? _packFor(Course course) {
    final packs = ref.read(courseBundlesProvider(course.id)).valueOrNull ?? const <CourseBundle>[];
    final usable = packs.where((p) => p.activePlans.isNotEmpty).toList();
    if (usable.isEmpty) return null;
    final level = ref.read(authProvider).user?.classLevel;
    return LearningPath.packFor(usable, level) ??
        usable.firstWhere((p) => p.levels.any(course.classLevels.contains), orElse: () => usable.first);
  }

  /// The class the pack is told from: the learner's, when the pack holds it, else this course's.
  String? _packLevel(Course course) {
    final pack = _packFor(course);
    final mine = ref.read(authProvider).user?.classLevel;
    if (pack == null) return mine;
    if (mine != null && pack.levels.contains(mine)) return mine;
    return course.classLevels.map((l) => l.toUpperCase()).where(pack.levels.contains).firstOrNull ?? mine;
  }

  Widget _buildCourseContent(Course course, AsyncValue<bool> isEnrolledAsync) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF5F7FA);
    final cardColor = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF1F2937);
    final secondaryTextColor = isDark ? Colors.white70 : const Color(0xFF6B7280);
    final dividerColor = isDark ? const Color(0xFF334155) : const Color(0xFFE5E7EB);
    final accentColor = const Color(0xFF10B981);
    // Loaded here so the bottom bar and the plan chooser have them.
    ref.watch(courseBundlesProvider(course.id));
    final outline = ref.watch(courseOutlineProvider(course.id));

    return Scaffold(
      backgroundColor: backgroundColor,
      bottomNavigationBar: _buildBottomBar(course, isEnrolledAsync, outline.valueOrNull, isDark, cardColor, dividerColor, accentColor),
      body: RefreshIndicator(
        onRefresh: () => _refreshStatus(showFeedback: true),
        color: accentColor,
        backgroundColor: cardColor,
        child: CustomScrollView(
          // Guarantees the pull-to-refresh gesture is available even when the
          // content is short enough not to scroll.
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            _buildHeader(course, isDark, cardColor, textColor, dividerColor, accentColor),
            SliverToBoxAdapter(
              child: Container(
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: ResponsiveBreakpoints.isDesktop(context)
                          ? 840
                          : ResponsiveBreakpoints.isTablet(context)
                              ? 680
                              : double.infinity,
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: ResponsiveBreakpoints.isSmallMobile(context) ? 14 : 18,
                        vertical: 18,
                      ).copyWith(bottom: 28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildSummary(course, outline.valueOrNull, isEnrolledAsync.valueOrNull == true, textColor, secondaryTextColor, accentColor),
                          _buildStatusNotices(course, isEnrolledAsync, isDark, accentColor),
                          const SizedBox(height: 16),
                          _buildTabs(textColor, secondaryTextColor, dividerColor, accentColor),
                          const SizedBox(height: 16),
                          if (_tab == 0) ...[
                            _buildDescription(course, isDark, cardColor, textColor, secondaryTextColor, dividerColor, l10n),
                            if (course.learningObjectives != null && course.learningObjectives!.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildLearningObjectives(course, isDark, cardColor, textColor, secondaryTextColor, dividerColor, accentColor, l10n),
                            ],
                            if (course.requirements != null && course.requirements!.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildRequirements(course, isDark, cardColor, textColor, secondaryTextColor, dividerColor, l10n),
                            ],
                          ] else
                            _buildLessons(course, outline, isEnrolledAsync.valueOrNull == true, textColor, secondaryTextColor, dividerColor, accentColor),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Who pays nothing here: school students and parents (the school pays), free courses.
  bool _paysNothing(Course course) {
    final user = ref.read(authProvider).user;
    return courseIsFree(course) || user?.isSchoolStudent == true || user?.role == 'parent';
  }

  /// The ways to pay shown on the page, and the one picked (the course first).
  (List<PlanOption>, PlanOption?) _payOptions(Course course) {
    final options = planOptions(course: course, pack: _packFor(course));
    final picked = _picked != null && options.any((o) => o.plan.id == _picked!.plan.id && o.isPack == _picked!.isPack)
        ? options.firstWhere((o) => o.plan.id == _picked!.plan.id && o.isPack == _picked!.isPack)
        : startOption(options);
    return (options, picked);
  }

  /// Class, lessons, teacher; then what the learner has, or how to pay.
  Widget _buildSummary(Course course, CourseOutline? outline, bool enrolled, Color textColor, Color muted, Color accent) {
    final pack = _packFor(course);
    final pass = pack?.myPass;
    Widget chip(IconData icon, String label) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(color: muted.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 15, color: muted),
            const SizedBox(width: 5),
            Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: textColor, fontWeight: FontWeight.w600))),
          ]),
        );
    final pending = ref.watch(hasPendingPaymentProvider(course.id)).valueOrNull == true;
    final suspended = ref.watch(enrollmentStatusProvider(course.id)).valueOrNull?.isSuspended == true;
    final showPay = !enrolled && !pending && !suspended && !_paysNothing(course);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (course.classLevels.isNotEmpty) chip(Icons.school_outlined, course.classLevels.join(', ')),
        if (outline != null && outline.lessonCount > 0) chip(Icons.play_lesson_outlined, tr(context, '${outline.lessonCount} lessons', 'Amasomo ${outline.lessonCount}')),
        chip(course.displayInstructor == Course.platformName ? Icons.verified_outlined : Icons.person_outline_rounded, course.displayInstructor),
      ]),
      const SizedBox(height: 14),
      if (!enrolled && courseIsFree(course))
        Text(tr(context, 'Free course', 'Isomo ry\'ubuntu'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: accent)),
      if (enrolled && pass?.active == true && pack != null)
        _infoLine(Icons.verified_rounded, accent,
            pass!.endsAt == null
                ? tr(context, 'Open with your pack (${PackWording.headline(context, pack, _packLevel(course))})', 'Rifunguye n\'ipaki yawe')
                : tr(context, 'Open with your pack until ${shortDate(pass.endsAt!)}', 'Rifunguye n\'ipaki yawe kugeza ${shortDate(pass.endsAt!)}')),
      if (showPay) _buildPayCard(course, outline, textColor, muted, accent),
    ]);
  }

  Widget _infoLine(IconData icon, Color color, String text) => Row(children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13.5))),
      ]);

  /// The one place to choose how to pay: this course, or all the class courses.
  Widget _buildPayCard(Course course, CourseOutline? outline, Color textColor, Color muted, Color accent) {
    final (options, picked) = _payOptions(course);
    if (options.isEmpty) return const SizedBox.shrink();
    final best = options.length > 1 ? defaultOption(options) : null;
    final level = _packLevel(course);
    final courseOpts = options.where((o) => !o.isPack).toList();
    final packOpts = options.where((o) => o.isPack).toList();
    final lessons = outline?.lessonCount ?? 0;
    Widget heading(String t) => Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8, left: 2),
          child: Text(t.toUpperCase(), style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w800, color: muted)),
        );
    return Container(
      key: const Key('course-pay-card'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.getBorderColor(context)),
        color: accent.withValues(alpha: 0.03),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr(context, 'Choose how to pay', 'Hitamo uko wishyura'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: textColor)),
        const SizedBox(height: 2),
        Text(
          outline?.freeLessonId != null
              ? tr(context, 'The first lesson is free. Pay to open ${lessons > 0 ? 'all $lessons lessons' : 'every lesson'}.', 'Isomo rya mbere ni ubuntu. Ishyura ufungure ${lessons > 0 ? 'amasomo yose $lessons' : 'amasomo yose'}.')
              : tr(context, 'Pay to open ${lessons > 0 ? 'all $lessons lessons' : 'every lesson'}.', 'Ishyura ufungure amasomo yose.'),
          style: TextStyle(fontSize: 13, color: muted),
        ),
        const SizedBox(height: 12),
        if (courseOpts.isNotEmpty && packOpts.isNotEmpty) heading(tr(context, 'This course', 'Iri somo')),
        for (final o in courseOpts) ...[
          PlanOptionTile(option: o, selected: identical(o, picked), best: identical(o, best), level: level, onTap: () => setState(() => _picked = o)),
          const SizedBox(height: 10),
        ],
        if (packOpts.isNotEmpty && courseOpts.isNotEmpty)
          heading(level != null ? tr(context, 'Or all $level courses', 'Cyangwa amasomo yose ya $level') : tr(context, 'Or the pack', 'Cyangwa ipaki')),
        for (final o in packOpts) ...[
          PlanOptionTile(option: o, selected: identical(o, picked), best: identical(o, best), level: level, onTap: () => setState(() => _picked = o)),
          const SizedBox(height: 10),
        ],
        if (packOpts.isNotEmpty) const PackIncludesLine(),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            Icon(Icons.lock_outline_rounded, size: 15, color: muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                tr(context, 'MTN MoMo, Airtel Money or card. You see everything and confirm before you pay.', 'MTN MoMo, Airtel Money cyangwa ikarita. Urabanza urebe byose wemeze mbere yo kwishyura.'),
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  /// Suspended access, a payment waiting for approval, or the access end date.
  Widget _buildStatusNotices(Course course, AsyncValue<bool> isEnrolledAsync, bool isDark, Color accentColor) {
    final statusInfo = ref.watch(enrollmentStatusProvider(course.id)).valueOrNull;
    if (statusInfo?.isSuspended == true) {
      return Padding(padding: const EdgeInsets.only(top: 14), child: _buildSuspendedNotice(isDark));
    }
    final pending = ref.watch(hasPendingPaymentProvider(course.id)).valueOrNull == true;
    if (pending && isEnrolledAsync.valueOrNull != true) {
      return Padding(padding: const EdgeInsets.only(top: 10), child: _buildPaymentCheckStatus(isDark, accentColor));
    }
    if (isEnrolledAsync.valueOrNull == true) {
      final end = _accessEnd(ref.watch(courseAccessProvider(course.id)).valueOrNull);
      if (end != null) {
        return Padding(padding: const EdgeInsets.only(top: 12), child: CountdownTimer(expirationDate: end, onExpiration: () {}));
      }
    }
    return const SizedBox.shrink();
  }

  DateTime? _accessEnd(Map<String, dynamic>? accessData) {
    final v = accessData?['accessExpirationDate'];
    if (v is String) return DateTime.tryParse(v);
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    return null;
  }

  Widget _buildTabs(Color textColor, Color muted, Color dividerColor, Color accent) {
    Widget tab(int i, String label) {
      final on = _tab == i;
      return Expanded(
        child: InkWell(
          key: Key('course-tab-$i'),
          onTap: () => setState(() => _tab = i),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? accent : dividerColor, width: on ? 2.5 : 1))),
            alignment: Alignment.center,
            child: Text(label, style: TextStyle(fontWeight: on ? FontWeight.w800 : FontWeight.w600, color: on ? textColor : muted, fontSize: 15)),
          ),
        ),
      );
    }

    return Row(children: [tab(0, l10n?.aboutThisCourse ?? 'About'), tab(1, 'Lessons')]);
  }

  Widget _buildLessons(Course course, AsyncValue<CourseOutline> outline, bool enrolled, Color textColor, Color muted, Color dividerColor, Color accent) {
    return outline.when(
      loading: () => const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
      error: (_, __) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          Text('Could not load the lessons.', style: TextStyle(color: muted)),
          TextButton(onPressed: () => ref.invalidate(courseOutlineProvider(course.id)), child: const Text('Try again')),
        ]),
      ),
      data: (o) {
        if (o.sections.isEmpty) return Padding(padding: const EdgeInsets.all(16), child: Text('Lessons are being added.', style: TextStyle(color: muted)));
        final open = enrolled || courseIsFree(course);
        var n = 0;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final s in o.sections) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: Text(s.title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: textColor)),
            ),
            for (final l in s.lessons)
              Builder(builder: (_) {
                n++;
                final canOpen = open || l.free;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: CircleAvatar(
                    radius: 15,
                    backgroundColor: (canOpen ? accent : muted).withValues(alpha: 0.12),
                    child: Text('$n', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: canOpen ? accent : muted)),
                  ),
                  title: Text(l.title, style: TextStyle(color: textColor, fontSize: 14)),
                  subtitle: l.duration > 0 ? Text('${l.duration} min', style: TextStyle(color: muted, fontSize: 12)) : null,
                  trailing: open
                      ? null
                      : l.free
                          ? Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(color: accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                Icon(Icons.play_arrow_rounded, size: 16, color: accent),
                                Text('Free preview', style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w700)),
                              ]),
                            )
                          : Icon(Icons.lock_outline_rounded, size: 18, color: muted),
                  onTap: open
                      ? null
                      : l.free
                          ? () => _openFreeLesson(l.id)
                          : () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text(tr(context, 'This lesson opens after you pay. Choose how to pay at the top.', 'Iri somo rifunguka umaze kwishyura. Hitamo uko wishyura hejuru.')),
                                action: SnackBarAction(label: tr(context, 'Pay', 'Ishyura'), onPressed: () => _handlePayment(ref, course, option: _payOptions(course).$2)),
                              )),
                );
              }),
            Divider(color: dividerColor, height: 16),
          ],
        ]);
      },
    );
  }

  void _openFreeLesson(String lessonId) => context.push('/lesson/$lessonId?free=1');

  // ─── Bottom bar: one main action for the learner's situation ─────────────

  Widget _buildBottomBar(Course course, AsyncValue<bool> isEnrolledAsync, CourseOutline? outline, bool isDark, Color cardColor, Color dividerColor, Color accentColor) {
    Widget bar(List<Widget> children) => Container(
          decoration: BoxDecoration(color: cardColor, border: Border(top: BorderSide(color: dividerColor))),
          child: SafeArea(
            top: false,
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), child: Row(children: children)),
              ),
            ),
          ),
        );

    if (isEnrolledAsync.isLoading) {
      return bar([Expanded(child: _mainButton(label: 'Checking…', onPressed: null, color: accentColor))]);
    }
    final enrolled = isEnrolledAsync.valueOrNull == true;
    final statusInfo = ref.watch(enrollmentStatusProvider(course.id)).valueOrNull;
    if (statusInfo?.isSuspended == true) return const SizedBox.shrink();

    if (enrolled) {
      final end = _accessEnd(ref.watch(courseAccessProvider(course.id)).valueOrNull);
      final canRenew = end != null && !courseIsFree(course) && end.difference(DateTime.now()).inDays < 7;
      return bar([
        if (canRenew) ...[
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: () => _handlePayment(ref, course, currentEnd: end),
            child: Text(end.isBefore(DateTime.now()) ? tr(context, 'Renew', 'Ongera wishyure') : tr(context, 'Extend', 'Ongera igihe')),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: _mainButton(
            key: const Key('course-continue'),
            label: l10n?.continueLearning ?? 'Continue learning',
            icon: Icons.play_arrow_rounded,
            color: accentColor,
            onPressed: () => context.push('/learning/${course.id}'),
          ),
        ),
      ]);
    }

    if (ref.watch(hasPendingPaymentProvider(course.id)).valueOrNull == true) {
      return bar([Expanded(child: SizedBox(height: 52, child: _buildPaymentPendingButton(isDark)))]);
    }

    final user = ref.read(authProvider).user;
    // Parents open their child's class courses (they reach a course only from the child's list).
    final isSchoolPaid = user?.isSchoolStudent == true || user?.role == 'parent';
    final isFree = courseIsFree(course) || isSchoolPaid;
    final canReenroll = statusInfo?.isUnenrolled == true && (isFree || statusInfo!.canReenrollWithoutPayment);
    if (isFree || canReenroll) {
      return bar([
        Expanded(
          child: _mainButton(
            key: const Key('course-start'),
            label: canReenroll ? 'Re-enroll · your progress is kept' : 'Start course',
            icon: Icons.play_arrow_rounded,
            color: accentColor,
            loading: _isEnrollmentLoading,
            onPressed: () => _handleEnrollment(ref, course.id),
          ),
        ),
      ]);
    }

    final freeLesson = outline?.freeLessonId;
    final (_, picked) = _payOptions(course);
    final what = picked == null
        ? ''
        : picked.isPack
            ? PackWording.headline(context, picked.pack!, _packLevel(course))
            : tr(context, 'this course', 'iri somo');
    return bar([
      if (freeLesson != null) ...[
        OutlinedButton.icon(
          key: const Key('course-free-lesson'),
          style: OutlinedButton.styleFrom(
            foregroundColor: accentColor,
            side: BorderSide(color: accentColor, width: 1.5),
            minimumSize: const Size(0, 52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: () => _openFreeLesson(freeLesson),
          icon: const Icon(Icons.play_circle_outline_rounded),
          label: Text(tr(context, 'Free lesson', 'Isomo ry\'ubuntu'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 10),
      ],
      Expanded(
        child: _mainButton(
          key: const Key('course-unlock'),
          label: picked == null
              ? tr(context, 'Pay · from ${coursePriceLabel(course)}', 'Ishyura · guhera ${coursePriceLabel(course)}')
              : '${tr(context, 'Pay', 'Ishyura')} ${rwf(picked.plan.price)}',
          subLabel: picked == null ? null : capFirst(what),
          icon: Icons.lock_open_rounded,
          color: const Color(0xFFEA580C),
          loading: _isPaymentLoading,
          onPressed: () => _handlePayment(ref, course, option: picked),
        ),
      ),
    ]);
  }

  Widget _mainButton({Key? key, required String label, String? subLabel, IconData? icon, required Color color, bool loading = false, VoidCallback? onPressed}) {
    return FilledButton(
      key: key,
      style: FilledButton.styleFrom(
        backgroundColor: color,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: loading ? null : onPressed,
      child: loading
          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 6)],
                Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, maxLines: 1, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  if (subLabel != null) Text(subLabel, maxLines: 1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ]),
              ]),
            ),
    );
  }

  // ─── Header Section ─────────────────────────────────────────────────────

  Widget _buildHeader(Course course, bool isDark, Color cardColor, Color textColor, Color dividerColor, Color accentColor) {
    return SliverAppBar(
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF5F7FA),
      elevation: 0,
      leading: _buildHeaderButton(Icons.arrow_back_ios_rounded, textColor, dividerColor, cardColor, () => context.pop()),
      actions: [
        if (ref.watch(hasPendingPaymentProvider(course.id)).valueOrNull == true) _buildRefreshButton(textColor, dividerColor, cardColor, accentColor),
        _buildBookmarkButton(course, isDark, cardColor, textColor, dividerColor, accentColor),
        _buildHeaderButton(Icons.share_outlined, textColor, dividerColor, cardColor, () => _handleShare(course)),
      ],
      expandedHeight: 240,
      flexibleSpace: FlexibleSpaceBar(
        background: Stack(
          fit: StackFit.expand,
          children: [
            _buildCourseImage(course, isDark, accentColor),
            _buildGradientOverlay(isDark),
            _buildCourseInfoOverlay(course),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderButton(IconData icon, Color textColor, Color dividerColor, Color cardColor, VoidCallback onPressed) {
    return Container(
      margin: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: dividerColor, width: 1),
      ),
      child: IconButton(icon: Icon(icon, color: textColor, size: 20), onPressed: onPressed),
    );
  }

  Widget _buildRefreshButton(Color textColor, Color dividerColor, Color cardColor, Color accentColor) {
    return Container(
      margin: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: dividerColor, width: 1),
      ),
      child: IconButton(
        tooltip: 'Refresh payment status',
        icon: _isRefreshing
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: accentColor),
              )
            : Icon(Icons.refresh_rounded, color: textColor, size: 20),
        onPressed: _isRefreshing ? null : () => _refreshStatus(showFeedback: true),
      ),
    );
  }

  Widget _buildBookmarkButton(Course course, bool isDark, Color cardColor, Color textColor, Color dividerColor, Color accentColor) {
    return Consumer(
      builder: (context, ref, child) {
        final isBookmarkedAsync = ref.watch(isCourseInWishlistProvider(widget.courseId));
        return Container(
          margin: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: dividerColor, width: 1),
          ),
          child: IconButton(
            icon: isBookmarkedAsync.when(
              data: (isBookmarked) => Icon(
                isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                color: isBookmarked ? accentColor : textColor,
                size: 20,
              ),
              loading: () => Icon(Icons.bookmark_border, color: textColor, size: 20),
              error: (error, stack) => Icon(Icons.bookmark_border, color: textColor, size: 20),
            ),
            onPressed: () {
              final wishlistNotifier = ref.read(wishlistNotifierProvider.notifier);
              wishlistNotifier.toggleCourse(widget.courseId, course);
            },
          ),
        );
      },
    );
  }

  Widget _buildCourseImage(Course course, bool isDark, Color accentColor) {
    return Container(
      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF3F4F6),
      child: course.thumbnail != null && course.thumbnail!.trim().isNotEmpty
          ? NetworkImageWidget(
              imageUrl: course.thumbnail!.trim(),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
            )
          : Center(
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.play_circle_outline, color: accentColor, size: 64),
              ),
            ),
    );
  }

  Widget _buildGradientOverlay(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            isDark ? Colors.black.withOpacity(0.4) : Colors.black.withOpacity(0.1),
            isDark ? Colors.black.withOpacity(0.7) : Colors.black.withOpacity(0.2),
          ],
          stops: const [0.4, 0.7, 1.0],
        ),
      ),
    );
  }

  Widget _buildCourseInfoOverlay(Course course) {
    return Positioned(
      bottom: 16,
      left: 16,
      right: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            course.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
              height: 1.2,
              shadows: [
                Shadow(offset: Offset(0, 2), blurRadius: 8, color: Colors.black26),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if ((course.averageRating ?? 0) > 0) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.95),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.star, color: Color(0xFFF59E0B), size: 14),
                const SizedBox(width: 4),
                Text(
                  course.averageRating!.toStringAsFixed(1),
                  style: const TextStyle(
                    color: Color(0xFF1F2937),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          ],
        ],
      ),
    );
  }

  // ─── Content Sections ─────────────────────────────────────────────────────

  Widget _buildSuspendedNotice(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(isDark ? 0.15 : 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.withOpacity(0.6)),
      ),
      child: Row(
        children: [
          const Icon(Icons.pause_circle_outline_rounded, color: Colors.amber),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Your access to this course has been suspended by an administrator. Please contact support.',
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white : const Color(0xFF374151),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Shows that the pending payment is being watched automatically, plus an
  /// escape hatch for users who do not want to wait for the next tick.

  Widget _buildPaymentCheckStatus(bool isDark, Color accentColor) {
    final secondaryTextColor = isDark ? Colors.white70 : const Color(0xFF6B7280);

    return Row(
      children: [
        SizedBox(
          width: 14,
          height: 14,
          child: _isRefreshing
              ? CircularProgressIndicator(strokeWidth: 2, color: accentColor)
              : Icon(Icons.autorenew_rounded, size: 14, color: secondaryTextColor),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _isRefreshing ? 'Checking payment status...' : _lastCheckedLabel(),
            style: TextStyle(color: secondaryTextColor, fontSize: 12),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          onPressed: _isRefreshing ? null : () => _refreshStatus(showFeedback: true),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            'Check now',
            style: TextStyle(color: accentColor, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }


  /// A payment is waiting: say so plainly and let the learner check it now.
  Widget _buildPaymentPendingButton(bool isDark) {
    return FilledButton.icon(
      key: const Key('course-payment-pending'),
      style: FilledButton.styleFrom(
        backgroundColor: Colors.orange.shade700,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: _isRefreshing ? null : () => _refreshStatus(showFeedback: true),
      icon: _isRefreshing
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : const Icon(Icons.hourglass_top_rounded),
      label: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(tr(context, 'Payment being checked · Check now', 'Ubwishyu buri kugenzurwa · Reba ubu'), maxLines: 1, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      ),
    );
  }


  Widget _buildDescription(Course course, bool isDark, Color cardColor, Color textColor, Color secondaryTextColor, Color dividerColor, AppLocalizations? l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n?.aboutThisCourse ?? 'About',
          style: TextStyle(color: textColor, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        Text(
          course.description,
          style: TextStyle(color: secondaryTextColor, fontSize: 14, height: 1.5),
        ),
      ],
    );
  }


  Widget _buildLearningObjectives(Course course, bool isDark, Color cardColor, Color textColor, Color secondaryTextColor, Color dividerColor, Color accentColor, AppLocalizations? l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n?.whatYouWillLearn ?? 'What You\'ll Learn',
          style: TextStyle(color: textColor, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        ...course.learningObjectives!.asMap().entries.map((entry) {
          final objective = entry.value;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.check_circle, color: accentColor, size: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(objective, style: TextStyle(color: secondaryTextColor, fontSize: 13, height: 1.4)),
                ),
              ],
            ),
          );
        }).toList(),
      ],
    );
  }


  Widget _buildRequirements(Course course, bool isDark, Color cardColor, Color textColor, Color secondaryTextColor, Color dividerColor, AppLocalizations? l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n?.requirements ?? 'Requirements',
          style: TextStyle(color: textColor, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        ...course.requirements!.asMap().entries.map((entry) {
          final requirement = entry.value;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, color: const Color(0xFFF59E0B), size: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(requirement, style: TextStyle(color: secondaryTextColor, fontSize: 13, height: 1.4)),
                ),
              ],
            ),
          );
        }).toList(),
      ],
    );
  }
}
