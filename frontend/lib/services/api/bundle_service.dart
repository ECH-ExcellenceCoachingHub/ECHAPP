import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../config/api_config.dart';
import '../../models/course_bundle.dart';
import '../infrastructure/api_client.dart';

/// Course packs: browse and buy (learners), manage (admin).
class BundleService {
  BundleService({ApiClient? apiClient}) : _api = apiClient ?? testClient ?? ApiClient();

  /// Tests only.
  static ApiClient? testClient;

  final ApiClient _api;
  static String get _base => '${ApiConfig.baseUrl}/bundles';

  dynamic _data(http.Response r) {
    Map<String, dynamic> json;
    try {
      json = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException(r.statusCode >= 500 ? 'The server is not answering right now. Please try again.' : 'Unexpected answer from the server.', r.statusCode);
    }
    if (r.statusCode >= 200 && r.statusCode < 300 && json['success'] != false) return json['data'];
    throw ApiException('${json['message'] ?? 'Something went wrong'}', r.statusCode);
  }

  List<CourseBundle> _list(dynamic d) =>
      (((d as Map?)?['bundles'] as List?) ?? const []).whereType<Map>().map((e) => CourseBundle.fromJson(Map<String, dynamic>.from(e))).toList();

  /// Packs on sale to private learners; [courseId]: only packs holding that course.
  Future<List<CourseBundle>> list({String? courseId}) async =>
      _list(_data(await _api.get(_base, queryParams: courseId != null ? {'courseId': courseId} : null)));

  Future<CourseBundle> get(String id) async => CourseBundle.fromJson(Map<String, dynamic>.from(_data(await _api.get('$_base/$id')) as Map));

  // ── Admin ──
  Future<List<CourseBundle>> adminList() async => _list(_data(await _api.get('$_base/admin/list')));

  /// How many courses a pack with these levels/courses would hold.
  Future<Map<String, dynamic>> preview({required List<String> levels, required List<String> courseIds}) async =>
      Map<String, dynamic>.from(_data(await _api.post('$_base/admin/preview', body: {'levels': levels, 'courseIds': courseIds})) as Map);

  Future<CourseBundle> save(Map<String, dynamic> body, {String? id}) async {
    final r = id == null ? await _api.post(_base, body: body) : await _api.put('$_base/$id', body: body);
    return CourseBundle.fromJson(Map<String, dynamic>.from(_data(r) as Map));
  }

  /// Returns the server's message (a pack already bought is switched off, not deleted).
  Future<String> remove(String id) async {
    final r = await _api.delete('$_base/$id');
    _data(r);
    try {
      return '${(jsonDecode(r.body) as Map)['message'] ?? 'Course pack removed'}';
    } catch (_) {
      return 'Course pack removed';
    }
  }
}
