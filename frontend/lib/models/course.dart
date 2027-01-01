import 'user.dart';

class Course {
  final String id;
  final String title;
  final String description;
  final double? price;
  final int duration;
  final String durationUnit;
  final String level;
  final String? thumbnail;
  final String? instructorName;
  final bool isPublished;
  final User createdBy;
  final String? categoryId;
  final Map<String, dynamic>? category;
  final DateTime createdAt;
  final List<String>? learningObjectives;
  final List<String>? requirements;
  final int? accessDuration;
  final String? accessDurationUnit;
  final int? accessDurationDays;
  final int? enrollmentCount;
  final double? averageRating;
  /// Payment options for private learners (weekly, monthly, term…). Empty: [price] + access duration.
  final List<CoursePlan> pricingPlans;
  /// Classes this course is for (P4…S6); empty = a Skills & Careers course.
  final List<String> classLevels;

  /// The options a learner can choose from when paying.
  List<CoursePlan> get activePlans => pricingPlans.where((p) => p.isActive && p.price > 0).toList();

  Course({
    required this.id,
    required this.title,
    required this.description,
    this.price,
    required this.duration,
    this.durationUnit = 'minutes',
    required this.level,
    this.thumbnail,
    this.instructorName,
    required this.isPublished,
    required this.createdBy,
    this.categoryId,
    this.category,
    required this.createdAt,
    this.learningObjectives,
    this.requirements,
    this.accessDuration,
    this.accessDurationUnit,
    this.accessDurationDays,
    this.enrollmentCount,
    this.averageRating,
    this.pricingPlans = const [],
    this.classLevels = const [],
  });

  String get formattedDuration {
    String unit = durationUnit;
    if (unit.toLowerCase() == 'minutes') unit = 'mins';
    if (unit.toLowerCase() == 'hours') unit = 'hrs';
    if (unit.toLowerCase() == 'days') unit = 'days';
    if (unit.toLowerCase() == 'months') unit = 'mo';
    return '$duration $unit';
  }

  /// Who teaches it: the teacher's name when the course has a real teacher
  /// (a name set on the course, or made by a teacher account); otherwise the
  /// platform, because ECH made the course.
  static const platformName = 'Excellence Coaching Hub';
  String get displayInstructor {
    final named = instructorName?.trim() ?? '';
    if (named.isNotEmpty) return named;
    final by = createdBy.fullName.trim();
    if (createdBy.role == 'instructor' && by.isNotEmpty && by != 'Unknown') return by;
    return platformName;
  }

  static String? _getStringValue(dynamic value) {
    if (value == null) return null;
    if (value is String) return value;
    if (value is Map<String, dynamic>) {
      // If it's a Map, try to convert to string representation
      return value.toString();
    }
    // For other types, convert to string
    return value.toString();
  }

  factory Course.fromJson(Map<String, dynamic> json) {
    return Course(
      id: _getStringValue(json['id']) ?? _getStringValue(json['_id']) ?? '',
      title: _getStringValue(json['title']) ?? 'Untitled Course',
      description: _getStringValue(json['description']) ?? '',
      price: (json['price'] as num?)?.toDouble() ?? 0.0,
      duration: json['duration'] as int? ?? 0,
      durationUnit: _getStringValue(json['durationUnit']) ?? 'minutes',
      level: _getStringValue(json['level']) ?? 'Beginner',
      thumbnail: _getStringValue(json['thumbnail']),
      instructorName: _getStringValue(json['instructorName']),
      isPublished: json['isPublished'] as bool? ?? false,
      createdBy: json['createdBy'] is Map<String, dynamic>
          ? User.fromJson(json['createdBy'] as Map<String, dynamic>)
          : User(id: _getStringValue(json['createdBy']) ?? '', fullName: 'Unknown', email: '', role: 'user', createdAt: DateTime.now()),
      categoryId: _getStringValue(json['categoryId']) ?? 
                  (json['category'] is Map<String, dynamic> 
                      ? json['category']['_id']?.toString() ?? json['category']['id']?.toString()
                      : _getStringValue(json['category'])),
      category: json['category'] is Map<String, dynamic>
          ? json['category'] as Map<String, dynamic>
          : _getStringValue(json['category']) is String
              ? {'id': _getStringValue(json['category'])}
              : null,
      createdAt: _parseDateTime(json['createdAt']),
      learningObjectives: json['learningObjectives'] is List
          ? List<String>.from((json['learningObjectives'] as List).map((e) => _getStringValue(e) ?? '').toList())
          : null,
      requirements: json['requirements'] is List
          ? List<String>.from((json['requirements'] as List).map((e) => _getStringValue(e) ?? '').toList())
          : null,
      accessDuration: json['accessDuration'] as int?,
      accessDurationUnit: _getStringValue(json['accessDurationUnit']),
      accessDurationDays: json['accessDurationDays'] as int?,
      enrollmentCount: json['enrollmentCount'] as int? ?? 0,
      averageRating: (json['averageRating'] as num?)?.toDouble() ?? 0.0,
      pricingPlans: json['pricingPlans'] is List
          ? [for (final p in json['pricingPlans'] as List) if (p is Map) CoursePlan.fromJson(Map<String, dynamic>.from(p))]
          : const [],
      classLevels: json['schoolAccess'] is Map && (json['schoolAccess'] as Map)['levels'] is List
          ? [for (final l in (json['schoolAccess'] as Map)['levels'] as List) '$l'.toUpperCase()]
          : json['classLevels'] is List
              ? [for (final l in json['classLevels'] as List) '$l'.toUpperCase()]
              : const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'price': price,
      'duration': duration,
      'durationUnit': durationUnit,
      'level': level,
      'thumbnail': thumbnail,
      'instructorName': instructorName,
      'isPublished': isPublished,
      'createdBy': createdBy.toJson(),
      'categoryId': categoryId,
      'category': category,
      'createdAt': createdAt.toIso8601String(),
      'learningObjectives': learningObjectives,
      'requirements': requirements,
      'accessDuration': accessDuration,
      'accessDurationUnit': accessDurationUnit,
      'accessDurationDays': accessDurationDays,
      'enrollmentCount': enrollmentCount,
      'averageRating': averageRating,
      'pricingPlans': pricingPlans.map((p) => p.toJson()).toList(),
      'classLevels': classLevels,
    };
  }

  static DateTime _parseDateTime(dynamic dateValue) {
    if (dateValue == null) return DateTime.now();
    
    if (dateValue is String) {
      try {
        return DateTime.parse(dateValue);
      } catch (e) {
        return DateTime.now();
      }
    } else if (dateValue is int) {
      return DateTime.fromMillisecondsSinceEpoch(dateValue);
    } else if (dateValue is DateTime) {
      return dateValue;
    } else if (dateValue is Map<String, dynamic>) {
      // Handle case where date is stored as an object (e.g., Firestore timestamp)
      try {
        // Check if it's a Firestore Timestamp-like object with seconds and nanoseconds
        if (dateValue.containsKey('seconds') && dateValue.containsKey('nanoseconds')) {
          int seconds = dateValue['seconds'] as int? ?? 0;
          int nanoseconds = dateValue['nanoseconds'] as int? ?? 0;
          return DateTime.fromMillisecondsSinceEpoch(seconds * 1000 + (nanoseconds ~/ 1000000));
        } else if (dateValue.containsKey('_seconds')) {
          // Alternative format with _seconds
          int seconds = dateValue['_seconds'] as int? ?? 0;
          return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
        }
      } catch (e) {
        // If conversion fails, return current time
        return DateTime.now();
      }
    }
    
    return DateTime.now();
  }

  @override
  String toString() {
    return 'Course(id: $id, title: $title, price: $price, level: $level)';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Course &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;

  /// Creates an empty Course instance for fallback scenarios
  factory Course.empty() {
    return Course(
      id: '',
      title: 'Untitled Course',
      description: '',
      duration: 0,
      level: 'Beginner',
      isPublished: false,
      createdBy: User.empty(),
      createdAt: DateTime.now(),
    );
  }
}

/// One way to pay for a course: e.g. "Monthly", 1 month, RWF 6,000.
/// [durationValue] null = lifetime access.
class CoursePlan {
  const CoursePlan({this.id, required this.label, required this.price, this.durationValue, this.durationUnit = 'days', this.isActive = true});

  final String? id;
  final String label;
  final double price;
  final int? durationValue;
  final String durationUnit; // days | weeks | months | years
  final bool isActive;

  bool get isLifetime => durationValue == null;

  /// "1 week", "3 months", "Lifetime".
  String get period {
    if (durationValue == null) return 'Lifetime';
    final one = durationUnit.endsWith('s') ? durationUnit.substring(0, durationUnit.length - 1) : durationUnit;
    return '$durationValue ${durationValue == 1 ? one : durationUnit}';
  }

  factory CoursePlan.fromJson(Map<String, dynamic> j) => CoursePlan(
        id: (j['_id'] ?? j['id'])?.toString(),
        label: '${j['label'] ?? ''}',
        price: (j['price'] as num?)?.toDouble() ?? 0,
        durationValue: (j['durationValue'] as num?)?.toInt(),
        durationUnit: '${j['durationUnit'] ?? 'days'}',
        isActive: j['isActive'] != false,
      );

  Map<String, dynamic> toJson() => {
        if (id != null) '_id': id,
        'label': label,
        'price': price,
        'durationValue': durationValue,
        'durationUnit': durationUnit,
        'isActive': isActive,
      };

  CoursePlan copyWith({String? label, double? price, int? durationValue, bool clearDuration = false, String? durationUnit, bool? isActive}) => CoursePlan(
        id: id,
        label: label ?? this.label,
        price: price ?? this.price,
        durationValue: clearDuration ? null : (durationValue ?? this.durationValue),
        durationUnit: durationUnit ?? this.durationUnit,
        isActive: isActive ?? this.isActive,
      );
}
