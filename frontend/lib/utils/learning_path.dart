import 'package:flutter/widgets.dart';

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

/// The cheapest paid plan among [courses]: what one subject costs at a class
/// ("RWF 1,050 / month"). Null when none of them is paid.
CoursePlan? cheapestCoursePlan(List<Course> courses) {
  CoursePlan? best;
  for (final c in courses) {
    for (final p in c.activePlans) {
      if (best == null || p.price < best.price) best = p;
    }
  }
  return best;
}

bool courseIsFree(Course c) => (c.price ?? 0) <= 0 && c.activePlans.isEmpty;

/// True when the app is in Kinyarwanda.
bool isRw(BuildContext context) => Localizations.maybeLocaleOf(context)?.languageCode == 'rw';

/// English or Kinyarwanda, by the app language.
String tr(BuildContext context, String en, String rw) => isRw(context) ? rw : en;

/// "1/2/2027".
String shortDate(DateTime d) => '${d.day}/${d.month}/${d.year}';

/// When access bought with [p] ends, counting from [from] (or today).
/// Null for lifetime.
DateTime? planEnds(CoursePlan p, {DateTime? from}) {
  final v = p.durationValue;
  if (v == null) return null;
  final now = DateTime.now();
  final s = from != null && from.isAfter(now) ? from : now;
  return switch (p.durationUnit) {
    'months' => DateTime(s.year, s.month + v, s.day),
    'years' => DateTime(s.year + v, s.month, s.day),
    'weeks' => s.add(Duration(days: 7 * v)),
    _ => s.add(Duration(days: v)),
  };
}

/// Level packs told from the learner's own class (2027-01-01, tester feedback:
/// "if I pick P6 I want to see P6"). The pack stays P4–P6; the other classes
/// are shown as a revision bonus.
class PackWording {
  PackWording._();

  /// The class the pack is shown for: [level] when the pack holds it, else
  /// null (the pack is then shown by its own title).
  static String? focus(CourseBundle pack, String? level) {
    final l = level?.toUpperCase();
    return l != null && pack.levels.contains(l) ? l : null;
  }

  /// "All P6 courses".
  static String headline(BuildContext c, CourseBundle pack, String? level) {
    final l = focus(pack, level);
    if (l == null) return pack.title;
    return tr(c, 'All $l courses', 'Amasomo yose ya $l');
  }

  /// "4 P6 courses + P4 & P5 for revision".
  static String countLine(BuildContext c, CourseBundle pack, String? level) {
    final l = focus(pack, level);
    final others = pack.levels.where((x) => x != l).toList();
    final n = l == null ? null : pack.levelCounts[l];
    final and = tr(c, ' & ', ' na ');
    final extra = others.isEmpty ? '' : tr(c, ' + ${others.join(and)} for revision', ' + ${others.join(and)} yo gusubiramo');
    if (l == null) return tr(c, '${pack.courseCount ?? 0} courses', 'Amasomo ${pack.courseCount ?? 0}');
    if (pack.levels.isEmpty) return '';
    if (n == null) {
      // Older server without per-class counts.
      return tr(c, 'All ${pack.courseCount ?? ''} ${pack.levels.first}–${pack.levels.last} courses', 'Amasomo yose ${pack.courseCount ?? ''} ya ${pack.levels.first}–${pack.levels.last}')
          .replaceAll('  ', ' ');
    }
    return tr(c, '$n $l ${n == 1 ? 'course' : 'courses'}$extra', 'Amasomo $n ya $l$extra');
  }
}

/// "1 month", "whole term (3 months)" in the app language.
String planPeriodText(BuildContext c, CoursePlan p) {
  if (!isRw(c)) return planPeriod(p);
  if (p.isLifetime) return 'nta gihe kirangira';
  final v = p.durationValue!;
  final unit = switch (p.durationUnit) {
    'months' => v == 1 ? 'Ukwezi 1' : 'Amezi $v',
    'years' => v == 1 ? 'Umwaka 1' : 'Imyaka $v',
    'weeks' => v == 1 ? 'Icyumweru 1' : 'Ibyumweru $v',
    _ => v == 1 ? 'Umunsi 1' : 'Iminsi $v',
  };
  if (p.label.toLowerCase().contains('term')) return 'Igihembwe cyose (${unit.toLowerCase()})';
  return unit;
}

/// "whole term" → "Whole term".
String capFirst(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
