
import 'dart:convert';

import '../../models/course.dart';
import '../infrastructure/api_client.dart';
import '../../config/api_config.dart';

/// Holds a paginated page of courses plus metadata
class PagedCoursesResult {
  final List<Course> courses;
  final int currentPage;
  final int totalPages;
  final int total;
  final bool hasNextPage;

  const PagedCoursesResult({
    required this.courses,
    required this.currentPage,
    required this.totalPages,
    required this.total,
    required this.hasNextPage,
  });
}

/// Service for course-related API operations
class CourseService {
  final ApiClient _apiClient;

  CourseService({ApiClient? apiClient}) : _apiClient = apiClient ?? ApiClient();

  /// Search courses by query
  Future<List<Course>> searchCourses(String query, {bool showUnpublished = false}) async {
    try {
      final queryParams = <String, dynamic>{
        'search': query,
      };
      if (showUnpublished) {
        queryParams['showUnpublished'] = 'true';
      }

      final response = await _apiClient.get(
        ApiConfig.courses,
        queryParams: queryParams,
      );

      response.validateStatus();
      
      final apiResponse = response.toApiResponseList(Course.fromJson);

      if (apiResponse.success && apiResponse.data != null) {
        return apiResponse.data!;
      } else {
        throw ApiException(apiResponse.message);
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to search courses: $e');
    }
  }

  /// Get all courses with optional category filter (up to 1000 results in one request)
  Future<List<Course>> getAllCourses({String? categoryId, bool showUnpublished = false}) async {
    try {
      final queryParams = <String, dynamic>{'limit': '1000'};
      if (categoryId != null) {
        queryParams['category'] = categoryId;
      }
      if (showUnpublished) {
        queryParams['showUnpublished'] = 'true';
      }

      print('CourseService: Fetching courses with params: $queryParams');
      
      final response = await _apiClient.get(
        ApiConfig.courses,
        queryParams: queryParams,
      );

      response.validateStatus();
      
      final apiResponse = response.toApiResponseList(Course.fromJson);
      
      print('CourseService: API Response success: ${apiResponse.success}');
      print('CourseService: API Response data length: ${apiResponse.data?.length ?? 0}');
      if (apiResponse.data != null && apiResponse.data!.isNotEmpty) {
        print('CourseService: First course thumbnail: ${apiResponse.data![0].thumbnail ?? "null"}');
      }

      if (apiResponse.success && apiResponse.data != null) {
        return apiResponse.data!;
      } else {
        throw ApiException(apiResponse.message);
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to fetch courses: $e');
    }
  }

  /// Get a single page of courses with full pagination metadata
  Future<PagedCoursesResult> getCoursesPaged({
    int page = 1,
    int limit = 20,
    String? categoryId,
    String? search,
    String? level,
    bool showUnpublished = false,
  }) async {
    try {
      final queryParams = <String, dynamic>{
        'page': page.toString(),
        'limit': limit.toString(),
      };
      if (categoryId != null) queryParams['category'] = categoryId;
      if (search != null && search.isNotEmpty) queryParams['search'] = search;
      if (level != null) queryParams['level'] = level;
      if (showUnpublished) queryParams['showUnpublished'] = 'true';

      final response = await _apiClient.get(ApiConfig.courses, queryParams: queryParams);
      response.validateStatus();

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final dataMap = json['data'] as Map<String, dynamic>? ?? {};
      final rawList = dataMap['courses'] as List? ?? [];
      final courses = rawList
          .map((item) => Course.fromJson(item as Map<String, dynamic>))
          .toList();

      return PagedCoursesResult(
        courses: courses,
        currentPage: (dataMap['currentPage'] as num?)?.toInt() ?? page,
        totalPages: (dataMap['totalPages'] as num?)?.toInt() ?? 1,
        total: (dataMap['total'] as num?)?.toInt() ?? courses.length,
        hasNextPage: dataMap['hasNextPage'] as bool? ?? false,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to fetch courses: $e');
    }
  }

  /// Courses of one learning path: a class ([classLevel]) or Skills & Careers
  /// ([skills], optionally limited to [categoryIds]). One request, up to 300.
  Future<List<Course>> getPathCourses({String? classLevel, bool skills = false, List<String> categoryIds = const [], String? search}) async {
    final queryParams = <String, dynamic>{'page': '1', 'limit': '300'};
    if (classLevel != null) queryParams['classLevels'] = classLevel;
    if (skills) queryParams['track'] = 'skills';
    if (categoryIds.isNotEmpty) queryParams['categories'] = categoryIds.join(',');
    if (search != null && search.trim().isNotEmpty) queryParams['search'] = search.trim();
    final response = await _apiClient.get(ApiConfig.courses, queryParams: queryParams);
    response.validateStatus();
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final rawList = (json['data'] as Map<String, dynamic>?)?['courses'] as List? ?? [];
    return rawList.map((item) => Course.fromJson(item as Map<String, dynamic>)).toList();
  }

  /// Section and lesson titles of a course, and which lesson is free (no content).
  Future<CourseOutline> getCourseOutline(String courseId) async {
    final response = await _apiClient.get('${ApiConfig.baseUrl}/lessons/course/$courseId/outline');
    response.validateStatus();
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return CourseOutline.fromJson(Map<String, dynamic>.from(json['data'] as Map? ?? const {}));
  }

  /// Get course by ID
  Future<Course> getCourseById(String id) async {
    try {
      final response = await _apiClient.get('${ApiConfig.courses}/$id');
      response.validateStatus();
      
      final apiResponse = response.toApiResponse(Course.fromJson);
      
      if (apiResponse.success && apiResponse.data != null) {
        return apiResponse.data!;
      } else {
        throw ApiException(apiResponse.message);
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to fetch course: $e');
    }
  }

  /// Create a new course
  Future<Course> createCourse({
    required String title,
    required String description,
    required double price,
    required int duration,
    String? durationUnit,
    required String level,
    String? thumbnail,
    String? instructorName,
    String? categoryId,
    bool? isPublished,
    List<String>? learningObjectives,
    List<String>? requirements,
    int? accessDuration,
    String? accessDurationUnit,
    int? accessDurationDays,
    List<Map<String, dynamic>>? pricingPlans,
  }) async {
    try {
      final requestBody = {
        'title': title,
        'description': description,
        'price': price,
        'duration': duration,
        'durationUnit': durationUnit ?? 'minutes',
        'level': level,
        if (thumbnail != null) 'thumbnail': thumbnail,
        if (instructorName != null) 'instructorName': instructorName,
        if (categoryId != null) 'categoryId': categoryId,
        if (isPublished != null) 'isPublished': isPublished,
        if (learningObjectives != null) 'learningObjectives': learningObjectives,
        if (requirements != null) 'requirements': requirements,
        if (accessDuration != null) 'accessDuration': accessDuration,
        if (accessDurationUnit != null) 'accessDurationUnit': accessDurationUnit,
        if (accessDurationDays != null) 'accessDurationDays': accessDurationDays,
        if (pricingPlans != null) 'pricingPlans': pricingPlans,
      };

      final response = await _apiClient.post(
        ApiConfig.courses,
        body: requestBody,
      );

      response.validateStatus();
      final apiResponse = response.toApiResponse(Course.fromJson);
      
      if (apiResponse.success && apiResponse.data != null) {
        return apiResponse.data!;
      } else {
        throw ApiException(apiResponse.message);
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to create course: $e');
    }
  }

  /// Update an existing course
  Future<Course> updateCourse({
    required String id,
    String? title,
    String? description,
    double? price,
    int? duration,
    String? durationUnit,
    String? level,
    String? thumbnail,
    String? instructorName,
    String? categoryId,
    bool? isPublished,
    List<String>? learningObjectives,
    List<String>? requirements,
    int? accessDuration,
    String? accessDurationUnit,
    int? accessDurationDays,
    List<Map<String, dynamic>>? pricingPlans,
  }) async {
    try {
      final requestBody = <String, dynamic>{
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (price != null) 'price': price,
        if (duration != null) 'duration': duration,
        if (durationUnit != null) 'durationUnit': durationUnit,
        if (level != null) 'level': level,
        if (thumbnail != null) 'thumbnail': thumbnail,
        if (instructorName != null) 'instructorName': instructorName,
        if (categoryId != null) 'categoryId': categoryId,
        if (isPublished != null) 'isPublished': isPublished,
        if (learningObjectives != null) 'learningObjectives': learningObjectives,
        if (requirements != null) 'requirements': requirements,
        if (accessDuration != null) 'accessDuration': accessDuration,
        if (accessDurationUnit != null) 'accessDurationUnit': accessDurationUnit,
        if (accessDurationDays != null) 'accessDurationDays': accessDurationDays,
        if (pricingPlans != null) 'pricingPlans': pricingPlans,
      };

      print('=== UPDATE COURSE API CALL ===');
      print('Course ID: $id');
      print('Request Body: $requestBody');
      print('Category ID in request: ${requestBody['categoryId']}');
      print('==============================');

      final response = await _apiClient.put(
        '${ApiConfig.courses}/$id',
        body: requestBody,
      );

      response.validateStatus();
      final apiResponse = response.toApiResponse(Course.fromJson);
      
      if (apiResponse.success && apiResponse.data != null) {
        return apiResponse.data!;
      } else {
        throw ApiException(apiResponse.message);
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to update course: $e');
    }
  }

  /// Delete a course
  Future<void> deleteCourse(String id) async {
    try {
      final response = await _apiClient.delete('${ApiConfig.courses}/$id');
      response.validateStatus();
      
      final apiResponse = response.toApiResponse((_) => null);
      
      if (!apiResponse.success) {
        throw ApiException(apiResponse.message);
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to delete course: $e');
    }
  }

  /// Get recommended courses for the user
  Future<List<Course>> getRecommendedCourses({int limit = 8}) async {
    try {
      final response = await _apiClient.get(
        '${ApiConfig.courses}/recommendations',
        queryParams: {'limit': limit.toString()},
      );

      response.validateStatus();
      final apiResponse = response.toApiResponseList(Course.fromJson);

      if (apiResponse.success && apiResponse.data != null) {
        return apiResponse.data!;
      } else {
        throw ApiException(apiResponse.message);
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Failed to fetch recommended courses: $e');
    }
  }

  /// Dispose of resources
  void dispose() {
    _apiClient.dispose();
  }
}


/// What a course teaches, for its page before paying.
class CourseOutline {
  const CourseOutline({this.sections = const [], this.freeLessonId, this.lessonCount = 0});
  final List<OutlineSection> sections;
  final String? freeLessonId;
  final int lessonCount;

  factory CourseOutline.fromJson(Map<String, dynamic> j) => CourseOutline(
        sections: [for (final s in (j['sections'] as List? ?? const [])) if (s is Map) OutlineSection.fromJson(Map<String, dynamic>.from(s))],
        freeLessonId: j['freeLessonId'] as String?,
        lessonCount: (j['lessonCount'] as num?)?.toInt() ?? 0,
      );
}

class OutlineSection {
  const OutlineSection({required this.title, this.lessons = const []});
  final String title;
  final List<OutlineLesson> lessons;

  factory OutlineSection.fromJson(Map<String, dynamic> j) => OutlineSection(
        title: '${j['title'] ?? ''}',
        lessons: [for (final l in (j['lessons'] as List? ?? const [])) if (l is Map) OutlineLesson.fromJson(Map<String, dynamic>.from(l))],
      );
}

class OutlineLesson {
  const OutlineLesson({required this.id, required this.title, this.duration = 0, this.free = false});
  final String id;
  final String title;
  final int duration;
  final bool free;

  factory OutlineLesson.fromJson(Map<String, dynamic> j) => OutlineLesson(
        id: '${j['id']}',
        title: '${j['title'] ?? ''}',
        duration: (j['duration'] as num?)?.toInt() ?? 0,
        free: j['free'] == true,
      );
}
