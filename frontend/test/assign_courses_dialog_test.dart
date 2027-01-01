// Admin "Give courses" (2027-01-01): course packs first, the learner's class
// suggested; a pack's courses are not picked again; the pack option is sent.
import 'package:excellencecoachinghub/models/course.dart';
import 'package:excellencecoachinghub/models/course_bundle.dart';
import 'package:excellencecoachinghub/presentation/screens/admin/assign_courses_dialog.dart';
import 'package:excellencecoachinghub/services/admin_service.dart';
import 'package:excellencecoachinghub/services/api/bundle_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CourseBundle _pack(String id, String title, List<String> levels, Map<String, int> counts) => CourseBundle.fromJson({
      'id': id,
      'title': title,
      'levels': levels,
      'forPrivate': true,
      'isActive': true,
      'courseCount': counts.values.fold<int>(0, (a, b) => a + b),
      'levelCounts': counts,
      'pricingPlans': [
        {'id': '$id-t', 'label': 'Term', 'price': 5000, 'durationValue': 3, 'durationUnit': 'months'},
        {'id': '$id-m', 'label': 'Monthly', 'price': 2500, 'durationValue': 1, 'durationUnit': 'months'},
      ],
    });

Course _course(String id, String title, String level) => Course.fromJson({
      'id': id,
      'title': title,
      'description': '',
      'price': 1050,
      'duration': 10,
      'level': 'beginner',
      'isPublished': true,
      'createdBy': 'x',
      'schoolAccess': {'enabled': true, 'levels': [level]},
      'pricingPlans': [
        {'id': '$id-m', 'label': 'Monthly', 'price': 1050, 'durationValue': 1, 'durationUnit': 'months'},
      ],
    });

class _Packs extends BundleService {
  @override
  Future<List<CourseBundle>> adminList() async => [
        _pack('s1', 'O level (S1–S3)', ['S1', 'S2', 'S3'], {'S1': 5, 'S2': 5, 'S3': 5}),
        _pack('p', 'Upper primary (P4–P6)', ['P4', 'P5', 'P6'], {'P4': 4, 'P5': 4, 'P6': 4}),
      ];

  @override
  Future<CourseBundle> get(String id) async => CourseBundle.fromJson({
        'id': id,
        'title': 'x',
        'courses': [
          {'id': 'math6', 'title': 'Maths P6', 'levels': ['P6']},
        ],
      });
}

class _Admin extends AdminService {
  Map<String, dynamic>? sent;
  @override
  Future<Map<String, dynamic>> assignCourses(String studentId,
      {required List<String> courseIds,
      required String mode,
      int? trialDays,
      String? paymentMethod,
      String? reference,
      String? contactInfo,
      String? notes,
      Map<String, String>? plans,
      Map<String, String>? bundles}) async {
    sent = {'courseIds': courseIds, 'mode': mode, 'bundles': bundles};
    return {
      'results': [
        {'bundleId': 'p', 'title': 'Upper primary (P4–P6) (pack)', 'ok': true, 'message': 'Paid Term · RWF 5,000 recorded'},
      ],
    };
  }
}

void main() {
  testWidgets('packs first with the learner\'s class suggested; a pack covers its courses; the option is sent', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final admin = _Admin();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AssignCoursesDialog(
          studentId: 'u1',
          studentName: 'Ama',
          studentLevel: 'P6',
          courses: [_course('math6', 'Maths P6', 'P6'), _course('eng6', 'English P6', 'P6'), _course('bio2', 'Biology S2', 'S2')],
          enrolled: const {},
          bundleService: _Packs(),
          admin: admin,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // The learner's pack is first and suggested, told from their class.
    expect(find.text('Suggested · P6'), findsOneWidget);
    expect(find.textContaining('4 P6 courses · 12 in all'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Upper primary (P4–P6)')).dy, lessThan(tester.getTopLeft(find.text('O level (S1–S3)')).dy));
    // Courses are filtered to the learner's class.
    expect(find.text('Biology S2'), findsNothing);
    expect(find.text('English P6'), findsOneWidget);

    // Already paid: pick English alone, then the pack with its Term option.
    await tester.tap(find.text('Already paid'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maths P6'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assign-pack-p')));
    await tester.pumpAndSettle();
    expect(find.text('in the pack you picked'), findsOneWidget, reason: 'Maths P6 is in the pack: not picked again');
    await tester.tap(find.byKey(const Key('assign-pack-plan-p-t')));
    await tester.pumpAndSettle();
    expect(find.textContaining('total RWF 5,000'), findsOneWidget);

    await tester.tap(find.byKey(const Key('assign-submit')));
    await tester.pumpAndSettle();
    expect(admin.sent!['mode'], 'paid');
    expect(admin.sent!['courseIds'], isEmpty);
    expect(admin.sent!['bundles'], {'p': 'p-t'});
    expect(find.text('Paid Term · RWF 5,000 recorded'), findsOneWidget);
  });
}
