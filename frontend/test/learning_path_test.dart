// Learning path (2026-12-31): School Learning (one class) or Skills & Careers,
// asked once of private students; one plan chooser for course + pack.
import 'package:excellencecoachinghub/models/course.dart';
import 'package:excellencecoachinghub/models/course_bundle.dart';
import 'package:excellencecoachinghub/models/user.dart';
import 'package:excellencecoachinghub/presentation/router/post_auth_navigation.dart';
import 'package:excellencecoachinghub/utils/learning_path.dart';
import 'package:excellencecoachinghub/widgets/course/learning_plan_chooser.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

User _user({String role = 'student', String? track, String? level, String? schoolId, bool done = true, String? phone = '0788000000'}) => User.fromJson({
      'id': 'u1',
      'fullName': 'Ama Learner',
      'email': 'a@t.rw',
      'phone': phone,
      'role': role,
      'hasCompletedOnboarding': done,
      'learningTrack': track,
      'classLevel': level,
      'schoolId': schoolId,
    });

Course _course({double price = 1050, List<Map<String, dynamic>>? plans, List<String> levels = const ['S2']}) => Course.fromJson({
      'id': 'c1',
      'title': 'Mathematics S2',
      'description': '',
      'price': price,
      'duration': 10,
      'level': 'beginner',
      'isPublished': true,
      'createdBy': 'x',
      'schoolAccess': {'enabled': true, 'levels': levels},
      'pricingPlans': plans ?? [
        {'label': 'Monthly', 'price': 1050, 'durationValue': 1, 'durationUnit': 'months'},
      ],
    });

CourseBundle _pack({List<String> levels = const ['S1', 'S2', 'S3']}) => CourseBundle.fromJson({
      'id': 'b1',
      'title': 'O level',
      'levels': levels,
      'forPrivate': true,
      'isActive': true,
      'price': 2500,
      'courseCount': 14,
      'levelCounts': {'S1': 5, 'S2': 4, 'S3': 5},
      'pricingPlans': [
        {'id': 'm', 'label': 'Monthly', 'price': 2500, 'durationValue': 1, 'durationUnit': 'months'},
        {'id': 't', 'label': 'Term', 'price': 5000, 'durationValue': 3, 'durationUnit': 'months'},
      ],
    });

void main() {
  group('who is asked', () {
    test('a private student without a path is asked, even after onboarding', () {
      expect(nextOnboardingRoute(_user()), '/learning-path');
      expect(userNeedsLearningPath(_user(track: 'school')), isTrue, reason: 'School Learning needs a class');
    });

    test('a chosen path is never asked again', () {
      expect(nextOnboardingRoute(_user(track: 'school', level: 'S2')), isNull);
      expect(nextOnboardingRoute(_user(track: 'skills')), isNull);
    });

    test('no phone step: a new learner without a phone goes straight in', () {
      expect(nextOnboardingRoute(_user(track: 'school', level: 'P6', done: false, phone: null)), isNull);
    });

    test('school students, parents and teachers are never asked', () {
      expect(nextOnboardingRoute(_user(schoolId: 's1')), isNull);
      expect(userNeedsLearningPath(_user(role: 'instructor')), isFalse);
      expect(userNeedsLearningPath(_user(role: 'parent')), isFalse);
    });

    test('the user model keeps the path', () {
      final u = _user(track: 'school', level: 'S2');
      expect(u.isSchoolTrack, isTrue);
      expect(User.fromJson(u.toJson()).classLevel, 'S2');
    });
  });

  group('classes, packs, prices', () {
    test('bands match the packs on sale', () {
      expect(LearningPath.bandOf('S2'), ['S1', 'S2', 'S3']);
      expect(LearningPath.bandRange('S5'), 'S4–S6');
      expect(LearningPath.bandName('P4'), 'Upper primary');
    });

    test('the pack for a class is the narrowest one holding it', () {
      final wide = _pack(levels: ['S1', 'S2', 'S3', 'S4', 'S5', 'S6']);
      final oLevel = _pack();
      expect(LearningPath.packFor([wide, oLevel], 'S2'), same(oLevel));
      expect(LearningPath.packFor([oLevel], 'P5'), isNull);
    });

    test('school categories are kept out of Skills topics', () {
      expect(LearningPath.isSchoolCategory('Primary school'), isTrue);
      expect(LearningPath.isSchoolCategory('O-Level sciences'), isTrue);
      expect(LearningPath.isSchoolCategory('Language coaching'), isFalse);
      expect(LearningPath.isSchoolCategory('Digital and Tech coaching'), isFalse);
    });

    test('course cards show one short price', () {
      expect(coursePriceLabel(_course()), 'RWF 1,050 / month');
      expect(courseIsFree(_course(price: 0, plans: [])), isTrue);
      expect(_course().classLevels, ['S2']);
    });
  });

  group('plan chooser', () {
    test('options: this course first, then the pack; the term is preselected', () {
      final options = planOptions(course: _course(), pack: _pack());
      expect(options.map((o) => o.plan.price).toList(), [1050, 2500, 5000]);
      expect(defaultOption(options)!.plan.price, 5000);
      expect(options.last.perMonth!.round(), 1667);
      expect(defaultOption(planOptions(course: _course()))!.plan.price, 1050);
      // What the learner tapped is what opens selected.
      expect(startOption(options)!.plan.price, 1050);
      expect(startOption(planOptions(pack: _pack()))!.plan.price, 5000);
    });

    testWidgets('the pack is told from the learner\'s class', (tester) async {
      late String head, count, other;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        head = PackWording.headline(c, _pack(), 'S2');
        count = PackWording.countLine(c, _pack(), 'S2');
        other = PackWording.headline(c, _pack(), 'P6');
        return const SizedBox();
      })));
      expect(head, 'All S2 courses');
      expect(count, '4 S2 courses + S1 & S3 for revision');
      expect(other, 'O level', reason: 'a class outside the pack: the pack title');
    });

    test('end dates count from today, or after access still running', () {
      const m = CoursePlan(label: 'Monthly', price: 2500, durationValue: 1, durationUnit: 'months');
      expect(planEnds(m, from: DateTime(2030, 1, 15)), DateTime(2030, 2, 15));
      final now = DateTime.now();
      expect(planEnds(m)!.month, DateTime(now.year, now.month + 1, now.day).month);
    });

    testWidgets('three stacked options; choosing one changes the amount', (tester) async {
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      PlanOption? chosen;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  chosen = await showModalBottomSheet<PlanOption>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => PlanChooserSheet(options: planOptions(course: _course(), pack: _pack()), course: _course(), pack: _pack(), level: 'S2'),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Only this course'), findsOneWidget);
      expect(find.textContaining('1 month · until'), findsNWidgets(2), reason: 'each option says how long and until when');
      // The course they tapped is selected first.
      expect(find.text('Continue · RWF 1,050'), findsOneWidget);

      final term = find.textContaining('Whole term (3 months) · until');
      await tester.scrollUntilVisible(term, 150, scrollable: find.byType(Scrollable).last);
      await tester.ensureVisible(term);
      await tester.pumpAndSettle();
      expect(term, findsOneWidget);
      expect(find.text('All S2 courses'), findsNWidgets(2));
      expect(find.text('4 S2 courses + S1 & S3 for revision'), findsNWidgets(2));
      expect(find.text('Virtual Lab'), findsOneWidget, reason: 'the pack contents are listed once');
      expect(find.text('Best value'), findsOneWidget);
      expect(find.text('= RWF 1,667 / month'), findsOneWidget);

      await tester.tap(term);
      await tester.pumpAndSettle();
      expect(find.text('Continue · RWF 5,000'), findsOneWidget);
      final only = find.text('Only this course');
      await tester.scrollUntilVisible(only, -150, scrollable: find.byType(Scrollable).last);
      await tester.ensureVisible(only);
      await tester.pumpAndSettle();
      await tester.tap(only);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan-continue')));
      await tester.pumpAndSettle();
      expect(chosen!.isPack, isFalse);
      expect(chosen!.plan.price, 1050);
    });
  });
}
