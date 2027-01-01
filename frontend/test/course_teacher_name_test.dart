// Courses made by ECH show the platform, not the admin who typed them in.
import 'package:excellencecoachinghub/models/course.dart';
import 'package:flutter_test/flutter_test.dart';

Course _c({String? instructorName, Object? createdBy}) => Course.fromJson({
      'id': 'c1',
      'title': 'Maths P6',
      'description': '',
      'price': 1050,
      'duration': 10,
      'level': 'beginner',
      'isPublished': true,
      'instructorName': instructorName,
      'createdBy': createdBy ?? 'x',
    });

void main() {
  test('a teacher name set on the course is shown', () {
    expect(_c(instructorName: 'Mr Jean', createdBy: {'id': 'a', 'fullName': 'Admin', 'role': 'admin'}).displayInstructor, 'Mr Jean');
  });

  test('a course made by a teacher account shows the teacher', () {
    expect(_c(createdBy: {'id': 't', 'fullName': 'Ms Aline', 'email': '', 'role': 'instructor'}).displayInstructor, 'Ms Aline');
  });

  test('made by the platform (admin, or unknown creator): the platform name', () {
    expect(_c(createdBy: {'id': 'a', 'fullName': 'Hashimu Admin', 'email': '', 'role': 'admin'}).displayInstructor, 'Excellence Coaching Hub');
    expect(_c(createdBy: {'id': 'a', 'fullName': 'Someone'}).displayInstructor, 'Excellence Coaching Hub', reason: 'no role sent');
    expect(_c().displayInstructor, 'Excellence Coaching Hub');
  });
}
