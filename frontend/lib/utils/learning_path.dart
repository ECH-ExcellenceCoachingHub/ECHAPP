import '../models/course.dart';
import '../models/course_bundle.dart';
import '../models/user.dart';

/// Private learners' learning path (2026-12-31): School Learning (one class,
/// P4–S6) or Skills & Careers. The courses page shows only that path.
class LearningPath {
  LearningPath._();

  static const school = 'school';
  static const skills = 'skills';

  static const primaryClasses = ['P4', 'P5', 'P6'];
  static const oLevelClasses = ['S1', 'S2', 'S3'];
  static const aLevelClasses = ['S4', 'S5', 'S6'];
  static const allClasses = [...primaryClasses, ...oLevelClasses, ...aLevelClasses];

  /// The classes sold together in one pack with [level]: P4–P6, S1–S3 or S4–S6.
  static List<String> bandOf(String level) {
    for (final b in [primaryClasses, oLevelClasses, aLevelClasses]) {
      if (b.contains(level)) return b;
    }
    return const [];
  }

  /// "Upper primary", "O-Level", "A-Level".
  static String bandName(String level) {
    if (primaryClasses.contains(level)) return 'Upper primary';
    if (oLevelClasses.contains(level)) return 'O-Level';
    if (aLevelClasses.contains(level)) return 'A-Level';
    return '';
  }

  /// "P4–P6", "S1–S3", "S4–S6".
  static String bandRange(String level) {
    final b = bandOf(level);
    return b.isEmpty ? '' : '${b.first}–${b.last}';
  }

  static bool isPrimary(String level) => primaryClasses.contains(level);

  /// Category names that belong to School Learning, never shown as Skills topics.
  static final _schoolCategory = RegExp(
    r'\b(primary|secondary|nursery|o[\s-]?level|a[\s-]?level|academic|school subjects?|p[1-6]|s[1-6])\b',
    caseSensitive: false,
  );
  static bool isSchoolCategory(String name) => _schoolCategory.hasMatch(name);

  /// The pack on sale for [level]: the one whose levels hold it, preferring
  /// the narrowest (P4–P6 over a pack for all of primary). Null when none.
  static CourseBundle? packFor(List<CourseBundle> packs, String? level) {
    if (level == null) return null;
    final matching = packs.where((p) => p.forPrivate && p.isActive && p.levels.contains(level) && p.activePlans.isNotEmpty).toList()
      ..sort((a, b) => a.levels.length.compareTo(b.levels.length));
    return matching.isEmpty ? null : matching.first;
  }
}

/// A private student who still has to choose a path (or a class).
bool userNeedsLearningPath(User user) {
  if (user.role != 'student') return false;
  if (user.schoolId != null && user.schoolId!.isNotEmpty) return false;
  if (user.learningTrack == LearningPath.skills) return false;
  return !(user.learningTrack == LearningPath.school && user.classLevel != null);
}

/// "RWF 1,050".
String rwf(num v) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return 'RWF $b';
}

/// How long a plan lasts in months (term = 3 months), or null for weeks/days/lifetime.
double? planMonths(CoursePlan p) {
  final v = p.durationValue;
  if (v == null) return null;
  return switch (p.durationUnit) {
    'months' => v.toDouble(),
    'years' => v * 12.0,
    'weeks' => v / 4.345,
    _ => v / 30.0,
  };
}

/// "1 month", "whole term (3 months)", "Lifetime".
String planPeriod(CoursePlan p) {
  if (p.isLifetime) return 'no end date';
  if (p.label.toLowerCase().contains('term')) return 'whole term (${p.period})';
  return p.period;
}

/// Short price for a course card: "RWF 1,050 / month", "Free".
String coursePriceLabel(Course c) {
  final plans = c.activePlans..sort((a, b) => a.price.compareTo(b.price));
  if (plans.isEmpty) return (c.price ?? 0) > 0 ? rwf(c.price!) : 'Free';
  final p = plans.first;
  if (p.durationValue == 1) {
    final unit = p.durationUnit.endsWith('s') ? p.durationUnit.substring(0, p.durationUnit.length - 1) : p.durationUnit;
    return '${rwf(p.price)} / $unit';
  }
  return '${rwf(p.price)} · ${planPeriod(p)}';
}

bool courseIsFree(Course c) => (c.price ?? 0) <= 0 && c.activePlans.isEmpty;
