import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:excellencecoachinghub/presentation/screens/courses/path_courses_screen.dart' show CoursesEntry;
import 'package:excellencecoachinghub/utils/learning_path.dart' show LearningPath;
import 'package:flutter/services.dart'; // FIX #11: Added for Clipboard.setData
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:excellencecoachinghub/presentation/providers/auth_provider.dart';
import 'package:excellencecoachinghub/presentation/router/post_auth_navigation.dart';
import 'package:excellencecoachinghub/config/app_theme.dart';
import 'package:excellencecoachinghub/presentation/screens/community/session_card.dart';
import 'package:excellencecoachinghub/presentation/providers/community_provider.dart';
import 'package:excellencecoachinghub/config/storage_manager.dart';
import 'package:excellencecoachinghub/presentation/providers/course_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/enrollment_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/notification_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/localization_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/payment_riverpod_provider.dart';
import 'package:excellencecoachinghub/models/category.dart';
import 'package:excellencecoachinghub/models/course.dart';
import 'package:excellencecoachinghub/models/user.dart';
import 'package:excellencecoachinghub/models/enrollment.dart';
import 'package:excellencecoachinghub/utils/responsive_utils.dart';
import 'package:excellencecoachinghub/utils/category_utils.dart';
import 'package:excellencecoachinghub/utils/course_navigation_utils.dart';
import 'package:excellencecoachinghub/widgets/network_image_widget.dart';
import 'package:excellencecoachinghub/widgets/downloads_section.dart';
import 'package:excellencecoachinghub/services/push_notification_service.dart';
import 'package:excellencecoachinghub/services/live_session_service.dart';
import 'package:excellencecoachinghub/models/live_session.dart';
import 'package:excellencecoachinghub/widgets/live_session_countdown.dart';
import 'package:excellencecoachinghub/widgets/support_floating_button.dart';
import 'package:excellencecoachinghub/l10n/app_localizations.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:excellencecoachinghub/widgets/search/search_suggestions.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  _DashboardScreenState createState() => _DashboardScreenState();
}

// Device binding policy widget for dashboard
// Stat item widget for statistics dialog
// Custom painter for a subtle woven dashboard edge.
class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool _hasCheckedRole = false;
  bool _isRefreshing = false;
  Future<List<LiveSession>>? _upcomingSessionsFuture;
  List<String> _lastEnrolledCourseIds = [];
  Timer? _autoRefreshTimer;
  Timer? _phraseTimer;
  AnimationController? _animationController;
  final TextEditingController _searchController = TextEditingController();
  String? _selectedCategoryId;
  String? _selectedCategoryName;
  bool _showCategoryDropdown = false;
  bool _isOffline = false;
  StreamSubscription? _connectivitySubscription;

  AppLocalizations? get l10n => AppLocalizations.of(context);

  // Gamification
  int _phraseIndex = 0;
  List<String> get _motivationalPhrases => [
    l10n?.motivationalQuote1 ?? 'Build skills for your next opportunity.',
    l10n?.motivationalQuote2 ?? 'Every lesson brings you closer to your goal.',
    l10n?.motivationalQuote3 ?? 'Keep going — consistency beats talent.',
    l10n?.motivationalQuote4 ?? 'Champions learn daily. You are one.',
    l10n?.motivationalQuote5 ?? 'Small steps, massive results.',
    l10n?.motivationalQuote6 ?? 'Your future self is watching. Make it count.',
    l10n?.motivationalQuote7 ?? 'Top performers never stop learning.',
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _checkUserRole();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PushNotificationService.clearNotifications();

    _initConnectivityListener();

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _startAutoRefresh();
    _animationController?.forward();

    // Rotate motivational phrase every 5 seconds
    _phraseTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) {
        setState(() => _phraseIndex =
            (_phraseIndex + 1) % _motivationalPhrases.length);
      }
    });

    // Show welcome-back popup after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeShowWelcomePopup();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh dashboard when app is resumed (user returns from background)
    if (state == AppLifecycleState.resumed) {
      debugPrint('DashboardScreen: App resumed, refreshing data...');
      _refreshDashboard();
    }
  }

  Future<void> _maybeShowWelcomePopup() async {
    if (!mounted) return;
    final storage = StorageManager();
    final lastSeen = await storage.getItem('dashboard_last_seen');
    final today = DateTime.now().toIso8601String().substring(0, 10);
    await storage.saveItem('dashboard_last_seen', today);

    if (!mounted) return;

    // First ever open — show "welcome" toast
    if (lastSeen == null) {
      _showDashboardToast(
        icon: '👋',
        title: l10n?.welcomeToExcellenceHub ?? 'Welcome to Excellence Hub!',
        message: l10n?.startFirstLesson ?? 'Start your first lesson today and earn XP.',
        color: AppTheme.primary,
      );
      return;
    }

    // Returning user on a new day — show motivational toast
    if (lastSeen != today) {
      final hour = DateTime.now().hour;
      final greeting = hour < 12
          ? l10n?.goodMorning ?? 'Good morning'
          : hour < 17
              ? l10n?.goodAfternoon ?? 'Good afternoon'
              : l10n?.goodEvening ?? 'Good evening';
      _showDashboardToast(
        icon: '🔥',
        title: '$greeting! ${l10n?.keepStreakAlive ?? 'Keep the streak alive.'}',
        message: l10n?.consistencyIsSuperpower ?? 'Your consistency is your superpower.',
        color: const Color(0xFFFF7043),
      );
    }
  }

  void _showDashboardToast({
    required String icon,
    required String title,
    required String message,
    required Color color,
  }) {
    if (!mounted) return;
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'toast',
      barrierColor: Colors.black.withOpacity(0.35),
      transitionDuration: const Duration(milliseconds: 350),
      transitionBuilder: (ctx, anim, _, child) => SlideTransition(
        position: Tween<Offset>(
                begin: const Offset(0, 0.18), end: Offset.zero)
            .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: FadeTransition(opacity: anim, child: child),
      ),
      pageBuilder: (ctx, _, __) => _DashboardToast(
        icon: icon,
        title: title,
        message: message,
        color: color,
        onDismiss: () => Navigator.of(ctx).pop(),
      ),
    );
  }

  void _startAutoRefresh() {
    // Check payment status every 60 seconds
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 60), (timer) {
      _refreshPaymentStatus();
    });
    // Session refresh timer removed to avoid continuous reloading
  }

  void _refreshPaymentStatus() {
    // Refresh user payments to check for status updates
    ref.read(paymentProvider.notifier).loadUserPayments();
    // Also refresh enrolled courses to update UI if payment was approved
    ref.invalidate(enrolledCoursesProvider);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoRefreshTimer?.cancel();
    _phraseTimer?.cancel();
    _animationController?.dispose();
    _searchController.dispose();
    _connectivitySubscription?.cancel();
    super.dispose();
  }

  void _initConnectivityListener() async {
    // Check initial connectivity state
    final initialResults = await Connectivity().checkConnectivity();
    final isInitiallyOffline = initialResults.isEmpty || initialResults.contains(ConnectivityResult.none);
    if (mounted) {
      setState(() {
        _isOffline = isInitiallyOffline;
      });
    }
    print('Initial offline state: $_isOffline');

    // Listen for connectivity changes
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
      final isNowOffline = results.isEmpty || results.contains(ConnectivityResult.none);
      print('Connectivity changed: offline=$isNowOffline');
      if (mounted) {
        setState(() {
          _isOffline = isNowOffline;
        });
      }
    });
  }

  Widget _buildOfflineBanner(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.orange.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.orange.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.wifi_off, color: Colors.orange, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'You\'re offline',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Some content may not be available. Go to Downloads to view offline content.',
                  style: TextStyle(
                    color: isDark ? Colors.white70 : Colors.black54,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: () => context.push('/downloads'),
            icon: const Icon(Icons.download, color: AppTheme.primaryGreen),
            label: const Text(
              'Downloads',
              style: TextStyle(color: AppTheme.primaryGreen),
            ),
          ),
        ],
      ),
    );
  }

  // Handle search submission with category filtering
  /// The signed-in learner when they have a learning path (class or Skills & Careers).
  User? get _pathUser {
    final u = ref.read(authProvider).user;
    return CoursesEntry.hasPath(u) ? u : null;
  }

  /// "S2" or "Skills & Careers", for the dashboard texts.
  String? get _pathName {
    final u = _pathUser;
    if (u == null) return null;
    return u.isSchoolTrack ? u.classLevel : 'Skills & Careers';
  }

  void _performSearch(String query) {
    final trimmedQuery = query.trim();

    // Allow search if either query is not empty OR a category is selected
    if (trimmedQuery.isEmpty && _selectedCategoryId == null) {
      return;
    }

    // Close keyboard before navigating
    FocusManager.instance.primaryFocus?.unfocus();

    // Close category dropdown if open
    if (_showCategoryDropdown) {
      setState(() => _showCategoryDropdown = false);
    }

    final extra = {
      'searchQuery': trimmedQuery.isEmpty ? null : trimmedQuery,
      'categoryId': _selectedCategoryId,
      'categoryName': _selectedCategoryName,
    };

    // Navigate and then clear after navigation completes
    context.push('/courses', extra: extra).then((_) {
      // Clear search after returning from courses screen
      if (mounted) {
        _searchController.clear();
        setState(() {
          _selectedCategoryId = null;
          _selectedCategoryName = null;
        });
      }
    });
  }

  // Trigger search with button tap
  // FIX #10: Removed duplicate _checkUserRole call from didUpdateWidget.
  // didChangeDependencies already handles re-checks; calling it from
  // didUpdateWidget too caused redundant checks on every widget rebuild.

  void _checkUserRole() async {
    if (!_hasCheckedRole) {
      final authState =
          ref.read(authProvider); // use read, not watch, outside build

      // Prevent onboarding redirect during initial auth restoration.
      // This avoids a bounce right after login when onboarding flags are not yet stable.
      if (authState.user != null && !authState.isLoading) {
        _hasCheckedRole = true;
        debugPrint(
            'DashboardScreen: Checking user role - ${authState.user?.role}');

        // School admins are restricted to their own layout; never allow them
        // into the student dashboard, even if they navigate there directly.
        if (authState.user?.role == 'school_admin' || authState.user?.role == 'parent') {
          final target = authState.user?.role == 'parent' ? '/parent' : '/school-admin/dashboard';
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) context.go(target);
          });
          return;
        }

        if (authState.user?.role == 'admin') {
          debugPrint(
              'DashboardScreen: Admin detected, redirecting to admin dashboard');
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) context.go('/admin');
          });
        } else if (authState.user?.role == 'instructor') {
          debugPrint(
              'DashboardScreen: Instructor detected, redirecting to teacher dashboard');
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) context.go('/teacher/dashboard');
          });
        } else {
          // Only redirect to a step whose info is actually missing; a user who
          // already gave name, interests and phone is never sent back.
          final nextStep = nextOnboardingRoute(authState.user!);
          if (nextStep != null) {
            debugPrint(
                'DashboardScreen: Onboarding incomplete, redirecting to $nextStep');
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) context.go(nextStep);
            });
          }
        }
      }
    }
  }

  // Content width scales with the window so wide desktop monitors aren't
  // left with a narrow column and huge unused side gutters, while still
  // capping line/card widths at a sane reading width on ultra-wide screens.
  double _dashboardContentMaxWidth(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    if (width >= 1700) return 1560;
    if (width >= 1400) return 1320;
    return 1180;
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider.select((state) => state.user));
    // Watched so the provider stays alive and refreshes with the dashboard.
    ref.watch(enrolledCoursesProvider);
    final userEnrollmentsAsync = ref.watch(userEnrollmentsProvider);

    final isMobile = ResponsiveBreakpoints.isMobile(context);
    final isDesktop = ResponsiveBreakpoints.isDesktop(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final double hPad = isMobile ? 16 : 28;

    final enrollments =
        userEnrollmentsAsync.valueOrNull ?? const <Enrollment>[];
    final enrollmentsLoading =
        userEnrollmentsAsync.isLoading && !userEnrollmentsAsync.hasValue;
    final enrolledCourses =
        enrollments.map((e) => e.course).whereType<Course>().toList();

    return Scaffold(
      backgroundColor: _Dx.canvas(isDark),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _refreshDashboard,
            displacement: 50,
            strokeWidth: 3,
            color: AppTheme.primary,
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: isDesktop
                      ? _buildDesktopGreeting(context, user, hPad)
                      : _buildPremiumHeader(context, user, hPad),
                ),
                if (_showCategoryDropdown && !_isOffline && _pathUser == null)
                  SliverToBoxAdapter(
                    child: _heroConstrained(
                      context,
                      hPad,
                      _buildCategoryDropdown(context),
                    ),
                  ),
                if (_isOffline)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _heroConstrained(
                          context, 0, _buildOfflineBanner(context)),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: isMobile ? 14 : 22)),
                SliverToBoxAdapter(
                  child: _heroConstrained(
                    context,
                    hPad,
                    _isOffline
                        ? const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              DownloadsSection(),
                              SizedBox(height: 40),
                            ],
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final wide = constraints.maxWidth >= 1000;
                              final main = _buildMainColumn(
                                context,
                                wide: wide,
                                enrollments: enrollments,
                                enrollmentsLoading: enrollmentsLoading,
                                enrolledCourses: enrolledCourses,
                              );
                              if (!wide) return main;
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: main),
                                  const SizedBox(width: 24),
                                  SizedBox(
                                    width: constraints.maxWidth >= 1300
                                        ? 360
                                        : 320,
                                    child: _buildRightRail(
                                      context,
                                      enrollments: enrollments,
                                      enrollmentsLoading: enrollmentsLoading,
                                      enrolledCourses: enrolledCourses,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
          // Floating Support Button
          const Positioned(
            right: 16,
            bottom: 16,
            child: SupportFloatingButton(),
          ),
        ],
      ),
    );
  }

  /// Everything in the primary reading column, top to bottom. On wide
  /// layouts the progress/upcoming/help blocks move to the right rail.
  Widget _buildMainColumn(
    BuildContext context, {
    required bool wide,
    required List<Enrollment> enrollments,
    required bool enrollmentsLoading,
    required List<Course> enrolledCourses,
  }) {
    final hasEnrollments = enrollments.isNotEmpty;
    final sectionGap =
        SizedBox(height: ResponsiveBreakpoints.isMobile(context) ? 18 : 24);
    // Started (or enrolled) students get their current course as the hero;
    // the generic "Build Skills" banner is only for those with nothing to resume.
    final current = _currentEnrollment(enrollments);
    final otherEnrollments =
        enrollments.where((e) => e.id != current?.id).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _reveal(
          0,
          enrollmentsLoading
              ? _buildHeroPlaceholder(context, wide: wide)
              : current != null
                  ? _buildContinueHero(context, current, wide: wide)
                  : _buildNextStepBanner(context, wide: wide),
        ),
        // Next upcoming/live session sits right under the hero; collapses
        // to nothing when there isn't one.
        if (hasEnrollments)
          _reveal(1, _buildNextSessionSection(context, enrolledCourses)),
        if (hasEnrollments) ...[
          if (otherEnrollments.any((e) => e.course != null)) ...[
            sectionGap,
            _reveal(
                2, _buildMyLearning(context, otherEnrollments, wide: wide)),
          ],
          _buildUpcomingStudySessions(context),
          if (!wide) ...[
            sectionGap,
            _reveal(3, _buildQuickStats(context, enrollments)),
          ],
        ],
        // Recommended/Popular carousels were removed to keep the dashboard
        // focused; this single entry point leads to the full catalogue.
        sectionGap,
        _buildBrowseCoursesCard(context),
        if (!wide) ...[
          sectionGap,
          _buildUpdateInterestsCard(context),
          const SizedBox(height: 14),
        ],
        sectionGap,
        const DownloadsSection(),
        const SizedBox(height: 28),
        if (ref.watch(authProvider.notifier).isAdmin)
          _buildAdminAccessButton(context),
        const SizedBox(height: 72),
      ],
    );
  }

  Widget _buildRightRail(
    BuildContext context, {
    required List<Enrollment> enrollments,
    required bool enrollmentsLoading,
    required List<Course> enrolledCourses,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _reveal(
          1,
          _buildProgressPanel(context, enrollments, loading: enrollmentsLoading),
        ),
        _buildUpcomingRail(context, enrolledCourses),
        const SizedBox(height: 18),
        _buildUpdateInterestsCard(context),
        const SizedBox(height: 14),
        const SizedBox(height: 18),
        _buildHelpCard(context),
      ],
    );
  }

  /// Staggered fade-and-rise for the first blocks of the page, driven by the
  /// screen's one-second intro controller.
  Widget _reveal(int index, Widget child) {
    final controller = _animationController;
    if (controller == null) return child;
    final start = (index * 0.12).clamp(0.0, 0.6);
    final animation = CurvedAnimation(
      parent: controller,
      curve: Interval(start, (start + 0.55).clamp(0.0, 1.0),
          curve: Curves.easeOutCubic),
    );
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.06),
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    return hour < 12
        ? (l10n?.goodMorning ?? 'Good morning')
        : hour < 17
            ? (l10n?.goodAfternoon ?? 'Good afternoon')
            : (l10n?.goodEvening ?? 'Good evening');
  }

  String _displayName(dynamic user) {
    final rawName = (user?.fullName as String?)?.trim();
    return (rawName == null || rawName.isEmpty) ? 'Student' : rawName;
  }

  // ===========================================================================
  // HERO (phones & tablets)
  // Deep emerald band with layered hills, identity, actions — and the search
  // bar floating across its lower edge.
  // ===========================================================================

  Widget _buildPremiumHeader(BuildContext context, dynamic user, double hPad) {
    final isMobile = ResponsiveBreakpoints.isMobile(context);
    final isSmall = ResponsiveBreakpoints.isSmallMobile(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topInset = MediaQuery.of(context).padding.top;
    final showSearch = !_isOffline;
    const double searchHeight = 54;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Stack(
        children: [
          // Backdrop stops half-way down the search bar.
          Positioned.fill(
            bottom: showSearch ? searchHeight / 2 : 0,
            child: ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(bottom: Radius.circular(28)),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? const [Color(0xFF042F23), Color(0xFF053B2C)]
                        : const [_Dx.forest, _Dx.pine],
                  ),
                ),
                child: const CustomPaint(painter: _HeroHillsPainter()),
              ),
            ),
          ),
          Column(
            children: [
              SizedBox(height: topInset + (isMobile ? 14 : 20)),
              // --- Identity + actions, one calm row ------------------------
              _heroConstrained(
                context,
                hPad,
                Row(
                  children: [
                    _buildHeroAvatar(
                      context,
                      user,
                      isSmall ? 50 : 58,
                      opensMenu: isMobile,
                    ),
                    SizedBox(width: isSmall ? 12 : 14),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => context.go('/profile'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _greeting(),
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.72),
                                fontSize: isSmall ? 12 : 13,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.1,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _titleCase(_displayName(user)),
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: isSmall ? 18 : 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                height: 1.15,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _buildHeroNotificationButton(context),
                    const SizedBox(width: 8),
                    _buildLanguageSwitcher(),
                  ],
                ),
              ),
              SizedBox(height: showSearch ? 24 : 28),
              if (showSearch)
                _heroConstrained(
                  context,
                  hPad,
                  SizedBox(
                    height: searchHeight,
                    child: _buildModernSearchBar(context, inset: false),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// "tuyizere dieudonne" -> "Tuyizere Dieudonne".
  String _titleCase(String name) => name
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .map((p) => p[0].toUpperCase() + p.substring(1).toLowerCase())
      .join(' ');

  /// Avatar on the dark hero: photo or initials inside a hairline ring. On
  /// phones it opens the navigation drawer (a small menu badge says so).
  Widget _buildHeroAvatar(BuildContext context, dynamic user, double size,
      {bool opensMenu = false}) {
    final picture = user?.profilePicture as String?;
    final hasPicture = picture != null && picture.isNotEmpty;

    return Tooltip(
      message: opensMenu ? 'Menu' : 'Profile',
      child: GestureDetector(
        onTap: () => opensMenu
            ? Scaffold.of(context).openDrawer()
            : context.go('/profile'),
        child: SizedBox(
          width: size + 4,
          height: size + 4,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: size,
                height: size,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: Colors.white.withOpacity(0.85), width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: _Dx.mintGlow.withOpacity(0.25),
                      blurRadius: 14,
                    ),
                  ],
                ),
                child: ClipOval(
                  child: hasPicture
                      ? NetworkImageWidget(imageUrl: picture, fit: BoxFit.cover)
                      : Container(
                          color: Colors.white.withOpacity(0.14),
                          alignment: Alignment.center,
                          child: Text(
                            _initialsFor(user?.fullName as String?),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: size * 0.34,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                ),
              ),
              if (opensMenu)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: _Dx.forest, width: 2),
                    ),
                    child: const Icon(Icons.menu_rounded,
                        size: 11, color: _Dx.forest),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // DESKTOP GREETING
  // The shell already shows brand, notifications and avatar, so desktop gets a
  // calm greeting line with search beside it instead of the coloured band.
  // ===========================================================================

  Widget _buildDesktopGreeting(BuildContext context, dynamic user, double hPad) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final firstName = _displayName(user).split(' ').first;

    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: _heroConstrained(
        context,
        hPad,
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_greeting()}, $firstName',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.9,
                      color: _Dx.text(isDark),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    child: Text(
                      _motivationalPhrases[_phraseIndex],
                      key: ValueKey(_phraseIndex),
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: _Dx.sub(isDark),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            if (!_isOffline) ...[
              const SizedBox(width: 24),
              SizedBox(
                width: 420,
                height: 52,
                child: _buildModernSearchBar(context, inset: false),
              ),
            ],
            const SizedBox(width: 12),
            _buildLanguageSwitcher(onDark: false),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // "YOUR NEXT STEP" BANNER
  // ===========================================================================

  Widget _buildNextStepBanner(BuildContext context, {required bool wide}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSmall = ResponsiveBreakpoints.isSmallMobile(context);
    final isMobile = ResponsiveBreakpoints.isMobile(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // Text keeps the left ~58%; the illustration owns the rest.
        final artWidth = width * (wide ? 0.40 : 0.42);

        return Container(
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(wide ? 28 : 24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [Color(0xFF0E2B23), Color(0xFF0B1F1C), Color(0xFF0C1A26)]
                  : const [Color(0xFFF1FBF6), Color(0xFFE6F6EE), Color(0xFFD9F1E5)],
            ),
            border: Border.all(
              color: isDark
                  ? _Dx.jade.withOpacity(0.22)
                  : const Color(0xFFCDEBDC),
            ),
            boxShadow: _Dx.shadow(isDark),
          ),
          child: Stack(
            children: [
              // Soft organic blobs behind the art.
              Positioned(
                right: -artWidth * 0.25,
                bottom: -artWidth * 0.35,
                child: Container(
                  width: artWidth * 1.15,
                  height: artWidth * 1.15,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _Dx.jade.withOpacity(isDark ? 0.16 : 0.12),
                  ),
                ),
              ),
              Positioned(
                right: artWidth * 0.55,
                top: -40,
                child: Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(isDark ? 0.03 : 0.55),
                  ),
                ),
              ),
              Positioned(
                right: wide ? 8 : -6,
                bottom: 0,
                top: wide ? 14 : 22,
                width: artWidth,
                child: Image.asset(
                  'assets/course_app.webp',
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomRight,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  wide ? 32 : (isSmall ? 16 : 20),
                  wide ? 30 : (isSmall ? 18 : 20),
                  artWidth - (wide ? 10 : 18),
                  wide ? 30 : (isSmall ? 18 : 20),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: _Dx.jade.withOpacity(isDark ? 0.22 : 0.13),
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: Text(
                        'Your Next Step',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: isDark ? _Dx.mintGlow : _Dx.emerald,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                    SizedBox(height: wide ? 14 : 12),
                    Text(
                      _pathUser?.isSchoolTrack == true
                          ? 'Start learning\n${_pathUser!.classLevel} subjects'
                          : _pathUser?.isSkillsTrack == true
                              ? 'Grow your skills,\nstep by step'
                              : 'Build Skills,\nGet Opportunities',
                      style: TextStyle(
                        fontSize: wide ? 34 : (isSmall ? 20 : (isMobile ? 23 : 28)),
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                        letterSpacing: wide ? -1.1 : -0.7,
                        color: _Dx.text(isDark),
                      ),
                    ),
                    SizedBox(height: wide ? 12 : 9),
                    Text(
                      _pathUser?.isSchoolTrack == true
                          ? 'Your ${_pathUser!.classLevel} courses are ready. The first lesson of every subject is free.'
                          : _pathUser?.isSkillsTrack == true
                              ? 'Languages, tech, business and careers. Try the first lesson of any course for free.'
                              : 'Access quality courses, live sessions and career support — all in one place.',
                      style: TextStyle(
                        fontSize: wide ? 15 : (isSmall ? 12 : 13),
                        height: 1.45,
                        fontWeight: FontWeight.w500,
                        color: _Dx.sub(isDark),
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: wide ? 22 : 16),
                    _buildPillButton(
                      label: _pathName != null ? 'See $_pathName courses' : (l10n?.browseCourses ?? 'Explore Courses'),
                      icon: Icons.arrow_forward_rounded,
                      compact: !wide,
                      onTap: () => context.push('/courses'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The course the hero should resume: the most recently active course in
  /// progress, else the newest one not started yet. Null when every course is
  /// finished (or there are none) — then the generic banner shows instead.
  Enrollment? _currentEnrollment(List<Enrollment> enrollments) {
    final withCourse = enrollments.where((e) => e.course != null);
    final inProgress = withCourse
        .where((e) => e.progress > 0 && e.progress < 100)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (inProgress.isNotEmpty) return inProgress.first;
    final notStarted = withCourse.where((e) => e.progress <= 0).toList()
      ..sort((a, b) => b.enrollmentDate.compareTo(a.enrollmentDate));
    return notStarted.isNotEmpty ? notStarted.first : null;
  }

  /// Hero for students already enrolled: their current course, how far they
  /// are, and one button straight back into it.
  Widget _buildContinueHero(BuildContext context, Enrollment enrollment,
      {required bool wide}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSmall = ResponsiveBreakpoints.isSmallMobile(context);
    final course = enrollment.course!;
    final percent = enrollment.progress.clamp(0, 100).toInt();
    final notStarted = percent == 0;
    final categoryName = (course.category?['name'] as String?)?.trim();
    final hasThumb = course.thumbnail != null && course.thumbnail!.isNotEmpty;
    final accent = isDark ? _Dx.mintGlow : _Dx.emerald;
    void open() =>
        CourseNavigationUtils.navigateToCourseWithContext(context, ref, course);

    final thumbnail = SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasThumb)
            NetworkImageWidget(imageUrl: course.thumbnail!, fit: BoxFit.cover)
          else
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [_Dx.pine, _Dx.forest],
                ),
              ),
              child: Icon(Icons.menu_book_rounded,
                  color: Colors.white.withOpacity(0.35), size: 44),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black.withOpacity(0.25)],
                stops: const [0.6, 1],
              ),
            ),
          ),
        ],
      ),
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: _Dx.jade.withOpacity(isDark ? 0.22 : 0.13),
            borderRadius: BorderRadius.circular(30),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                notStarted ? Icons.flag_rounded : Icons.history_rounded,
                size: 13,
                color: accent,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  notStarted
                      ? (l10n?.dashReadyToStart ?? 'Ready when you are')
                      : (l10n?.dashPickUpWhereLeft ??
                          'Pick up where you left off'),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: wide ? 14 : 12),
        if (categoryName != null && categoryName.isNotEmpty) ...[
          Text(
            categoryName,
            style: TextStyle(
              fontSize: wide ? 13 : 12,
              fontWeight: FontWeight.w500,
              color: _Dx.sub(isDark),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
        ],
        Text(
          course.title,
          style: TextStyle(
            fontSize: wide ? 28 : (isSmall ? 18 : 20),
            fontWeight: FontWeight.w800,
            height: 1.15,
            letterSpacing: wide ? -0.9 : -0.5,
            color: _Dx.text(isDark),
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        SizedBox(height: wide ? 16 : 12),
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  children: [
                    Container(
                      height: 10,
                      color: isDark
                          ? Colors.white.withOpacity(0.10)
                          : Colors.white.withOpacity(0.85),
                    ),
                    FractionallySizedBox(
                      widthFactor: percent / 100,
                      child: Container(
                        height: 10,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          gradient: LinearGradient(
                            colors: isDark
                                ? const [Color(0xFF10B981), _Dx.mintGlow]
                                : const [Color(0xFF10B981), _Dx.emerald],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '$percent%',
              style: TextStyle(
                fontSize: wide ? 18 : 16,
                fontWeight: FontWeight.w800,
                color: accent,
              ),
            ),
          ],
        ),
        SizedBox(height: wide ? 20 : 16),
        SizedBox(
          width: double.infinity,
          child: _buildPillButton(
            label: notStarted
                ? (l10n?.startLearning ?? 'Start Learning')
                : (l10n?.continueLearning ?? 'Continue Learning'),
            icon: Icons.play_arrow_rounded,
            compact: !wide,
            onTap: open,
          ),
        ),
      ],
    );

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(wide ? 28 : 24),
      child: InkWell(
        onTap: open,
        borderRadius: BorderRadius.circular(wide ? 28 : 24),
        child: Ink(
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(wide ? 28 : 24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [Color(0xFF0F3A2D), Color(0xFF0B2620), Color(0xFF0B1B26)]
                  : const [Color(0xFFF1FBF6), Color(0xFFE6F6EE), Color(0xFFD9F1E5)],
            ),
            border: Border.all(
              color: isDark
                  ? _Dx.jade.withOpacity(0.35)
                  : const Color(0xFFCDEBDC),
            ),
            boxShadow: [
              ..._Dx.shadow(isDark),
              if (isDark)
                BoxShadow(
                  color: _Dx.jade.withOpacity(0.14),
                  blurRadius: 30,
                  spreadRadius: -4,
                ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // The image owns the right side, flush to the card's edge, with
              // a curved emerald-rimmed left edge.
              final artWidth = constraints.maxWidth * 0.40;
              final pad = wide ? 26.0 : (isSmall ? 14.0 : 18.0);
              return ClipRRect(
                borderRadius: BorderRadius.circular(wide ? 27 : 23),
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      right: 0,
                      bottom: 0,
                      width: artWidth,
                      child: CustomPaint(
                        foregroundPainter: _HeroArcRimPainter(
                            color: isDark ? _Dx.mintGlow : _Dx.jade),
                        child: ClipPath(
                          clipper: const _HeroArcClipper(),
                          child: thumbnail,
                        ),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: wide ? 230 : 190),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                            pad, pad + 2, artWidth + 10, pad + 2),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: 1,
                          child: details,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// Same footprint as the hero, shown while enrollments load so returning
  /// students don't see the "get started" banner flash first.
  Widget _buildHeroPlaceholder(BuildContext context, {required bool wide}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: wide ? 250 : 210,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(wide ? 28 : 24),
        color: isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFE9F3EE),
      ),
    );
  }

  /// The dashboard's primary button: a deep emerald pill with a trailing icon.
  Widget _buildPillButton({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool compact = false,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(40),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_Dx.emerald, _Dx.forest],
        ),
        boxShadow: [
          BoxShadow(
            color: _Dx.forest.withOpacity(0.30),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(40),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 16 : 22,
              vertical: compact ? 11 : 14,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Shrink rather than truncate when space is tight.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 13 : 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(icon, color: Colors.white, size: compact ? 17 : 19),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A single, clear entry point to the full course catalogue.
  Widget _buildBrowseCoursesCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSmall = ResponsiveBreakpoints.isSmallMobile(context);

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _pathName != null ? 'More $_pathName courses' : 'Looking for more courses?',
          style: TextStyle(
            fontSize: isSmall ? 15 : 17,
            fontWeight: FontWeight.w800,
            color: _Dx.text(isDark),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _pathUser?.isSchoolTrack == true
              ? 'Every ${_pathUser!.classLevel} subject, and the ${LearningPath.bandName(_pathUser!.classLevel!)} pack for all of them.'
              : _pathUser?.isSkillsTrack == true
                  ? 'Find your next course in your topics.'
                  : 'Browse the full catalogue and find your next course.',
          style: TextStyle(
            fontSize: isSmall ? 12.5 : 13.5,
            height: 1.4,
            fontWeight: FontWeight.w500,
            color: _Dx.sub(isDark),
          ),
        ),
      ],
    );

    final button = _buildPillButton(
      label: _pathName != null ? 'See $_pathName courses' : 'View Other Courses',
      icon: Icons.arrow_forward_rounded,
      compact: isSmall,
      onTap: () => context.push('/courses'),
    );

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isSmall ? 16 : 20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111C24) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? _Dx.jade.withOpacity(0.22) : const Color(0xFFCDEBDC),
        ),
        boxShadow: _Dx.shadow(isDark),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final icon = Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: _Dx.jade.withOpacity(isDark ? 0.22 : 0.13),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.explore_rounded,
                color: isDark ? _Dx.mintGlow : _Dx.emerald),
          );
          // Stack the button under the text on narrow screens.
          if (constraints.maxWidth < 480) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    icon,
                    const SizedBox(width: 14),
                    Expanded(child: text),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(width: double.infinity, child: button),
              ],
            );
          }
          return Row(
            children: [
              icon,
              const SizedBox(width: 16),
              Expanded(child: text),
              const SizedBox(width: 16),
              button,
            ],
          );
        },
      ),
    );
  }

  // ===========================================================================
  // MY LEARNING
  // ===========================================================================

  Widget _buildMyLearning(BuildContext context, List<Enrollment> enrollments,
      {required bool wide}) {
    // In-progress courses first, then not-started, then completed.
    int rank(Enrollment e) =>
        e.progress >= 100 ? 2 : (e.progress > 0 ? 0 : 1);
    final ordered = enrollments.where((e) => e.course != null).toList()
      ..sort((a, b) => rank(a).compareTo(rank(b)));
    if (ordered.isEmpty) return const SizedBox.shrink();
    final visible = ordered.take(wide ? 2 : 1).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          title: l10n?.myLearning ?? 'My Learning',
          icon: Icons.menu_book_rounded,
          color: _Dx.jade,
          onSeeAll: () => context.push('/my-courses'),
          seeAllLabel: 'View All',
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < visible.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _buildLearningCard(context, visible[i]),
        ],
      ],
    );
  }

  Widget _buildLearningCard(BuildContext context, Enrollment enrollment) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSmall = ResponsiveBreakpoints.isSmallMobile(context);
    final isMobile = ResponsiveBreakpoints.isMobile(context);
    final course = enrollment.course!;
    final percent = enrollment.progress.clamp(0, 100).toInt();
    final isCompleted = percent >= 100;
    final isNotStarted = percent == 0;
    final categoryName = (course.category?['name'] as String?)?.trim();
    final hasThumb = course.thumbnail != null && course.thumbnail!.isNotEmpty;
    final thumbW = isSmall ? 104.0 : (isMobile ? 124.0 : 148.0);
    final thumbH = isSmall ? 84.0 : (isMobile ? 96.0 : 104.0);

    final (badgeLabel, badgeColor) = isCompleted
        ? (l10n?.completed ?? 'Completed', const Color(0xFF2563EB))
        : isNotStarted
            ? (l10n?.notStarted ?? 'Not Started', const Color(0xFFEA580C))
            : ('In Progress', _Dx.jade);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: () => CourseNavigationUtils.navigateToCourseWithContext(
            context, ref, course),
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: EdgeInsets.all(isSmall ? 10 : 12),
          decoration: BoxDecoration(
            color: _Dx.surface(isDark),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: _Dx.line(isDark)),
            boxShadow: _Dx.shadow(isDark),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  width: thumbW,
                  height: thumbH,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (hasThumb)
                        NetworkImageWidget(
                            imageUrl: course.thumbnail!, fit: BoxFit.cover)
                      else
                        Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF1E3A8A), Color(0xFF0F172A)],
                            ),
                          ),
                          child: Icon(Icons.code_rounded,
                              color: Colors.white.withOpacity(0.8), size: 30),
                        ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withOpacity(0.25),
                              Colors.transparent,
                            ],
                            stops: const [0, 0.5],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 7,
                        top: 7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: badgeColor,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            badgeLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: isSmall ? 12 : 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (categoryName != null && categoryName.isNotEmpty) ...[
                      Text(
                        categoryName,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: _Dx.sub(isDark),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                    ],
                    Text(
                      course.title,
                      style: TextStyle(
                        fontSize: isSmall ? 14 : 16,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                        letterSpacing: -0.3,
                        color: _Dx.text(isDark),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Stack(
                              children: [
                                Container(
                                  height: 7,
                                  color: isDark
                                      ? Colors.white.withOpacity(0.08)
                                      : const Color(0xFFE8EEF0),
                                ),
                                FractionallySizedBox(
                                  widthFactor: percent / 100,
                                  child: Container(
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [_Dx.emerald, Color(0xFF10B981)],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '$percent%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: isDark ? _Dx.mintGlow : _Dx.emerald,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(width: isSmall ? 6 : 10),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _Dx.jade.withOpacity(isDark ? 0.22 : 0.10),
                  border: Border.all(
                      color: _Dx.jade.withOpacity(isDark ? 0.35 : 0.18)),
                ),
                child: Icon(
                  isCompleted
                      ? Icons.replay_rounded
                      : Icons.chevron_right_rounded,
                  color: isDark ? _Dx.mintGlow : _Dx.emerald,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // LIVE SESSIONS
  // ===========================================================================

  /// Cached so rebuilds don't refetch — only a change of enrolled courses does.
  Future<List<LiveSession>> _sessionsFutureFor(List<Course> enrolledCourses) {
    final courseIds = enrolledCourses.map((c) => c.id).toList();
    if (_upcomingSessionsFuture == null ||
        !_listEquals(courseIds, _lastEnrolledCourseIds)) {
      _lastEnrolledCourseIds = List<String>.from(courseIds);
      _upcomingSessionsFuture =
          _fetchUpcomingSessionsForCourses(enrolledCourses);
    }
    return _upcomingSessionsFuture!;
  }

  bool _sessionIsLiveNow(LiveSession session) =>
      session.isLive && !session.calculatedEndTime.isBefore(DateTime.now());

  String _friendlySessionTime(DateTime when) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final local = when.toLocal();
    final now = DateTime.now();
    final dayDiff = DateTime(local.year, local.month, local.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final time =
        '$hour:${local.minute.toString().padLeft(2, '0')} ${local.hour < 12 ? 'AM' : 'PM'}';
    if (dayDiff == 0) return 'Today, $time';
    if (dayDiff == 1) return 'Tomorrow, $time';
    if (dayDiff == -1) return 'Yesterday, $time';
    return '${weekdays[local.weekday - 1]}, ${months[local.month - 1]} ${local.day} · $time';
  }

  /// The single next session, featured — with a join button once it's live.
  Widget _buildNextSessionSection(
      BuildContext context, List<Course> enrolledCourses) {
    if (enrolledCourses.isEmpty) return const SizedBox.shrink();

    return FutureBuilder<List<LiveSession>>(
      future: _sessionsFutureFor(enrolledCourses),
      builder: (context, snapshot) {
        final sessions = snapshot.data ?? const <LiveSession>[];
        if (sessions.isEmpty) return const SizedBox.shrink();
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final isSmall = ResponsiveBreakpoints.isSmallMobile(context);
        final session = sessions.first;
        final isLive = _sessionIsLiveNow(session);
        final accent = isLive ? const Color(0xFFDC2626) : _Dx.jade;
        final courseTitle = session.course?['title'] as String? ?? '';

        return Padding(
          padding: const EdgeInsets.only(top: 18),
          child: Container(
            padding: EdgeInsets.all(isSmall ? 14 : 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isLive
                    ? (isDark
                        ? const [Color(0xFF2A0F12), Color(0xFF1A0F14)]
                        : const [Color(0xFFFFF5F5), Color(0xFFFFECEC)])
                    : (isDark
                        ? const [Color(0xFF0E2A22), Color(0xFF0D1F22)]
                        : const [Color(0xFFF2FBF6), Color(0xFFE7F6EE)]),
              ),
              border: Border.all(
                color: accent.withOpacity(isDark ? 0.30 : 0.18),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: isSmall ? 48 : 54,
                      height: isSmall ? 48 : 54,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _Dx.surface(isDark),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withOpacity(0.18),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Icon(
                        isLive
                            ? Icons.videocam_rounded
                            : Icons.event_available_rounded,
                        color: accent,
                        size: isSmall ? 22 : 25,
                      ),
                    ),
                    SizedBox(width: isSmall ? 12 : 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (isLive) ...[
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Flexible(
                                child: Text(
                                  isLive ? 'Live now' : 'Next Live Session',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isLive ? accent : _Dx.sub(isDark),
                                  ),
                                  maxLines: 1,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            session.title,
                            style: TextStyle(
                              fontSize: isSmall ? 14 : 15.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                              color: _Dx.text(isDark),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Icon(Icons.schedule_rounded,
                                  size: 14, color: _Dx.sub(isDark)),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  courseTitle.isNotEmpty
                                      ? '${_friendlySessionTime(session.scheduledAt)} · $courseTitle'
                                      : _friendlySessionTime(session.scheduledAt),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: _Dx.sub(isDark),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (isLive)
                      FilledButton(
                        onPressed: () => _joinStudentSession(context, session),
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          shape: const StadiumBorder(),
                          padding: EdgeInsets.symmetric(
                              horizontal: isSmall ? 16 : 22, vertical: 12),
                          textStyle: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        child: const Text('Join'),
                      )
                    else
                      OutlinedButton(
                        onPressed: () => context.push('/upcoming-sessions'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: isDark ? _Dx.mintGlow : _Dx.emerald,
                          side: BorderSide(
                              color: _Dx.jade.withOpacity(isDark ? 0.5 : 0.35)),
                          shape: const StadiumBorder(),
                          padding: EdgeInsets.symmetric(
                              horizontal: isSmall ? 12 : 18, vertical: 11),
                          textStyle: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        child: const Text('Details'),
                      ),
                  ],
                ),
                if (!isLive) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      LiveSessionCountdown(
                        scheduledAt: session.scheduledAt,
                        durationMinutes: session.duration,
                        isLive: session.isLive,
                        compact: true,
                      ),
                      const Spacer(),
                      if (sessions.length > 1)
                        InkWell(
                          onTap: () => context.push('/upcoming-sessions'),
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 2),
                            child: Text(
                              '+${sessions.length - 1} more',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isDark ? _Dx.mintGlow : _Dx.emerald,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// Right-rail list of the next few sessions (wide layouts only).
  Widget _buildUpcomingRail(BuildContext context, List<Course> enrolledCourses) {
    if (enrolledCourses.isEmpty) return const SizedBox.shrink();

    return FutureBuilder<List<LiveSession>>(
      future: _sessionsFutureFor(enrolledCourses),
      builder: (context, snapshot) {
        final sessions = snapshot.data ?? const <LiveSession>[];
        if (sessions.isEmpty) return const SizedBox.shrink();
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return Padding(
          padding: const EdgeInsets.only(top: 18),
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
            decoration: _Dx.panel(isDark),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  context,
                  title: 'Upcoming',
                  icon: Icons.event_rounded,
                  color: _Dx.jade,
                  onSeeAll: () => context.push('/upcoming-sessions'),
                  seeAllLabel: 'View All',
                  compact: true,
                ),
                const SizedBox(height: 12),
                for (final session in sessions.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _buildUpcomingRow(context, session),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildUpcomingRow(BuildContext context, LiveSession session) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isLive = _sessionIsLiveNow(session);
    final accent = isLive ? const Color(0xFFDC2626) : _Dx.jade;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => isLive
            ? _joinStudentSession(context, session)
            : context.push('/upcoming-sessions'),
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _Dx.surface(isDark),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _Dx.line(isDark)),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withOpacity(isDark ? 0.2 : 0.1),
                ),
                child: Icon(
                  isLive ? Icons.videocam_rounded : Icons.video_call_rounded,
                  color: accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isLive ? 'Live now' : 'Live Session',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      session.title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _Dx.text(isDark),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _friendlySessionTime(session.scheduledAt),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: _Dx.sub(isDark),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // PROGRESS & STATS
  // ===========================================================================

  ({int enrolled, int completed, double average}) _learningStats(
      List<Enrollment> enrollments) {
    final completed = enrollments.where((e) => e.progress >= 100).length;
    final average = enrollments.isEmpty
        ? 0.0
        : enrollments.fold(0.0, (sum, e) => sum + e.progress) /
            enrollments.length;
    return (
      enrolled: enrollments.length,
      completed: completed,
      average: average.clamp(0.0, 100.0),
    );
  }

  /// Mobile/tablet: three tinted tiles under the learning blocks.
  Widget _buildQuickStats(BuildContext context, List<Enrollment> enrollments) {
    final isSmall = ResponsiveBreakpoints.isSmallMobile(context);
    final stats = _learningStats(enrollments);

    // Each tile: icon, value, label, and a bold two-stop gradient.
    final items = [
      (Icons.menu_book_rounded, '${stats.enrolled}',
          l10n?.enrolled ?? 'Enrolled',
          const [Color(0xFF10B981), Color(0xFF047857)]),
      (Icons.verified_rounded, '${stats.completed}',
          l10n?.completed ?? 'Completed',
          const [Color(0xFF3B82F6), Color(0xFF1D4ED8)]),
      (Icons.emoji_events_rounded, '${stats.average.toInt()}%',
          'Avg. Progress',
          const [Color(0xFFA855F7), Color(0xFF6D28D9)]),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          title: 'Quick Stats',
          icon: Icons.bar_chart_rounded,
          color: _Dx.jade,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) SizedBox(width: isSmall ? 8 : 10),
              Expanded(
                child: _buildStatTile(
                  context,
                  icon: items[i].$1,
                  value: items[i].$2,
                  label: items[i].$3,
                  colors: items[i].$4,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildStatTile(
    BuildContext context, {
    required IconData icon,
    required String value,
    required String label,
    required List<Color> colors,
  }) {
    final isSmall = ResponsiveBreakpoints.isSmallMobile(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.last.withOpacity(0.30),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Soft decorative circle for depth.
          Positioned(
            right: -18,
            top: -18,
            child: Container(
              width: 70,
              height: 70,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withOpacity(0.12),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(isSmall ? 12 : 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withOpacity(0.22),
                  ),
                  child: Icon(icon, size: 19, color: Colors.white),
                ),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: isSmall ? 20 : 23,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: isSmall ? 10.5 : 11.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withOpacity(0.92),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Right-rail progress card: average progress ring + the three headline
  /// numbers.
  Widget _buildProgressPanel(BuildContext context, List<Enrollment> enrollments,
      {required bool loading}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final stats = _learningStats(enrollments);
    final value = loading ? '—' : null;

    Widget stat(IconData icon, String number, String label, Color color) {
      return Expanded(
        child: Column(
          children: [
            Icon(icon,
                size: 20,
                color: isDark ? Color.lerp(color, Colors.white, 0.3) : color),
            const SizedBox(height: 8),
            Text(
              value ?? number,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: _Dx.text(isDark),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 11, color: _Dx.sub(isDark)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      );
    }

    Widget divider() => Container(
          width: 1,
          height: 46,
          color: _Dx.line(isDark),
        );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _Dx.panel(isDark),
      child: Column(
        children: [
          Row(
            children: [
              SizedBox(
                width: 92,
                height: 92,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: stats.average / 100),
                  duration: const Duration(milliseconds: 1200),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, _) => CustomPaint(
                    painter: _ProgressRingPainter(
                      value: t,
                      track: isDark
                          ? Colors.white.withOpacity(0.08)
                          : const Color(0xFFE6F2EC),
                    ),
                    child: Center(
                      child: Text(
                        value ?? '${(t * 100).round()}%',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          color: _Dx.text(isDark),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n?.yourProgress ?? 'Your Progress',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: _Dx.text(isDark),
                      ),
                    ),
                    const SizedBox(height: 4),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 450),
                      child: Text(
                        _motivationalPhrases[_phraseIndex],
                        key: ValueKey(_phraseIndex),
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: _Dx.sub(isDark),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () => context.push('/my-courses'),
                      borderRadius: BorderRadius.circular(6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'View Details',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isDark ? _Dx.mintGlow : _Dx.emerald,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.arrow_forward_rounded,
                              size: 15,
                              color: isDark ? _Dx.mintGlow : _Dx.emerald),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: isDark
                  ? Colors.white.withOpacity(0.03)
                  : const Color(0xFFF7FAF8),
              border: Border.all(color: _Dx.line(isDark)),
            ),
            child: Row(
              children: [
                stat(Icons.menu_book_rounded, '${stats.enrolled}',
                    l10n?.enrolled ?? 'Enrolled', _Dx.jade),
                divider(),
                stat(Icons.verified_rounded, '${stats.completed}',
                    l10n?.completed ?? 'Completed', const Color(0xFF2563EB)),
                divider(),
                stat(Icons.bar_chart_rounded, '${stats.average.toInt()}%',
                    'Avg. Progress', const Color(0xFF7C3AED)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHelpCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF0E2A22), Color(0xFF0D1F22)]
              : const [Color(0xFFF2FBF6), Color(0xFFE5F5EC)],
        ),
        border: Border.all(color: _Dx.jade.withOpacity(isDark ? 0.25 : 0.15)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _Dx.surface(isDark),
            ),
            child: const Icon(Icons.support_agent_rounded,
                color: _Dx.jade, size: 23),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Need help?',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: _Dx.text(isDark),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Our team is here to support you.',
                  style: TextStyle(fontSize: 12, color: _Dx.sub(isDark)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildPillButton(
            label: 'Contact',
            icon: Icons.arrow_forward_rounded,
            compact: true,
            onTap: () => _showContactInfoDialog(context),
          ),
        ],
      ),
    );
  }

  // FIX #6: Extracted refresh logic into a dedicated method to cleanly
  // discard provider refresh futures without the warning-suppression no-op pattern.
  Future<void> _refreshDashboard() async {
    if (_isRefreshing) return; // Prevent concurrent refreshes

    setState(() => _isRefreshing = true);

    try {
      // Invalidate all dashboard data providers to trigger fresh fetch
      ref.invalidate(enrolledCoursesProvider);
      ref.invalidate(userEnrollmentsProvider);

      // Wait for the providers to reload
      await Future.wait([
        ref.read(enrolledCoursesProvider.future),
        ref.read(userEnrollmentsProvider.future),
      ]);
    } catch (e) {
      debugPrint('DashboardScreen: Error during refresh: $e');
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  /// Centres hero content and caps it at the shared dashboard width so the
  /// layout also reads well on tablets and desktop.
  Widget _heroConstrained(BuildContext context, double hPad, Widget child) {
    return Center(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: _dashboardContentMaxWidth(context)),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: child,
        ),
      ),
    );
  }

  Widget _buildHeroNotificationButton(BuildContext context) {
    return Consumer(
      builder: (context, ref, child) {
        final notifications = ref.watch(notificationProvider).notifications;
        final unreadCount = notifications.where((n) => !n.isRead).length;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            _buildHeroIconButton(
              icon: unreadCount > 0
                  ? Icons.notifications_active_rounded
                  : Icons.notifications_outlined,
              tooltip: l10n?.notifications ?? 'Notifications',
              onTap: () {
                PushNotificationService.clearNotifications();
                context.push('/notifications');
              },
            ),
            if (unreadCount > 0)
              Positioned(
                right: 0,
                top: 0,
                child: Container(
                  constraints: const BoxConstraints(
                    minWidth: 17,
                    minHeight: 17,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: Text(
                    unreadCount > 9 ? '9+' : unreadCount.toString(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      height: 1.4,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// Translucent 40x40 tile used for header actions on the coloured backdrop.
  Widget _buildHeroIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withOpacity(0.10),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: _Dx.mintGlow.withOpacity(0.28)),
            ),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }

  /// Flag + chevron pill. [onDark] styles it for the emerald hero; otherwise
  /// it sits on the page canvas (desktop greeting).
  Widget _buildLanguageSwitcher({bool onDark = true}) {
    return Consumer(
      builder: (context, ref, child) {
        final currentLocale = ref.watch(localeProvider);
        final currentLang = currentLocale.languageCode;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final fg = onDark ? Colors.white : _Dx.text(isDark);

        return Container(
          height: onDark ? 46 : 52,
          decoration: BoxDecoration(
            color: onDark ? Colors.white.withOpacity(0.10) : _Dx.surface(isDark),
            borderRadius: BorderRadius.circular(onDark ? 23 : 16),
            border: Border.all(
              color: onDark
                  ? _Dx.mintGlow.withOpacity(0.28)
                  : _Dx.line(isDark),
            ),
          ),
          child: PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    currentLang == 'en' ? '🇬🇧' : '🇷🇼',
                    style: const TextStyle(fontSize: 18),
                  ),
                  if (!ResponsiveBreakpoints.isSmallMobile(context)) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.keyboard_arrow_down_rounded,
                        size: 18, color: fg.withOpacity(0.85)),
                  ],
                ],
              ),
            ),
            tooltip: 'Change Language',
            color: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF1E293B)
                : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (String languageCode) async {
              await ref.read(localeProvider.notifier).setLanguage(languageCode);
            },
            itemBuilder: (BuildContext context) => [
              PopupMenuItem<String>(
                value: 'en',
                child: Row(
                  children: [
                    const Text('🇬🇧', style: TextStyle(fontSize: 20)),
                    const SizedBox(width: 12),
                    Text(
                      'English',
                      style: TextStyle(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? Colors.white
                            : const Color(0xFF1A2433),
                        fontWeight: currentLang == 'en'
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                    if (currentLang == 'en')
                      const Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Icon(Icons.check, color: Color(0xFF00C896)),
                      ),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'rw',
                child: Row(
                  children: [
                    const Text('🇷🇼', style: TextStyle(fontSize: 20)),
                    const SizedBox(width: 12),
                    Text(
                      'Kinyarwanda',
                      style: TextStyle(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? Colors.white
                            : const Color(0xFF1A2433),
                        fontWeight: currentLang == 'rw'
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                    if (currentLang == 'rw')
                      const Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Icon(Icons.check, color: Color(0xFF00C896)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Up to two initials from the user's name, e.g. "Jane Doe" -> "JD".
  String _initialsFor(String? fullName) {
    final parts = (fullName ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'S';
    if (parts.length == 1) return parts.first.characters.first.toUpperCase();
    return (parts.first.characters.first + parts[1].characters.first)
        .toUpperCase();
  }

  List<BoxShadow> _softShadows(Color color, {double opacity = 0.10}) {
    return [
      BoxShadow(
        color: color.withOpacity(opacity),
        blurRadius: 28,
        offset: const Offset(0, 14),
      ),
      BoxShadow(
        color: Colors.black.withOpacity(0.04),
        blurRadius: 10,
        offset: const Offset(0, 4),
      ),
    ];
  }

  BoxDecoration _modernPanelDecoration(BuildContext context, {Color? accent}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = isDark ? const Color(0xFF111C2E) : Colors.white;
    final borderColor =
        isDark ? Colors.white.withOpacity(0.08) : const Color(0xFFE6ECF3);

    return BoxDecoration(
      color: baseColor,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: borderColor),
      boxShadow: _softShadows(accent ?? const Color(0xFF64748B),
          opacity: isDark ? 0.16 : 0.08),
    );
  }

  /// Floating search pill. [inset] adds the page gutter; pass false when the
  /// caller already constrains and pads it.
  Widget _buildModernSearchBar(BuildContext context, {bool inset = true}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isMobile = ResponsiveBreakpoints.isMobile(context);
    final hasFilter = _selectedCategoryId != null;
    final accent = isDark ? _Dx.mintGlow : _Dx.emerald;

    return Container(
      margin: inset
          ? EdgeInsets.symmetric(horizontal: isMobile ? 16 : 28)
          : EdgeInsets.zero,
      height: 54,
      decoration: BoxDecoration(
        color: _Dx.surface(isDark),
        borderRadius: BorderRadius.circular(27),
        border: Border.all(
          color: hasFilter
              ? _Dx.jade.withOpacity(0.7)
              : (isDark ? _Dx.jade.withOpacity(0.30) : _Dx.line(isDark)),
        ),
        boxShadow: [
          BoxShadow(
            color: (isDark ? Colors.black : _Dx.forest)
                .withOpacity(isDark ? 0.35 : 0.10),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 16),
          Icon(Icons.search_rounded, color: _Dx.sub(isDark), size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: SearchSuggestions(
              controller: _searchController,
              // Learners with a path only get suggestions from that path.
              load: _pathUser == null
                  ? CourseSuggestionsApi.load
                  : (q) => CourseSuggestionsApi.load(q,
                      classLevel: _pathUser!.isSchoolTrack ? _pathUser!.classLevel : null,
                      skills: _pathUser!.isSkillsTrack),
              onSelected: (s) => context.push('/course/${s.id}'),
              onSearchAll: _performSearch,
              child: 
TextField(
              controller: _searchController,
              onSubmitted: _performSearch,
              onChanged: (_) {
                if (mounted) setState(() {});
              },
              textInputAction: TextInputAction.search,
              style: TextStyle(
                color: _Dx.text(isDark),
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                filled: false,
                contentPadding: EdgeInsets.zero,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                hintText: _pathName != null
                    ? 'Search $_pathName courses…'
                    : _selectedCategoryName == null
                        ? 'Search courses, sessions, anything…'
                        : 'Search in $_selectedCategoryName…',
                hintStyle: TextStyle(
                  color: _Dx.sub(isDark).withOpacity(0.8),
                  fontSize: 14.5,
                  fontWeight: FontWeight.w400,
                ),
                border: InputBorder.none,
              ),
            )),
          ),
          if (_searchController.text.isNotEmpty)
            IconButton(
              tooltip: 'Clear',
              icon: Icon(Icons.close_rounded, color: _Dx.sub(isDark), size: 18),
              onPressed: () {
                _searchController.clear();
                if (mounted) setState(() {});
              },
            ),
          // The all-categories filter would mix paths: path learners search their path only.
          if (_pathUser == null)
          Padding(
            padding: const EdgeInsets.only(right: 7),
            child: Material(
              color: hasFilter || _showCategoryDropdown
                  ? _Dx.jade
                  : (isDark ? _Dx.pine : _Dx.jade.withOpacity(0.10)),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  if (mounted) {
                    setState(
                        () => _showCategoryDropdown = !_showCategoryDropdown);
                  }
                },
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Icon(
                    _showCategoryDropdown
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.tune_rounded,
                    color: hasFilter || _showCategoryDropdown || isDark
                        ? Colors.white
                        : accent,
                    size: 19,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Study sessions organised by students and study groups, shown right below
  /// the teacher-led live sessions.
  ///
  /// Peer sessions were previously only discoverable by opening a course's
  /// community, which meant a group meeting scheduled for tonight could be
  /// missed entirely. Here they sit next to classes, with the same join
  /// affordances the community card gives.
  Widget _buildUpcomingStudySessions(BuildContext context) {
    final isMobile = ResponsiveBreakpoints.isMobile(context);

    return Consumer(
      builder: (context, ref, _) {
        final sessionsAsync = ref.watch(myStudySessionsProvider);

        return sessionsAsync.maybeWhen(
          data: (sessions) {
            if (sessions.isEmpty) return const SizedBox.shrink();
            final live = sessions.where((s) => s.isLive).length;

            return Padding(
              padding: const EdgeInsets.only(top: 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Study Sessions',
                        style: TextStyle(
                          fontSize: isMobile ? 18 : 20,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.getTextColor(context),
                          letterSpacing: -0.5,
                        ),
                      ),
                      if (live > 0) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.red,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'LIVE',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Organised by you and your classmates',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.getSecondaryTextColor(context),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // The community's own card, so Open the room / Join now /
                  // recording all behave identically to the Sessions tab.
                  ...sessions.take(3).map((session) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SessionCard(
                          courseId: session.courseId ?? '',
                          session: session,
                        ),
                      )),
                  if (sessions.length > 3)
                    TextButton.icon(
                      onPressed: () => context.push('/community'),
                      icon: const Icon(Icons.arrow_forward, size: 16),
                      label: const Text('View all study sessions'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.primaryGreen,
                      ),
                    ),
                ],
              ),
            );
          },
          orElse: () => const SizedBox.shrink(),
        );
      },
    );
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<List<LiveSession>> _fetchUpcomingSessionsForCourses(List<Course> courses) async {
    final service = LiveSessionService();
    final all = <LiveSession>[];
    for (final course in courses) {
      if (course.id.isEmpty) continue;
      try {
        final result = await service.getCourseSessions(
          course.id,
          status: 'scheduled',
          limit: 5,
        );
        all.addAll(result.sessions);
      } catch (_) {}
    }
    // Remove ended/cancelled sessions
    // Scheduled sessions should be shown even if past their expected end time (teacher may not have started yet)
    // Only filter out live sessions that have actually ended
    final now = DateTime.now();
    all.removeWhere((s) =>
        s.isEnded ||
        s.isCancelled ||
        (s.isLive && s.calculatedEndTime.isBefore(now)));
    // Live sessions first, then by scheduledAt ascending
    all.sort((a, b) {
      if (a.isLive && !b.isLive) return -1;
      if (!a.isLive && b.isLive) return 1;
      return a.scheduledAt.compareTo(b.scheduledAt);
    });
    // Schedule push notifications for these sessions
    PushNotificationService.scheduleLiveSessionNotifications(all);
    return all;
  }

  Future<void> _joinStudentSession(BuildContext context, LiveSession session) async {
    try {
      final service = LiveSessionService();
      final response = await service.joinSession(session.id);
      if (!mounted) return;
      if (response.joinUrl.isNotEmpty) {
        final uri = Uri.parse(response.joinUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Cannot open: ${response.joinUrl}')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error joining session: $e')),
        );
      }
    }
  }

  // Stat Card (kept for other uses)
  Widget _buildUpdateInterestsCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isMobile = ResponsiveBreakpoints.isMobile(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => context.push('/learning-path', extra: {'isEditMode': true}),
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: EdgeInsets.all(isMobile ? 16 : 20),
          decoration: _modernPanelDecoration(
            context,
            accent: AppTheme.primary,
          ),
          child: Row(
            children: [
              Container(
                width: isMobile ? 42 : 50,
                height: isMobile ? 42 : 50,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: AppTheme.primaryGradient,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.tune_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Change my learning path',
                      style: TextStyle(
                        fontSize: isMobile ? 15 : 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.getTextColor(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _pathUser?.isSchoolTrack == true
                          ? 'Now: School Learning · ${_pathUser!.classLevel}. Tap to change.'
                          : _pathUser?.isSkillsTrack == true
                              ? 'Now: Skills & Careers. Tap to change.'
                              : 'School Learning (your class) or Skills & Careers.',
                      style: TextStyle(
                        fontSize: isMobile ? 12 : 13,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.getSecondaryTextColor(context),
                      ),
                      maxLines: isMobile ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _buildChevronChip(
                  isDark ? AppTheme.primaryLight : AppTheme.primaryDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChevronChip(Color color) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.arrow_forward_rounded, color: color, size: 17),
    );
  }

  Widget _buildCategoryDropdown(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isMobile = ResponsiveBreakpoints.isMobile(context);

    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2937) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.1),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
        border: Border.all(
          color: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB),
          width: 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: isDark
                      ? const Color(0xFF374151)
                      : const Color(0xFFE5E7EB),
                  width: 1,
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.category_rounded,
                  color: const Color(0xFF10B981),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  l10n?.selectCategory ?? 'Select Category',
                  style: TextStyle(
                    color: AppTheme.getTextColor(context),
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () {
                    if (mounted) {
                      setState(() => _showCategoryDropdown = false);
                    }
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      color: AppTheme.getSecondaryTextColor(context),
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Category List
          SizedBox(
            height: isMobile ? 200 : 300,
            child: _buildCategoryList(context),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryList(BuildContext context) {
    final categoriesAsync = ref.watch(backendCategoriesProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return categoriesAsync.when(
      data: (categories) {
        if (categories.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No categories available',
                style: TextStyle(
                  color: AppTheme.getSecondaryTextColor(context),
                  fontSize: 14,
                ),
              ),
            ),
          );
        }

        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            _buildCategoryOption(
              context,
              'all',
              l10n?.allCategories ?? 'All Categories',
              l10n?.searchAcrossAllCourses ?? 'Search across all available courses',
              Icons.grid_view_rounded,
              const Color(0xFF10B981),
              null,
            ),
            ...categories.map((category) => _buildCategoryOption(
                  context,
                  category.id,
                  category.name,
                  'Courses in ${category.name}',
                  CategoryUtils.getCategoryIcon(category.id, name: category.name),
                  CategoryUtils.getCategoryColor(category.id, name: category.name),
                  category,
                )),
          ],
        );
      },
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: CircularProgressIndicator(color: Color(0xFF10B981)),
        ),
      ),
      error: (_, __) => Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            l10n?.failedToLoadCategories ?? 'Failed to load categories',
            style: TextStyle(
              color: AppTheme.getSecondaryTextColor(context),
              fontSize: 14,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryOption(
    BuildContext context,
    String categoryId,
    String name,
    String description,
    IconData icon,
    Color color,
    Category? category,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSelected = _selectedCategoryId == categoryId;
    final isMobile = ResponsiveBreakpoints.isMobile(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          if (!mounted) return;
          // Immediate response for better UX
          setState(() {
            _selectedCategoryId = categoryId;
            _selectedCategoryName = name;
            _showCategoryDropdown = false;
          });

          // Perform search immediately if category is selected to improve UX
          if (categoryId != 'all' && mounted) {
            _performSearch(''); // Trigger search with selected category
          }
        },
        splashColor: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: EdgeInsets.all(isMobile ? 10 : 14),
          decoration: BoxDecoration(
            color: isSelected
                ? color.withOpacity(0.15)
                : isDark
                    ? const Color(0xFF2D3748)
                    : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? color.withOpacity(0.3)
                  : isDark
                      ? const Color(0xFF374151)
                      : const Color(0xFFE5E7EB),
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              // Animated icon container
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeInOut,
                width: isMobile ? 36 : 44,
                height: isMobile ? 36 : 44,
                decoration: BoxDecoration(
                  color: isSelected
                      ? color.withOpacity(0.2)
                      : color.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(isMobile ? 8 : 10),
                ),
                child: Icon(
                  icon,
                  color: isSelected ? color : color.withOpacity(0.8),
                  size: isMobile ? 18 : 22,
                ),
              ),
              SizedBox(width: isMobile ? 8 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color:
                            isSelected ? color : AppTheme.getTextColor(context),
                        fontSize: isMobile ? 14 : 16,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: isMobile ? 2 : 4),
                    Text(
                      description,
                      style: TextStyle(
                        color: AppTheme.getSecondaryTextColor(context),
                        fontSize: isMobile ? 11 : 12,
                        height: 1.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              // Animated checkmark
              AnimatedScale(
                scale: isSelected ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 150),
                curve: Curves.elasticOut,
                child: Icon(
                  Icons.check_circle_rounded,
                  color: color,
                  size: isMobile ? 18 : 22,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool isMobile(BuildContext context) =>
      ResponsiveBreakpoints.isMobile(context);

  Widget _buildAdminAccessButton(BuildContext context) {
    final isMobile = ResponsiveBreakpoints.isMobile(context);

    return Container(
      padding: EdgeInsets.all(isMobile ? 16 : 20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF00C896), Color(0xFF059669)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF00C896).withOpacity(0.3),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.admin_panel_settings,
              color: Colors.white,
              size: 24,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n?.adminPanel ?? 'Admin Panel',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: isMobile ? 16 : 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n?.coursesManagement ?? 'Manage courses, students & settings',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.9),
                    fontSize: isMobile ? 12 : 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: IconButton(
              icon: const Icon(Icons.arrow_forward, color: Color(0xFF00C896)),
              onPressed: () => context.push('/admin'),
            ),
          ),
        ],
      ),
    );
  }

  // FIX #4: Removed unused _buildQuickActions (non-responsive version).
  // Only _buildResponsiveQuickActions is kept since it's the only one referenced.

  // Desktop stats section for right column
  // Desktop quick actions for right column
  // Modern horizontal card for mobile
  // ===========================================================================
  // COURSE COLLECTIONS
  // Recommended and Popular share one card and one layout so every course
  // tile on the dashboard has exactly the same size and visual language.
  // ===========================================================================


  /// Section title: bold heading, optional quiet subtitle and a green
  /// "View All ›" link. [icon]/[color] are kept for call-site readability;
  /// the editorial style deliberately leads with type, not icons.
  Widget _buildSectionHeader(
    BuildContext context, {
    required String title,
    String? subtitle,
    required IconData icon,
    required Color color,
    VoidCallback? onSeeAll,
    String? seeAllLabel,
    bool compact = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isMobile = ResponsiveBreakpoints.isMobile(context);
    final link = isDark ? _Dx.mintGlow : _Dx.emerald;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(
          icon,
          size: compact ? 20 : (isMobile ? 24 : 26),
          color: isDark ? Color.lerp(color, _Dx.mintGlow, 0.45)! : color,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: compact ? 17 : (isMobile ? 19 : 21),
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  height: 1.15,
                  color: _Dx.text(isDark),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: isMobile ? 12 : 13,
                    fontWeight: FontWeight.w500,
                    color: _Dx.sub(isDark),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        if (onSeeAll != null) ...[
          const SizedBox(width: 8),
          InkWell(
            onTap: onSeeAll,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    seeAllLabel ?? 'View All',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: link,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded, size: 18, color: link),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  // FIX #5: Replaced Navigator.push with context.push for consistent go_router navigation.
  void _showContactInfoDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Row(children: [
            Icon(Icons.contact_support, color: AppTheme.primaryGreen),
            const SizedBox(width: 10),
            Text(l10n?.contactUs ?? 'Contact Us',
                style: TextStyle(color: AppTheme.getTextColor(context))),
          ]),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildContactMethod(context,
                    icon: Icons.message,
                    title: l10n?.whatsapp ?? 'WhatsApp',
                    subtitle: '+250 793 828 834',
                    onTap: () => _launchWhatsApp('250793828834')),
                const SizedBox(height: 8),
                _buildContactMethod(context,
                    icon: Icons.message,
                    title: l10n?.whatsapp ?? 'WhatsApp',
                    subtitle: '+250 788 535 156',
                    onTap: () => _launchWhatsApp('250788535156')),
                const SizedBox(height: 16),
                _buildContactMethod(context,
                    icon: Icons.phone,
                    title: l10n?.callUs ?? 'Call Us',
                    subtitle: '+250 788 535 156',
                    onTap: () => _launchPhone('250788535156')),
                const SizedBox(height: 8),
                _buildContactMethod(context,
                    icon: Icons.phone,
                    title: l10n?.callUs ?? 'Call Us',
                    subtitle: '+250 793 828 834',
                    onTap: () => _launchPhone('250793828834')),
                const SizedBox(height: 8),
                _buildContactMethod(context,
                    icon: Icons.phone,
                    title: l10n?.callUs ?? 'Call Us',
                    subtitle: '0781671517',
                    onTap: () => _launchPhone('0781671517')),
                const SizedBox(height: 16),
                _buildContactMethod(context,
                    icon: Icons.email,
                    title: l10n?.emailUs ?? 'Email Us',
                    subtitle: 'info@excellencecoachinghub.com',
                    onTap: () =>
                        _launchEmail('info@excellencecoachinghub.com')),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n?.close ?? 'Close',
                    style: TextStyle(
                        color: AppTheme.getSecondaryTextColor(context)))),
          ],
        );
      },
    );
  }

  Widget _buildContactMethod(BuildContext context,
      {required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.primaryGreen.withValues(alpha: 0.1)
              : AppTheme.primaryGreen.withValues(alpha: 0.05), // FIX #8
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color: isDark
                  ? AppTheme.primaryGreen.withValues(alpha: 0.3)
                  : AppTheme.primaryGreen.withValues(alpha: 0.2),
              width: 1), // FIX #8
        ),
        child: Row(
          children: [
            Icon(icon, color: AppTheme.primaryGreen, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: AppTheme.getTextColor(context))),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(
                          fontSize: 14,
                          color: AppTheme.getSecondaryTextColor(context))),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios,
                color: AppTheme.getSecondaryTextColor(context), size: 14),
          ],
        ),
      ),
    );
  }

  Future<void> _launchWhatsApp(String phoneNumber) async {
    final Uri whatsappUri = Uri(
        scheme: 'https',
        host: 'api.whatsapp.com',
        path: 'send',
        queryParameters: {'phone': phoneNumber});

    try {
      if (await canLaunchUrl(whatsappUri)) {
        await launchUrl(whatsappUri, mode: LaunchMode.externalApplication);
      } else if (context.mounted) {
        _showWhatsAppFallbackDialog(context, phoneNumber);
      }
    } catch (_) {
      if (context.mounted) _showWhatsAppFallbackDialog(context, phoneNumber);
    }
  }

  void _showWhatsAppFallbackDialog(BuildContext context, String phoneNumber) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Row(children: [
            const Icon(Icons.warning, color: Colors.orange),
            const SizedBox(width: 10),
            Text(l10n?.whatsappNotAvailable ?? 'WhatsApp Not Available'),
          ]),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'WhatsApp is not installed or not accessible on this device.'),
              const SizedBox(height: 16),
              const Text('Alternative options:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _buildFallbackOption(context,
                  icon: Icons.phone,
                  title: 'Call Directly',
                  subtitle: phoneNumber,
                  onTap: () => _launchPhone(phoneNumber)),
              const SizedBox(height: 8),
              _buildFallbackOption(context,
                  icon: Icons.copy,
                  title: 'Copy Number',
                  subtitle: 'Copy to clipboard',
                  onTap: () => _copyToClipboard(
                      context, phoneNumber, 'Phone number')), // FIX #11
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close')),
          ],
        );
      },
    );
  }

  Widget _buildFallbackOption(BuildContext context,
      {required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.grey[100],
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey[300]!, width: 1),
        ),
        child: Row(
          children: [
            Icon(icon, color: AppTheme.primaryGreen, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: AppTheme.getTextColor(context))),
                  Text(subtitle,
                      style: TextStyle(
                          fontSize: 12,
                          color:
                              Theme.of(context).textTheme.bodyMedium?.color)),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios,
                size: 14, color: AppTheme.primaryGreen),
          ],
        ),
      ),
    );
  }

  // FIX #11: Implemented clipboard copy using flutter/services Clipboard API.
  Future<void> _copyToClipboard(
      BuildContext context, String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (context.mounted) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$label ${l10n?.copiedToClipboard ?? 'copied to clipboard'}'),
          backgroundColor: AppTheme.primaryGreen,
        ),
      );
    }
  }

  Future<void> _launchPhone(String phoneNumber) async {
    final Uri phoneUri = Uri(scheme: 'tel', path: phoneNumber);
    try {
      if (await canLaunchUrl(phoneUri)) {
        await launchUrl(phoneUri);
      } else if (context.mounted) {
        _showPhoneFallbackDialog(context, phoneNumber);
      }
    } catch (_) {
      if (context.mounted) _showPhoneFallbackDialog(context, phoneNumber);
    }
  }

  void _showPhoneFallbackDialog(BuildContext context, String phoneNumber) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Row(children: [
            const Icon(Icons.phone_disabled, color: Colors.orange),
            const SizedBox(width: 10),
            Text(l10n?.callNotAvailable ?? 'Call Not Available'),
          ]),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n?.phoneCallsNotSupported ?? 'Phone calls are not supported on this device.'),
              const SizedBox(height: 16),
              const Text('Alternative options:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _buildFallbackOption(context,
                  icon: Icons.message,
                  title: 'WhatsApp Message',
                  subtitle: 'Send WhatsApp message',
                  onTap: () => _launchWhatsApp(phoneNumber)),
              const SizedBox(height: 8),
              _buildFallbackOption(context,
                  icon: Icons.copy,
                  title: 'Copy Number',
                  subtitle: 'Copy to clipboard',
                  onTap: () => _copyToClipboard(
                      context, phoneNumber, 'Phone number')), // FIX #11
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close')),
          ],
        );
      },
    );
  }

  Future<void> _launchEmail(String email) async {
    final Uri emailUri = Uri(scheme: 'mailto', path: email);
    try {
      if (await canLaunchUrl(emailUri)) {
        await launchUrl(emailUri);
      } else if (context.mounted) {
        _showEmailFallbackDialog(context, email);
      }
    } catch (_) {
      if (context.mounted) _showEmailFallbackDialog(context, email);
    }
  }

  void _showEmailFallbackDialog(BuildContext context, String email) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Row(children: [
            const Icon(Icons.email_outlined, color: Colors.orange),
            const SizedBox(width: 10),
            Text(l10n?.emailNotAvailable ?? 'Email Not Available'),
          ]),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n?.emailClientNotAvailable ?? 'Email client is not available on this device.'),
              const SizedBox(height: 16),
              const Text('Alternative options:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _buildFallbackOption(context,
                  icon: Icons.copy,
                  title: 'Copy Email',
                  subtitle: 'Copy to clipboard',
                  onTap: () => _copyToClipboard(
                      context, email, 'Email address')), // FIX #11
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close')),
          ],
        );
      },
    );
  }

}

// Desktop stat card widget
// Desktop quick action card widget
class _QuickAccessCard extends StatefulWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final Function onTap;

  const _QuickAccessCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  State<_QuickAccessCard> createState() => _QuickAccessCardState();
}

// ═══════════════════════════════════════════════════
//  DASHBOARD TOAST  (gamified popup)
// ═══════════════════════════════════════════════════
class _DashboardToast extends StatefulWidget {
  final String icon;
  final String title;
  final String message;
  final Color color;
  final VoidCallback onDismiss;

  const _DashboardToast({
    required this.icon,
    required this.title,
    required this.message,
    required this.color,
    required this.onDismiss,
  });

  @override
  State<_DashboardToast> createState() => _DashboardToastState();
}

class _DashboardToastState extends State<_DashboardToast>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
        lowerBound: 0.96,
        upperBound: 1.0)
      ..repeat(reverse: true);
    _pulse = _pulseCtrl;
    // Auto-dismiss after 5 s
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenW = MediaQuery.of(context).size.width;
    final isMobile = screenW < 600;

    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            isMobile ? 20 : 40, 0, isMobile ? 20 : 40, 48),
        child: Material(
          color: Colors.transparent,
          child: ScaleTransition(
            scale: _pulse,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 480),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1C2333) : Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                    color: widget.color.withOpacity(0.35), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: widget.color.withOpacity(0.28),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                  BoxShadow(
                    color: Colors.black.withOpacity(0.12),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
                child: Row(
                  children: [
                    // Icon circle
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            widget.color,
                            widget.color.withOpacity(0.7)
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                              color: widget.color.withOpacity(0.4),
                              blurRadius: 14,
                              offset: const Offset(0, 6))
                        ],
                      ),
                      child: Center(
                        child: Text(widget.icon,
                            style: const TextStyle(fontSize: 24)),
                      ),
                    ),
                    const SizedBox(width: 14),
                    // Text
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0D1117),
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.message,
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark
                                  ? Colors.white70
                                  : const Color(0xFF6B7280),
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Dismiss
                    GestureDetector(
                      onTap: widget.onDismiss,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withOpacity(0.08)
                              : const Color(0xFFF3F4F6),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color:
                              isDark ? Colors.white54 : const Color(0xFF9CA3AF),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickAccessCardState extends State<_QuickAccessCard> {
  bool _isHovered = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final isDesktop = ResponsiveBreakpoints.isDesktop(context);
    final isMobile = ResponsiveBreakpoints.isMobile(context);
    final scale = _isPressed ? 0.95 : (_isHovered ? 1.05 : 1.0);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        onTap: () => widget.onTap(),
        child: AnimatedScale(
          scale: scale,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutBack,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  widget.color,
                  widget.color.withOpacity(0.8),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(isMobile ? 16 : 24),
              boxShadow: [
                BoxShadow(
                  color: widget.color.withOpacity(_isHovered ? 0.4 : 0.25),
                  blurRadius: _isHovered ? 16 : 10,
                  offset: Offset(0, _isHovered ? 8 : 4),
                ),
              ],
            ),
            child: Padding(
              padding: EdgeInsets.all(isMobile ? 8.0 : 16.0),
              child: Column(
                crossAxisAlignment: isMobile
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: EdgeInsets.all(isMobile ? 8 : 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(isMobile ? 10 : 14),
                    ),
                    child: Icon(
                      widget.icon,
                      color: Colors.white,
                      size: isMobile ? 20 : 24,
                    ),
                  ),
                  SizedBox(height: isMobile ? 8 : 12),
                  if (!isMobile) const Spacer(),
                  Flexible(
                    child: Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: isMobile ? 10 : 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                      textAlign: isMobile ? TextAlign.center : TextAlign.start,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!isMobile) ...[
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Colors.white.withOpacity(0.9),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dashboard design tokens: one emerald family, one ink, one line colour.
class _Dx {
  static const forest = Color(0xFF053B2C);
  static const pine = Color(0xFF065F46);
  static const emerald = Color(0xFF047857);
  static const jade = Color(0xFF059669);
  static const mintGlow = Color(0xFF6EE7B7);
  static const ink = Color(0xFF0B1B14);

  static Color canvas(bool dark) =>
      dark ? const Color(0xFF07111D) : const Color(0xFFF4F7F5);
  static Color surface(bool dark) =>
      dark ? const Color(0xFF111C2E) : Colors.white;
  static Color line(bool dark) =>
      dark ? Colors.white.withOpacity(0.07) : const Color(0xFFE6EDE9);
  static Color text(bool dark) => dark ? const Color(0xFFF1F5F9) : ink;
  static Color sub(bool dark) =>
      dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  /// Two-layer shadow: a wide, faint forest-tinted ambient plus a tight
  /// contact shadow. [k] scales intensity.
  static List<BoxShadow> shadow(bool dark, {double k = 1}) => [
        BoxShadow(
          color: (dark ? Colors.black : forest)
              .withOpacity((dark ? 0.30 : 0.06) * k),
          blurRadius: 28,
          offset: const Offset(0, 12),
        ),
        BoxShadow(
          color: Colors.black.withOpacity((dark ? 0.18 : 0.03) * k),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ];

  static BoxDecoration panel(bool dark) => BoxDecoration(
        color: surface(dark),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: line(dark)),
        boxShadow: shadow(dark),
      );
}

/// Hero backdrop art: a soft light bloom and two hairline rings, top-right.
class _HeroHillsPainter extends CustomPainter {
  const _HeroHillsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w * 0.92, h * 0.05);

    final bloomRadius = math.max(w, h) * 0.75;
    canvas.drawCircle(
      center,
      bloomRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF34D399).withOpacity(0.22),
            const Color(0xFF34D399).withOpacity(0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: bloomRadius)),
    );

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withOpacity(0.07);
    canvas.drawCircle(center, w * 0.30, ring);
    canvas.drawCircle(center, w * 0.48, ring);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Clips the continue-hero image so its left edge is a soft outward curve.
class _HeroArcClipper extends CustomClipper<Path> {
  const _HeroArcClipper();

  static Path arcPath(Size size) {
    final inset = size.width * 0.16;
    return Path()
      ..moveTo(inset, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(inset, size.height)
      ..quadraticBezierTo(-inset, size.height / 2, inset, 0)
      ..close();
  }

  @override
  Path getClip(Size size) => arcPath(size);

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

/// Glowing emerald rim along the hero image's curved edge.
class _HeroArcRimPainter extends CustomPainter {
  final Color color;

  const _HeroArcRimPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final inset = size.width * 0.16;
    final rim = Path()
      ..moveTo(inset, 0)
      ..quadraticBezierTo(-inset, size.height / 2, inset, size.height);
    canvas.drawPath(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = color.withOpacity(0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawPath(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _HeroArcRimPainter old) => old.color != color;
}

/// Round-capped progress ring with an emerald sweep.
class _ProgressRingPainter extends CustomPainter {
  final double value;
  final Color track;

  const _ProgressRingPainter({required this.value, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 9.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    if (value <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * value.clamp(0.0, 1.0),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..shader = const SweepGradient(
          colors: [_Dx.mintGlow, Color(0xFF10B981), _Dx.emerald],
          transform: GradientRotation(-math.pi / 2),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _ProgressRingPainter old) =>
      old.value != value || old.track != track;
}
