// Per-course school billing screens on phone and tablet sizes: the billing
// page (paid term and trial), the course picker (pay / trial / record) and
// the super admin course prices page. Fails on any overflow or exception.
//
// Screenshots: flutter test test/school_billing_phone_test.dart --dart-define=SHOTS_DIR=C:/path/to/dir
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:excellencecoachinghub/config/app_theme.dart';
import 'package:excellencecoachinghub/presentation/screens/school_admin/school_admin_dashboard_screen.dart';
import 'package:excellencecoachinghub/presentation/screens/school_admin/sections/billing_section.dart';
import 'package:excellencecoachinghub/presentation/screens/school_admin/sections/course_picker_screen.dart';
import 'package:excellencecoachinghub/services/api/school_service.dart';
import 'package:excellencecoachinghub/services/infrastructure/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _shotsDir = String.fromEnvironment('SHOTS_DIR');

Map<String, dynamic> _course(String id, String title, List<String> levels, {num price = 5000, bool paid = false, bool syllabus = false, bool fits = true, bool custom = false, bool trial = false}) => {
      'id': id,
      'title': title,
      'description': '',
      'thumbnail': null,
      'subject': title.split(' ').first,
      'levels': levels,
      'price': price,
      'customPrice': custom,
      'fitsSchool': fits,
      'inSyllabus': syllabus,
      'paid': paid,
      'paidPrice': paid ? price : null,
      'inTrial': trial,
    };

final _courses = [
  _course('c1', 'Physics for Senior Three (new curriculum)', ['S3'], paid: true),
  _course('c2', 'Chemistry S3', ['S3'], price: 7000, custom: true, syllabus: true),
  _course('c3', 'Mathematics S3 and S4 revision with past papers', ['S3', 'S4'], syllabus: true),
  _course('c4', 'Kinyarwanda S1', ['S1']),
  _course('c5', 'Entrepreneurship S2', ['S2'], trial: true),
  _course('c6', 'Biology S6', ['S6'], fits: false),
];

Map<String, dynamic> _options() => {
      'pricePerCourse': 5000,
      'currency': 'RWF',
      'schoolLevels': ['S1', 'S2', 'S3', 'S4'],
      'courses': _courses,
      'paidCourseIds': ['c1'],
      'paidNotOffered': [],
      'previous': {'courseIds': ['c3', 'c4'], 'from': '2026 Term 2'},
      'suggestedCourseIds': ['c2', 'c3'],
      'perStudent': true,
      'studentsPaid': 0,
      'studentCount': 3,
      'bundles': [
        {'id': 'b1', 'title': 'O level (S1–S3)', 'levels': ['S1', 'S2', 'S3'], 'courseIds': ['c3', 'c4'], 'courseCount': 2, 'price': 3000, 'fitsSchool': true, 'paid': false, 'paidPrice': null},
      ],
      'paidBundleIds': [],
    };

Map<String, dynamic> _terms({required bool trial}) => {
      'terms': [
        if (!trial)
          {
            'id': 't3',
            'academicYear': '2026',
            'term': 3,
            'label': '2026 Term 3',
            'model': 'per_course',
            'startDate': DateTime.now().subtract(const Duration(days: 20)).toIso8601String(),
            'endDate': DateTime.now().add(const Duration(days: 40)).toIso8601String(),
            'billing': {
              'model': 'per_course',
              'status': 'paid',
              'amount': 17000,
              'reference': 'ITP-REF-1',
              'courseCount': 3,
              'courses': [
                {'courseId': 'c1', 'title': 'Physics S3', 'price': 5000, 'source': 'online', 'addedAt': '2026-11-02T10:00:00Z'},
                {'courseId': 'c2', 'title': 'Chemistry S3', 'price': 7000, 'source': 'online', 'addedAt': '2026-11-02T10:00:00Z'},
                {'courseId': 'c3', 'title': 'Mathematics S3', 'price': 5000, 'source': 'manual', 'addedAt': '2026-11-20T10:00:00Z'},
              ],
            },
          },
        {
          'id': 't1',
          'academicYear': '2027',
          'term': 1,
          'label': '2027 Term 1',
          'model': 'per_course',
          'startDate': DateTime.now().add(const Duration(days: 60)).toIso8601String(),
          'endDate': DateTime.now().add(const Duration(days: 150)).toIso8601String(),
          'billing': {'model': 'per_course', 'status': 'unpaid', 'courses': [], 'courseCount': 0},
        },
        {
          'id': 't0',
          'academicYear': '2026',
          'term': 2,
          'label': '2026 Term 2',
          'model': 'per_student',
          'startDate': '2026-05-01T00:00:00Z',
          'endDate': '2026-07-30T00:00:00Z',
          'billing': {'model': 'per_student', 'status': 'paid', 'studentsPaid': 40, 'amount': 120000},
        },
      ],
      'subscription': {
        'status': trial ? 'trial' : 'active',
        'hasAccess': !trial,
        'billingModel': 'per_course',
        'studentLimit': null,
        'daysLeft': trial ? 0 : 40,
        'paidCourseCount': trial ? null : 3,
        'trial': {'active': trial, 'courseLimit': 2, 'courseIds': trial ? ['c5'] : [], 'endsAt': DateTime.now().add(const Duration(days: 12)).toIso8601String()},
      },
      'billingModel': 'per_course',
      'pricePerStudentPerTerm': 0,
      'pricePerCoursePerTerm': 5000,
      'customPriceCount': 1,
      'maxStudents': 0,
      'currency': 'RWF',
    };

class _FakeApi extends ApiClient {
  _FakeApi(this.trial);
  final bool trial;

  @override
  Future<http.Response> get(String url, {Map<String, String>? headers, Map<String, dynamic>? queryParams, bool authenticate = true}) async {
    final path = Uri.parse(url).path;
    Map<String, dynamic> data;
    if (path.endsWith('/terms')) {
      data = _terms(trial: trial);
    } else if (path.endsWith('/trial')) {
      data = {
        'status': trial ? 'trial' : 'active',
        'trial': {'active': trial, 'courseLimit': 2, 'courseIds': ['c5'], 'endsAt': DateTime.now().add(const Duration(days: 12)).toIso8601String(), 'days': 30},
        'courses': _courses,
        'schoolLevels': ['S1', 'S2', 'S3', 'S4'],
      };
    } else {
      data = _options();
    }
    return http.Response(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
  }
}

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      final file = File('$dir/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  await family('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']);
  await family('FlutterTest', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']);
  await family('MaterialIcons', ['materialicons-regular.otf']);
}

final _shotKey = GlobalKey();

Future<void> _show(WidgetTester tester, String name, Widget screen, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme.copyWith(textTheme: AppTheme.lightTheme.textTheme.apply(fontFamily: 'Roboto')),
      home: RepaintBoundary(key: _shotKey, child: screen),
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (_shotsDir.isNotEmpty) {
    await tester.runAsync(() async {
      final boundary = _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shotsDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }
  await tester.pumpWidget(const SizedBox.shrink());
}

SchoolCtx _ctx({bool superAdmin = false}) => SchoolCtx(
      schoolId: 's1',
      superAdmin: superAdmin,
      svc: SchoolService(),
      school: {
        'id': 's1',
        'name': 'Groupe Scolaire Kigali',
        'code': 'GSK',
        'billingModel': 'per_course',
        'pricePerCoursePerTerm': 5000,
        'coursePrices': [{'courseId': 'c2', 'price': 7000}],
        'studentCount': 412,
        'graceDays': 21,
        'trial': {'courseLimit': 2, 'days': 30},
      },
      reloadSchool: () async {},
      go: (_) {},
    );

Widget _section(Widget child) => Scaffold(appBar: AppBar(title: const Text('School')), body: child);

void main() {
  setUpAll(_loadFonts);

  final screens = <String, (bool, Widget Function())>{
    'billing_per_course': (false, () => _section(BillingSection(c: _ctx()))),
    'billing_trial': (true, () => _section(BillingSection(c: _ctx()))),
    'billing_super_admin': (false, () => _section(BillingSection(c: _ctx(superAdmin: true)))),
    'picker_pay': (false, () => CoursePickerScreen(title: 'Choose courses — 2026 Term 3', data: _options(), initial: const {'c2', 'c3'})),
    'picker_trial': (true, () => CoursePickerScreen(title: 'Free trial courses', data: _options(), mode: CoursePickMode.trial, limit: 2, initial: const {'c5'}, locked: const {'c5'})),
    'picker_record': (false, () => CoursePickerScreen(title: 'Courses on 2026 Term 3', data: _options(), mode: CoursePickMode.record, initial: const {'c1'})),
    'course_prices': (false, () => SchoolCoursePricesScreen(c: _ctx(superAdmin: true))),
  };

  for (final size in const [Size(360, 740), Size(390, 844), Size(820, 1180)]) {
    for (final e in screens.entries) {
      testWidgets('${e.key} @ ${size.width.toInt()}', (tester) async {
        SchoolService.testClient = _FakeApi(e.value.$1);
        await _show(tester, '${e.key}_${size.width.toInt()}', e.value.$2(), size: size);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('pay picker: total counts only new courses; paid ones are locked', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    CoursePick? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async => result = await CoursePickerScreen.open(context, title: 'Pick', data: _options(), initial: {'c2'}),
                child: const Text('open'),
              ),
            ),
          )),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Chemistry (7000, custom price) is preselected; Physics is paid (locked, not counted).
    expect(find.text('RWF 7,000'), findsWidgets);
    final maths = find.text('Mathematics S3 and S4 revision with past papers');
    await tester.ensureVisible(maths);
    await tester.pumpAndSettle();
    await tester.tap(maths);
    await tester.pumpAndSettle();
    // Prices are per student: 3 registered students by default.
    expect(find.text('RWF 36,000'), findsOneWidget);
    // One more student → (7000 + 5000) × 4.
    final plus = find.byKey(const ValueKey('students-plus'));
    await tester.ensureVisible(plus);
    await tester.pumpAndSettle();
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.text('RWF 48,000'), findsOneWidget);
    await tester.tap(find.text('Continue to payment'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.courseIds.toSet(), {'c2', 'c3'});
    expect(result!.students, 4);
    expect(result!.total, 48000);
  });

  testWidgets('trial picker stops at the limit', (tester) async {
    await tester.pumpWidget(MaterialApp(home: CoursePickerScreen(title: 'Trial', data: _options(), mode: CoursePickMode.trial, limit: 2, initial: const {'c5'}, locked: const {'c5'})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chemistry S3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kinyarwanda S1'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2 free courses'), findsOneWidget);
  });

  testWidgets('a course pack: its courses are included, the pack is priced per student', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    CoursePick? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async => result = await CoursePickerScreen.open(context, title: 'Pick', data: _options(), initial: {'c3'}),
                child: const Text('open'),
              ),
            ),
          )),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Maths alone: 5000 × 3 students.
    expect(find.text('RWF 15,000'), findsOneWidget);
    final pack = find.byKey(const ValueKey('pack-b1'));
    await tester.ensureVisible(pack);
    await tester.pumpAndSettle();
    await tester.tap(pack);
    await tester.pumpAndSettle();
    // Maths is in the pack now: only the pack is charged, 3000 × 3.
    expect(find.text('RWF 9,000'), findsOneWidget);
    expect(find.textContaining('In pack: O level'), findsWidgets);
    await tester.tap(find.text('Continue to payment'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.bundleIds, ['b1']);
    expect(result!.courseIds, isEmpty);
    expect(result!.total, 9000);
  });
}
