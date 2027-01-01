import 'course.dart';

/// A course pack: several courses sold at one price (e.g. "Upper primary P4–P6").
/// Private learners choose one of [pricingPlans]; schools pay
/// [schoolPricePerStudent] per student per term.
class CourseBundle {
  CourseBundle({
    required this.id,
    required this.title,
    this.description = '',
    this.thumbnail,
    this.levels = const [],
    this.courseIds = const [],
    this.forPrivate = true,
    this.forSchools = false,
    this.isActive = true,
    this.price = 0,
    this.pricingPlans = const [],
    this.schoolPricePerStudent = 0,
    this.courseCount,
    this.levelCounts = const {},
    this.schoolCourseCount,
    this.passes,
    this.myPass,
    this.courses = const [],
    this.separatePrice,
  });

  final String id;
  final String title;
  final String description;
  final String? thumbnail;
  final List<String> levels;
  final List<String> courseIds;
  final bool forPrivate;
  final bool forSchools;
  final bool isActive;
  /// Lowest active private option ("from RWF X").
  final double price;
  final List<CoursePlan> pricingPlans;
  final double schoolPricePerStudent;
  final int? courseCount;
  /// Courses of each class level in the pack: {P4: 4, P5: 4, P6: 4}.
  final Map<String, int> levelCounts;
  final int? schoolCourseCount;
  /// Admin list: learners with a running pass.
  final int? passes;
  final BundlePass? myPass;
  /// Detail only: the courses in the pack now.
  final List<BundleCourse> courses;
  /// Detail only: what the courses cost one by one.
  final double? separatePrice;

  List<CoursePlan> get activePlans => pricingPlans.where((p) => p.isActive && p.price > 0).toList();

  factory CourseBundle.fromJson(Map<String, dynamic> j) => CourseBundle(
        id: '${j['id'] ?? j['_id']}',
        title: '${j['title'] ?? ''}',
        description: '${j['description'] ?? ''}',
        thumbnail: j['thumbnail'] as String?,
        levels: ((j['levels'] as List?) ?? const []).map((e) => '$e').toList(),
        courseIds: ((j['courseIds'] as List?) ?? const []).map((e) => '$e').toList(),
        forPrivate: j['forPrivate'] != false,
        forSchools: j['forSchools'] == true,
        isActive: j['isActive'] != false,
        price: (j['price'] as num?)?.toDouble() ?? 0,
        pricingPlans: ((j['pricingPlans'] as List?) ?? const []).whereType<Map>().map((e) => CoursePlan.fromJson(Map<String, dynamic>.from(e))).toList(),
        schoolPricePerStudent: (j['schoolPricePerStudent'] as num?)?.toDouble() ?? 0,
        courseCount: (j['courseCount'] as num?)?.toInt(),
        levelCounts: j['levelCounts'] is Map
            ? {for (final e in (j['levelCounts'] as Map).entries) '${e.key}'.toUpperCase(): (e.value as num?)?.toInt() ?? 0}
            : const {},
        schoolCourseCount: (j['schoolCourseCount'] as num?)?.toInt(),
        passes: (j['passes'] as num?)?.toInt(),
        myPass: j['myPass'] is Map ? BundlePass.fromJson(Map<String, dynamic>.from(j['myPass'] as Map)) : null,
        courses: ((j['courses'] as List?) ?? const []).whereType<Map>().map((e) => BundleCourse.fromJson(Map<String, dynamic>.from(e))).toList(),
        separatePrice: (j['separatePrice'] as num?)?.toDouble(),
      );
}

/// The signed-in learner's access to a pack.
class BundlePass {
  const BundlePass({this.endsAt, required this.active, this.plan});
  /// null = lifetime.
  final DateTime? endsAt;
  final bool active;
  final String? plan;

  factory BundlePass.fromJson(Map<String, dynamic> j) => BundlePass(
        endsAt: j['endsAt'] != null ? DateTime.tryParse('${j['endsAt']}')?.toLocal() : null,
        active: j['active'] == true,
        plan: j['plan'] as String?,
      );
}

class BundleCourse {
  const BundleCourse({required this.id, required this.title, this.thumbnail, this.price = 0, this.levels = const []});
  final String id;
  final String title;
  final String? thumbnail;
  final double price;
  final List<String> levels;

  factory BundleCourse.fromJson(Map<String, dynamic> j) => BundleCourse(
        id: '${j['id']}',
        title: '${j['title'] ?? ''}',
        thumbnail: j['thumbnail'] as String?,
        price: (j['price'] as num?)?.toDouble() ?? 0,
        levels: ((j['levels'] as List?) ?? const []).map((e) => '$e').toList(),
      );
}

/// Class levels a pack can be built from, grouped like Rwandan schools.
class LevelGroup {
  const LevelGroup(this.label, this.levels);
  final String label;
  final List<String> levels;

  static const all = [
    LevelGroup('Nursery', ['N1', 'N2', 'N3']),
    LevelGroup('Lower primary', ['P1', 'P2', 'P3']),
    LevelGroup('Upper primary', ['P4', 'P5', 'P6']),
    LevelGroup('O level', ['S1', 'S2', 'S3']),
    LevelGroup('A level', ['S4', 'S5', 'S6']),
    LevelGroup('TVET', ['L3', 'L4', 'L5']),
  ];
}
