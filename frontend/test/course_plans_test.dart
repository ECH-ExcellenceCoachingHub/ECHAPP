import 'package:excellencecoachinghub/models/course.dart';
import 'package:excellencecoachinghub/models/user.dart';
import 'package:excellencecoachinghub/widgets/course/course_plan_picker.dart';
import 'package:excellencecoachinghub/widgets/course/payment_options_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Course _course(List<CoursePlan> plans) => Course(
      id: 'c1',
      title: 'Chemistry S4',
      description: 'Chem',
      price: 2000,
      duration: 10,
      level: 'beginner',
      isPublished: true,
      createdBy: User(id: 'u', fullName: 'Admin', email: 'a@x.rw', role: 'admin', createdAt: DateTime(2026)),
      createdAt: DateTime(2026),
      pricingPlans: plans,
    );

void main() {
  test('plans parse from JSON; inactive ones are not offered', () {
    final c = Course.fromJson({
      '_id': 'c1', 'title': 'T', 'description': 'D', 'price': 2000, 'duration': 1, 'level': 'beginner', 'isPublished': true,
      'createdBy': {'_id': 'u', 'fullName': 'A', 'email': 'a@x.rw', 'role': 'admin'},
      'pricingPlans': [
        {'_id': 'p1', 'label': 'Weekly', 'price': 2000, 'durationValue': 1, 'durationUnit': 'weeks'},
        {'_id': 'p2', 'label': 'Term', 'price': 15000, 'durationValue': 3, 'durationUnit': 'months'},
        {'_id': 'p3', 'label': 'Old', 'price': 9000, 'durationValue': 2, 'durationUnit': 'weeks', 'isActive': false},
        {'_id': 'p4', 'label': 'Lifetime', 'price': 50000, 'durationValue': null},
      ],
    });
    expect(c.pricingPlans.length, 4);
    expect(c.activePlans.map((p) => p.label), ['Weekly', 'Term', 'Lifetime']);
    expect(c.activePlans[0].period, '1 week');
    expect(c.activePlans[1].period, '3 months');
    expect(c.activePlans[2].isLifetime, true);
  });

  test('payment options are checked before saving', () {
    expect(paymentOptionsProblem(const [CoursePlan(label: 'Monthly', price: 6000, durationValue: 1, durationUnit: 'months')]), isNull);
    expect(paymentOptionsProblem(const [CoursePlan(label: '', price: 6000, durationValue: 1)]), isNotNull);
    expect(paymentOptionsProblem(const [CoursePlan(label: 'Monthly', price: 0, durationValue: 1)]), isNotNull);
    expect(paymentOptionsProblem(const [CoursePlan(label: 'A', price: 1, durationValue: 1), CoursePlan(label: 'a', price: 2, durationValue: 2)]), isNotNull);
  });

  testWidgets('the learner picks a plan; best value is marked', (tester) async {
    final course = _course(const [
      CoursePlan(id: 'p1', label: 'Weekly', price: 2000, durationValue: 1, durationUnit: 'weeks'),
      CoursePlan(id: 'p2', label: 'Monthly', price: 6000, durationValue: 1, durationUnit: 'months'),
      CoursePlan(id: 'p3', label: 'Term', price: 15000, durationValue: 3, durationUnit: 'months'),
    ]);
    CoursePlan? chosen;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
          body: TextButton(onPressed: () async => chosen = await showCoursePlanPicker(context, course), child: const Text('pay')),
        ))));
    await tester.tap(find.text('pay'));
    await tester.pumpAndSettle();
    expect(find.text('Choose how you pay'), findsOneWidget);
    expect(find.text('Best value'), findsOneWidget); // Term: 15000 / 90 days
    expect(find.text('Pay RWF 2,000 · Weekly'), findsOneWidget); // cheapest first
    await tester.tap(find.text('Term'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pay RWF 15,000 · Term'));
    await tester.pumpAndSettle();
    expect(chosen?.id, 'p3');
  });

  testWidgets('admin adds payment options with the presets', (tester) async {
    List<CoursePlan> plans = [];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PaymentOptionsEditor(initial: const [], onChanged: (v) => plans = v)))));
    await tester.tap(find.text('Monthly'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Price (RWF)'), '6000');
    await tester.pumpAndSettle();
    expect(plans.length, 1);
    expect(plans.first.label, 'Monthly');
    expect(plans.first.price, 6000);
    expect(plans.first.durationValue, 1);
    expect(plans.first.durationUnit, 'months');
    expect(find.text('Monthly'), findsWidgets); // preset chip gone, the name field shows it
  });
}
