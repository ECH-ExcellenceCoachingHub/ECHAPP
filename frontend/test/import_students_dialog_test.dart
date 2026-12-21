// Bulk student import dialog: paste → check list → preview → import.
// Screenshots: flutter test test/import_students_dialog_test.dart --dart-define=SHOTS_DIR=C:/path/to/dir
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:excellencecoachinghub/config/app_theme.dart';
import 'package:excellencecoachinghub/presentation/screens/school/class_detail_screen.dart';
import 'package:excellencecoachinghub/services/api/school_service.dart';
import 'package:excellencecoachinghub/services/infrastructure/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _shotsDir = String.fromEnvironment('SHOTS_DIR');

class _FakeApi extends ApiClient {
  final posts = <String, Object?>{};

  @override
  Future<http.Response> post(String url, {Object? body, Map<String, String>? headers, bool authenticate = true}) async {
    final path = Uri.parse(url).path;
    posts[path] = body;
    final data = path.endsWith('/parse-list')
        ? {
            'rows': [
              {'fullName': 'Aline Mukamana', 'gender': 'female', 'dateOfBirth': '2011-03-02', 'guardians': [{'name': 'Paul Habimana', 'phone': '0788123456'}]},
              {'fullName': 'Eric Niyonzima', 'gender': 'male'},
              {'fullName': 'Grace Uwase'},
            ],
            'skipped': ['GS Kigali class list', 'Total: 3'],
            'max': 500,
          }
        : {
            'results': [
              {'row': 1, 'ok': true, 'student': {'fullName': 'Aline Mukamana'}, 'credentials': {'studentCode': 'GSK260001', 'pin': '123456'}},
              {'row': 2, 'ok': true, 'student': {'fullName': 'Eric Niyonzima'}, 'credentials': {'studentCode': 'GSK260002', 'pin': '654321'}},
            ],
          };
    return http.Response(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': 'application/json'});
  }
}

final _key = GlobalKey();

Future<void> _shot(WidgetTester tester, String name) async {
  if (_shotsDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_shotsDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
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

void main() {
  setUpAll(() async {
    if (_shotsDir.isNotEmpty) await _loadFonts();
  });

  testWidgets('paste, check, untick one, import', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    final svc = SchoolService(apiClient: api);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: RepaintBoundary(
        key: _key,
        child: Scaffold(body: ImportStudentsDialog(svc: svc, schoolId: 's1', classroomId: 'c1', className: 'S2 A')),
      ),
    ));
    expect(find.text('Upload a file'), findsOneWidget);
    await _shot(tester, 'import_1_input');

    await tester.enterText(find.byType(TextField), '1. Aline Mukamana F\n2. Eric Niyonzima M\nGrace Uwase');
    await tester.tap(find.text('Check list'));
    await _settle(tester);
    expect(find.text('3 students found'), findsOneWidget);
    expect((api.posts['/api/schools/s1/students/parse-list'] as Map)['text'], contains('Aline Mukamana'));
    await _shot(tester, 'import_2_preview');

    await tester.tap(find.text('3. Grace Uwase'));
    await tester.pump();
    expect(find.text('Import 2 students'), findsOneWidget);
    await tester.tap(find.text('Import 2 students'));
    await _settle(tester);
    final sent = (api.posts.entries.firstWhere((e) => e.key.endsWith('/students/import')).value as Map)['students'] as List;
    expect(sent.map((r) => r['fullName']), ['Aline Mukamana', 'Eric Niyonzima']);
    expect(sent.first.containsKey('keep'), isFalse);
    expect(find.text('2 registered, 0 not'), findsOneWidget);
  });
}
