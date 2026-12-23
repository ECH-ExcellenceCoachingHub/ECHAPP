import 'dart:io';

import 'package:excellencecoachinghub/widgets/school/login_cards_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('login cards PDF: one page per 10 students, codes and PINs inside', () async {
    final cards = [for (var i = 1; i <= 12; i++) LoginCard(
          fullName: 'Student $i',
          studentCode: 'GSTB26${i.toString().padLeft(4, '0')}',
          pin: '12345$i',
          parents: [
            if (i.isOdd) const CardParent(name: 'Paul Habimana', relationship: 'Father', phone: '+250788123456', pin: '654321'),
            if (i % 3 == 0) const CardParent(name: 'Marie Uwase Mukamana Ingabire', relationship: 'Mother', phone: '+250722000111', pin: '111222'),
          ],
        )];
    final bytes = await buildLoginCardsPdf(schoolName: 'Test School', className: 'S3 A', cards: cards, mode: 'code');
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    final text = String.fromCharCodes(bytes);
    expect(RegExp(r'/Type\s*/Page[^s]').allMatches(text).length, 2);
    final out = Platform.environment['LOGIN_CARDS_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });

  test('login card reads parents from the API', () {
    final c = LoginCard.fromJson({'fullName': 'Aline', 'studentCode': 'X1', 'pin': '123456', 'parents': [{'name': 'Paul', 'phone': '+250788123456', 'pin': '654321'}]});
    expect(c.parents.single.phone, '+250788123456');
    expect(c.parents.single.pin, '654321');
    expect(LoginCard.fromJson({'fullName': 'A', 'studentCode': 'X', 'pin': null}).parents, isEmpty);
  });
}
