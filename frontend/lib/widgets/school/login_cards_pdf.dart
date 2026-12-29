import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../services/api/school_service.dart';
import '../../services/api/teacher_tools_service.dart' show saveAndOpenDocument;
import 'school_ui.dart';

/// A parent's sign-in details printed on their child's card.
class CardParent {
  const CardParent({this.name, this.relationship, required this.phone, required this.pin});
  final String? name;
  final String? relationship;
  final String phone;
  final String pin;

  factory CardParent.fromJson(Map<String, dynamic> j) => CardParent(
        name: j['name'] as String?,
        relationship: j['relationship'] as String?,
        phone: '${j['phone'] ?? ''}',
        pin: '${j['pin'] ?? ''}',
      );
}

/// One printable login card.
class LoginCard {
  const LoginCard({required this.fullName, required this.studentCode, this.pin, this.parents = const [], this.className, this.pinless});
  final String fullName;
  final String studentCode;
  final String? pin;
  final List<CardParent> parents;
  /// Set when one PDF holds cards from several classes.
  final String? className;
  final bool? pinless;

  factory LoginCard.fromJson(Map<String, dynamic> j, {String? className, bool? pinless}) => LoginCard(
        fullName: '${j['fullName']}',
        studentCode: '${j['studentCode']}',
        pin: j['pin'] as String?,
        parents: [for (final p in (j['parents'] as List? ?? const [])) CardParent.fromJson(Map<String, dynamic>.from(p as Map))],
        className: className,
        pinless: pinless,
      );
}

/// A4 sheet of login cards (2 × 5 per page), cut along the dashed lines.
Future<Uint8List> buildLoginCardsPdf({
  required String schoolName,
  required String className,
  required List<LoginCard> cards,
  String mode = 'anywhere',
  bool pinless = false,
}) async {
  final doc = pw.Document(title: 'ECH login cards - $className', author: 'Excellence Coaching Hub');
  const green = PdfColor.fromInt(0xFF047857);
  const grey = PdfColor.fromInt(0xFF6B7280);

  String howTo(bool pinless) {
    if (pinless) return 'Open ECH > School code & PIN > Young pupil. Type the class code your teacher shows, then tap your name.';
    final base = 'Open ECH > School code & PIN > Student. Type your student code and PIN.';
    return mode == 'code' ? '$base At school, also type the class code your teacher shows.' : base;
  }

  String howToRw(bool pinless) {
    if (pinless) return 'Fungura ECH > School code & PIN > Young pupil. Andika kode y\'ishuri mwarimu akwereka, ukande izina ryawe.';
    final base = 'Fungura ECH > School code & PIN > Student. Andika kode yawe na PIN.';
    return mode == 'code' ? '$base Ku ishuri, andika na kode y\'ishuri mwarimu akwereka.' : base;
  }

  pw.Widget card(LoginCard c) {
    final noPin = c.pinless ?? pinless;
    return pw.Container(
        padding: const pw.EdgeInsets.all(9),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.grey500, width: 0.6, style: pw.BorderStyle.dashed),
        ),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Row(children: [
            pw.Expanded(child: pw.Text([if (schoolName.isNotEmpty) schoolName, c.className ?? className].join('  |  '), maxLines: 1, style: pw.TextStyle(fontSize: 8, color: grey))),
            pw.Text('ECH', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: green)),
          ]),
          pw.SizedBox(height: 3),
          pw.Text(c.fullName, maxLines: 1, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('Student code', style: pw.TextStyle(fontSize: 7.5, color: grey)),
                pw.Text(c.studentCode, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, font: pw.Font.courierBold())),
              ]),
            ),
            if (c.pin != null)
              pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('PIN', style: pw.TextStyle(fontSize: 7.5, color: grey)),
                pw.Text(c.pin!, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, font: pw.Font.courierBold())),
              ]),
          ]),
          // Parent sign-in (School code & PIN > Parent): phone + parent PIN. At most 2 fit.
          if (c.parents.isNotEmpty) ...[
            pw.SizedBox(height: 3),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              color: const PdfColor.fromInt(0xFFECFDF5),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                for (final p in c.parents.take(2))
                  pw.Row(children: [
                    pw.Expanded(
                      child: pw.Text(
                        ['Parent:', if ((p.name ?? '').isNotEmpty) p.name!, if ((p.relationship ?? '').isNotEmpty) '(${p.relationship})'].join(' '),
                        maxLines: 1,
                        style: const pw.TextStyle(fontSize: 7.5),
                      ),
                    ),
                    pw.Text(p.phone, style: pw.TextStyle(fontSize: 8.5, font: pw.Font.courierBold())),
                    pw.SizedBox(width: 6),
                    pw.Text('PIN ', style: pw.TextStyle(fontSize: 6.5, color: grey)),
                    pw.Text(p.pin, style: pw.TextStyle(fontSize: 8.5, font: pw.Font.courierBold())),
                  ]),
              ]),
            ),
          ],
          pw.Spacer(),
          pw.Text(c.parents.isEmpty ? howTo(noPin) : '${howTo(noPin)} Parent: tap Parent, phone + PIN.', style: const pw.TextStyle(fontSize: 6.8)),
          pw.SizedBox(height: 2),
          pw.Text(c.parents.isEmpty ? howToRw(noPin) : '${howToRw(noPin)} Umubyeyi: Parent, telefoni + PIN.', style: pw.TextStyle(fontSize: 6.8, color: grey)),
          pw.SizedBox(height: 2),
          pw.Text(c.pin != null ? 'Keep your PIN secret. Lost it? Ask your class teacher.' : 'Lost this card? Ask your class teacher.',
              style: pw.TextStyle(fontSize: 6.5, fontStyle: pw.FontStyle.italic, color: grey)),
        ]),
      );
  }

  const perPage = 10;
  for (var i = 0; i < cards.length; i += perPage) {
    final page = cards.sublist(i, (i + perPage).clamp(0, cards.length));
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (_) => pw.Column(children: [
        pw.Row(children: [
          // Plain separators: the built-in PDF font has no long dash.
          pw.Expanded(child: pw.Text([if (schoolName.isNotEmpty) schoolName, className, 'login cards'].join('  |  '), style: pw.TextStyle(fontSize: 9, color: grey))),
          pw.Text('Page ${i ~/ perPage + 1} of ${(cards.length / perPage).ceil()}', style: pw.TextStyle(fontSize: 9, color: grey)),
        ]),
        pw.SizedBox(height: 8),
        // Fixed-size cards from the top-left (2 columns x 5 rows on A4).
        pw.Wrap(
          children: [
            for (final c in page)
              pw.SizedBox(
                width: (PdfPageFormat.a4.width - 48) / 2,
                height: (PdfPageFormat.a4.height - 48 - 24) / 5,
                child: card(c),
              ),
          ],
        ),
      ]),
    ));
  }
  return doc.save();
}

/// Asks to confirm, creates new PINs for the class (or only [studentIds]) and opens the PDF.
Future<void> printClassLoginCards(BuildContext context, SchoolService svc, {required String classId, required String className, List<String>? studentIds}) =>
    printLoginCards(context, svc, groups: [LoginCardGroup(classId: classId, className: className, studentIds: studentIds)], title: className);

/// The students of one class to print cards for (null = the whole class).
class LoginCardGroup {
  const LoginCardGroup({required this.classId, required this.className, this.studentIds});
  final String classId;
  final String className;
  final List<String>? studentIds;
}

/// Asks to confirm, creates new PINs for the chosen students (one or several
/// classes) and their parents, and opens one PDF with all the cards.
Future<void> printLoginCards(BuildContext context, SchoolService svc, {required List<LoginCardGroup> groups, String? title}) async {
  if (groups.isEmpty) return;
  final chosen = groups.every((g) => g.studentIds != null);
  final count = chosen ? groups.fold<int>(0, (n, g) => n + g.studentIds!.length) : null;
  final who = !chosen
      ? 'every student of the class'
      : count == 1
          ? 'this student'
          : 'the $count chosen students';
  final heading = title ?? (groups.length == 1 ? groups.first.className : '${groups.length} classes');
  final ok = await confirm(
    context,
    title: count == 1 ? 'Print the login card?' : 'Print login cards for $heading?',
    message: 'ECH creates NEW PINs for $who and their parents. The parent phone and PIN are printed on the card. Old cards and PINs stop working (also for parents with children in other classes), and the students are signed out. Hand out the new cards right after printing.',
    confirmLabel: count == 1 ? 'Create card' : 'Create cards',
  );
  if (!ok || !context.mounted) return;
  try {
    final cards = <LoginCard>[];
    var schoolName = '';
    var mode = 'anywhere';
    var pinless = false;
    final many = groups.length > 1;
    for (final g in groups) {
      if (g.studentIds != null && g.studentIds!.isEmpty) continue;
      final r = await svc.loginCards(g.classId, studentIds: g.studentIds);
      schoolName = '${r['schoolName'] ?? schoolName}';
      mode = '${r['mode'] ?? mode}';
      pinless = r['pinless'] == true;
      final cn = '${r['className'] ?? g.className}';
      cards.addAll(SchoolService.list(r['cards']).map((j) => LoginCard.fromJson(j, className: many ? cn : null, pinless: many ? r['pinless'] == true : null)));
    }
    if (cards.isEmpty) {
      if (context.mounted) showSnack(context, 'No students to print cards for.', error: true);
      return;
    }
    final name = cards.length == 1 ? cards.first.fullName : heading;
    final bytes = await buildLoginCardsPdf(
      schoolName: schoolName,
      className: many ? 'Selected students' : groups.first.className,
      cards: cards,
      mode: mode,
      pinless: many ? false : pinless,
    );
    final where = await saveAndOpenDocument(bytes, 'login-card${cards.length == 1 ? '' : 's'}-${name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')}.pdf');
    final what = cards.length == 1 ? 'Login card' : '${cards.length} login cards';
    if (context.mounted) showSnack(context, where == null ? '$what downloaded' : '$what saved to $where');
  } catch (e) {
    if (context.mounted) showSnack(context, e.toString(), error: true);
  }
}
