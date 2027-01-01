import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:excellencecoachinghub/config/storage_manager.dart';
import 'package:excellencecoachinghub/models/user.dart';
import 'package:excellencecoachinghub/presentation/providers/auth_provider.dart';
import 'package:excellencecoachinghub/presentation/providers/enrollment_provider.dart';
import 'package:excellencecoachinghub/utils/learning_path.dart';

/// First sign-in screen for a signed-out user. Desktop windows (as on the
/// splash screen: wider than 1024) open the email screen, which also offers
/// "School code & PIN"; phones open the sign-in choice screen.
String signedOutStartRoute() {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return '/auth-selection';
  final v = views.first;
  return v.physicalSize.width / v.devicePixelRatio > 1024 ? '/email-auth-option' : '/auth-selection';
}

/// Single source of truth for where a signed-in user goes next.
///
/// Every onboarding step is skipped when the user already supplied that
/// information (e.g. during registration), so nobody is asked twice.

bool userNeedsName(User user) {
  final name = user.fullName.trim();
  return name.isEmpty || name == 'Unknown User';
}

bool userHasPhone(User user) => user.phone?.trim().isNotEmpty ?? false;

bool userHasInterests(User user) => user.interests?.isNotEmpty ?? false;

/// The next onboarding screen [user] still has to see, or null when there is
/// nothing left to collect.
/// Accounts created by a school (students, teachers, school admins) and
/// parents: the school already gave ECH their details, so they skip the
/// private-learner onboarding and go straight to their dashboard.
bool isSchoolAccount(User user) =>
    (user.schoolId != null && user.schoolId!.isNotEmpty) ||
    user.role == 'parent' ||
    user.role == 'school_admin';

String? nextOnboardingRoute(User user) {
  if (isSchoolAccount(user)) return null;
  if (userNeedsName(user)) return '/name-collection';
  // School Learning (class) or Skills & Careers: asked once, also of learners
  // who finished onboarding before paths existed.
  if (userNeedsLearningPath(user)) return '/learning-path';
  // No phone step: the number a learner pays with is saved to their profile
  // at checkout (see the payments controller), so nobody is asked twice.
  return null;
}

/// Routes the current user to the next missing onboarding step, or home when
/// everything is already provided (marking onboarding complete on the way).
Future<void> continueAfterAuth(BuildContext context, WidgetRef ref) async {
  final user = ref.read(authProvider).user;
  if (user == null) return;

  if (user.role == 'admin') {
    context.go('/admin');
    return;
  }
  if (user.role == 'school_admin') {
    context.go('/school-admin/dashboard');
    return;
  }
  if (user.role == 'parent') {
    context.go('/parent');
    return;
  }
  // Students registered by a school skip the private-learner onboarding.
  if (user.isSchoolStudent) {
    context.go(takeWebLabEntry() ?? '/school/home');
    return;
  }
  // New Google / phone accounts choose Student or Teacher first.
  if (user.needsRoleSelection) {
    context.go('/role-selection');
    return;
  }
  if (user.role == 'instructor') {
    // The dashboard's access gate forwards a new teacher to their next step
    // (profile, waiting for approval, or choosing a course).
    context.go('/teacher/dashboard');
    return;
  }

  final next = nextOnboardingRoute(user);
  if (next != null) {
    context.go(next);
    return;
  }

  if (!user.hasCompletedOnboarding) {
    await markOnboardingComplete(ref);
    if (!context.mounted) return;
  }
  await goHome(context, ref);
}

Future<void> markOnboardingComplete(WidgetRef ref) async {
  try {
    await ref
        .read(authProvider.notifier)
        .updateProfile(hasCompletedOnboarding: true);
  } catch (e) {
    debugPrint('markOnboardingComplete: backend update failed: $e');
  }
  // Persist locally either way so the user isn't bounced back to onboarding.
  await StorageManager().saveHasCompletedOnboarding(true);
}

/// Courses page for users with no enrollments yet, dashboard otherwise.
Future<void> goHome(BuildContext context, WidgetRef ref) async {
  final lab = takeWebLabEntry();
  if (lab != null) {
    context.go(lab);
    return;
  }
  try {
    final enrolledCourses = await ref.read(enrolledCoursesProvider.future);
    if (!context.mounted) return;
    context.go(enrolledCourses.isEmpty ? '/courses' : '/dashboard');
  } catch (e) {
    debugPrint('goHome: error checking enrolled courses: $e');
    if (context.mounted) context.go('/dashboard');
  }
}

bool _webLabEntryUsed = false;

/// The web app opened at https://app…/lab (no slash: the 3D lab page itself is /lab/):
/// once signed in, a learner goes straight to the Labs page. Used once per page load,
/// before the usual home, so it never overrides later navigation.
String? takeWebLabEntry() {
  if (!kIsWeb || _webLabEntryUsed) return null;
  final path = Uri.base.path.replaceAll(RegExp(r'/+$'), '');
  if (path != '/lab' && path != '/labs') return null;
  _webLabEntryUsed = true;
  return '/labs';
}
