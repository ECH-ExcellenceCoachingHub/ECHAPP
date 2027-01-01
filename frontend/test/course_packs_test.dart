// Course packs: the learner's pack page (courses, saving, plan choice) and the
// admin pack list + editor (levels by group, preview, save body).
import 'dart:convert';

import 'package:excellencecoachinghub/models/course_bundle.dart';
import 'package:excellencecoachinghub/presentation/screens/admin/course_packs_screen.dart';
import 'package:excellencecoachinghub/presentation/screens/courses/course_bundles.dart';
import 'package:excellencecoachinghub/services/api/bundle_service.dart';
import 'package:excellencecoachinghub/services/api/course_service.dart';
import 'package:excellencecoachinghub/services/infrastructure/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

Map<String, dynamic> _pack({Map<String, dynamic>? myPass}) => {
      'id': 'b1',
      'title': 'Upper primary',
      'description': 'Every P4–P6 course.',
      'levels': ['P4', 'P5', 'P6'],
      'courseIds': [],
      'forPrivate': true,
      'forSchools': true,
      'isActive': true,
      'price': 10000,
      'pricingPlans': [
        {'id': 'p1', 'label': 'Monthly', 'price': 10000, 'durationValue': 1, 'durationUnit': 'months', 'isActive': true},
        {'id': 'p2', 'label': 'Term', 'price': 25000, 'durationValue': 3, 'durationUnit': 'months', 'isActive': true},
      ],
      'schoolPricePerStudent': 3000,
      'courseCount': 3,
      'schoolCourseCount': 3,
      'passes': 2,
      'myPass': myPass,
      'courses': [
        {'id': 'c1', 'title': 'Maths P4', 'price': 9000, 'levels': ['P4']},
        {'id': 'c2', 'title': 'English P5', 'price': 9000, 'levels': ['P5']},
        {'id': 'c3', 'title': 'Science P6', 'price': 9000, 'levels': ['P6']},
      ],
      'separatePrice': 27000,
    };

class _FakeApi extends ApiClient {
  _FakeApi({this.myPass});
  final Map<String, dynamic>? myPass;
  final sent = <String, Object?>{};

  http.Response _ok(Object? data) => http.Response(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': 'application/json; charset=utf-8'});

  @override
  Future<http.Response> get(String url, {Map<String, String>? headers, Map<String, dynamic>? queryParams, bool authenticate = true}) async {
    final path = Uri.parse(url).path;
    if (path.endsWith('/bundles/admin/list')) return _ok({'bundles': [_pack()]});
    if (path.endsWith('/bundles/b1')) return _ok(_pack(myPass: myPass));
    if (path.endsWith('/bundles')) return _ok({'bundles': [_pack(myPass: myPass)]});
    return http.Response(jsonEncode({'success': false, 'message': 'not here'}), 404);
  }

  @override
  Future<http.Response> post(String url, {Object? body, Map<String, String>? headers, bool authenticate = true}) async {
    final path = Uri.parse(url).path;
    sent['POST $path'] = body;
    if (path.endsWith('/admin/preview')) {
      final levels = ((body as Map)['levels'] as List).length;
      return _ok({'courseCount': levels, 'schoolCourseCount': levels, 'courses': [for (var i = 0; i < levels; i++) {'id': 'x$i', 'title': 'Course $i'}]});
    }
    return _ok(_pack());
  }

  @override
  Future<http.Response> put(String url, {Object? body, Map<String, String>? headers, bool authenticate = true}) async {
    sent['PUT ${Uri.parse(url).path}'] = body;
    return _ok(_pack());
  }
}

void main() {
  test('a pack parses; levels show as their group name', () {
    final b = CourseBundle.fromJson(_pack(myPass: {'endsAt': '2027-01-29T00:00:00.000Z', 'active': true, 'plan': 'Monthly'}));
    expect(b.activePlans.length, 2);
    expect(b.courses.length, 3);
    expect(b.myPass!.active, true);
    expect(levelsLabel(b.levels), 'Upper primary (P4–P6)');
    expect(levelsLabel(['P4', 'S1']), 'P4, S1');
  });

  testWidgets('learner: the pack page lists its courses, the saving, and the plans', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    BundleService.testClient = _FakeApi();
    addTearDown(() => BundleService.testClient = null);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: BundleDetailScreen(bundleId: 'b1'))));
    await tester.pumpAndSettle();
    expect(find.text('Upper primary'), findsOneWidget);
    expect(find.text('Science P6'), findsOneWidget);
    expect(find.textContaining('cost RWF 27,000'), findsOneWidget);
    await tester.tap(find.text('Choose a plan · from RWF 10,000'));
    await tester.pumpAndSettle();
    // One chooser: both pack options, the term preselected as the best value.
    expect(find.text('Choose how you want to learn'), findsOneWidget);
    expect(find.text('Upper primary'), findsNWidgets(3), reason: 'the page title and both options');
    expect(find.textContaining('Whole term (3 months)'), findsOneWidget);
    expect(find.text('Best value'), findsOneWidget);
    expect(find.text('Virtual Lab'), findsOneWidget, reason: 'the pack contents say the Virtual Lab is included');
    expect(find.text('Continue · RWF 25,000'), findsOneWidget);
    await tester.pump(const Duration(seconds: 16)); // the auth check's start-up timer
  });

  testWidgets('learner: a running pass shows its end date and offers to extend', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    BundleService.testClient = _FakeApi(myPass: {'endsAt': DateTime(2027, 1, 29).toIso8601String(), 'active': true, 'plan': 'Monthly'});
    addTearDown(() => BundleService.testClient = null);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: BundleDetailScreen(bundleId: 'b1'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('open until 29/1/2027'), findsOneWidget);
    expect(find.text('Extend the pack'), findsOneWidget);
  });

  testWidgets('admin: pack list, then the editor sends levels, plans and the school price', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    final svc = BundleService(apiClient: api);
    await tester.pumpWidget(MaterialApp(home: CoursePacksScreen(service: svc)));
    await tester.pumpAndSettle();
    expect(find.text('Upper primary'), findsOneWidget);
    expect(find.textContaining('RWF 3,000 per student per term'), findsOneWidget);

    // Edit: add O level to the pack and save.
    await tester.pumpWidget(MaterialApp(home: CoursePackEditor(service: svc, pack: CourseBundle.fromJson(_pack()), courseService: CourseService(apiClient: api))));
    await tester.pumpAndSettle();
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('O level'), 200, scrollable: scroll);
    await tester.tap(find.text('O level'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.textContaining('courses for learners'), 200, scrollable: scroll);
    expect(find.textContaining('6 courses for learners'), findsOneWidget);
    final save = find.byKey(const ValueKey('save-pack'));
    await tester.scrollUntilVisible(save, 300, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final body = api.sent.entries.firstWhere((e) => e.key.startsWith('PUT')).value as Map;
    expect((body['levels'] as List).toSet(), {'P4', 'P5', 'P6', 'S1', 'S2', 'S3'});
    expect(body['schoolPricePerStudent'], 3000);
    expect((body['pricingPlans'] as List).length, 2);
  });

  testWidgets('admin: a new pack needs levels or courses before saving', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    await tester.pumpWidget(MaterialApp(home: CoursePackEditor(service: BundleService(apiClient: api), courseService: CourseService(apiClient: api))));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('save-pack'));
    await tester.scrollUntilVisible(save, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Give the pack a name'), findsOneWidget);
    expect(api.sent.keys.where((k) => !k.contains('preview')), isEmpty);
  });
}
