import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../../models/payment.dart';
import '../../../../models/payment_status.dart';
import '../../../../services/api/admin_payments_service.dart';
import 'payment_presentation.dart';

/// Printable payments report for super admins: what the filters on the
/// payments screen show (service, status, channel, method, search, dates),
/// with a summary, breakdowns and every matching payment.

const _ink = PdfColor.fromInt(0xFF0F172A);
const _muted = PdfColor.fromInt(0xFF64748B);
const _line = PdfColor.fromInt(0xFFE2E8F0);
const _zebra = PdfColor.fromInt(0xFFF8FAFC);
const _accent = PdfColor.fromInt(0xFF1D4ED8);
const _paidC = PdfColor.fromInt(0xFF047857);
const _waitC = PdfColor.fromInt(0xFFB45309);
const _failC = PdfColor.fromInt(0xFFB91C1C);
const _offC = PdfColor.fromInt(0xFF64748B);

final _num = NumberFormat('#,##0');
String _money(num v) => _num.format(v);
final _day = DateFormat('d MMM yyyy');

/// The built-in PDF font only knows Latin-1: swap common symbols, drop the rest.
String _s(Object? v) {
  if (v == null) return '';
  final t = '$v'
      .replaceAll('—', '-')
      .replaceAll('–', '-')
      .replaceAll('·', '|')
      .replaceAll('’', "'")
      .replaceAll('‘', "'")
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('…', '...');
  return String.fromCharCodes(t.runes.where((r) => r == 10 || (r >= 32 && r <= 255)));
}

String _cut(String s, int n) => s.length <= n ? s : '${s.substring(0, n - 1)}...';

enum _Group { paid, waiting, failed, cancelled }

_Group _group(Payment p) => switch (p.status) {
      PaymentStatus.completed || PaymentStatus.approved => _Group.paid,
      PaymentStatus.pending || PaymentStatus.adminReview => _Group.waiting,
      PaymentStatus.failed => _Group.failed,
      PaymentStatus.cancelled => _Group.cancelled,
    };

PdfColor _groupColor(_Group g) => switch (g) {
      _Group.paid => _paidC,
      _Group.waiting => _waitC,
      _Group.failed => _failC,
      _Group.cancelled => _offC,
    };

const _statusFilterLabels = {
  'completed,approved': 'Paid',
  'pending': 'Pending',
  'admin_review': 'In review',
  'failed': 'Failed',
  'cancelled': 'Cancelled',
};

/// "1 Dec 2026 - 23 Dec 2026", "Since 1 Dec 2026", "All dates".
String periodLabel(AdminPaymentsQuery q) {
  if (q.from != null && q.to != null) {
    return _sameDay(q.from!, q.to!) ? _day.format(q.from!) : '${_day.format(q.from!)} - ${_day.format(q.to!)}';
  }
  if (q.from != null) return 'Since ${_day.format(q.from!)}';
  if (q.to != null) return 'Up to ${_day.format(q.to!)}';
  return 'All dates';
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Builds the report. [total] is how many payments matched on the server
/// (more than [payments] when the export was capped).
Future<Uint8List> buildPaymentsReportPdf({
  required List<Payment> payments,
  required AdminPaymentsQuery query,
  required int total,
  String? generatedBy,
  /// [payments] were ticked one by one, not "everything matching the filters".
  bool handPicked = false,
}) async {
  pw.MemoryImage? logo;
  try {
    logo = pw.MemoryImage((await rootBundle.load('assets/logo.png')).buffer.asUint8List());
  } catch (_) {}

  final now = DateTime.now();
  final period = handPicked ? _pickedPeriod(payments) : periodLabel(query);

  // ── Figures ──
  final paid = payments.where((p) => _group(p) == _Group.paid).toList();
  final waiting = payments.where((p) => _group(p) == _Group.waiting).toList();
  final failed = payments.where((p) => _group(p) == _Group.failed).toList();
  final cancelled = payments.where((p) => _group(p) == _Group.cancelled).toList();
  num sum(Iterable<Payment> l) => l.fold<num>(0, (a, p) => a + p.amount);
  final collected = sum(paid);

  Map<String, (int, num)> by(Iterable<Payment> l, String Function(Payment) key) {
    final m = <String, (int, num)>{};
    for (final p in l) {
      final k = key(p);
      final c = m[k] ?? (0, 0);
      m[k] = (c.$1 + 1, c.$2 + p.amount);
    }
    return m;
  }

  final byService = by(paid, (p) => purposeLabels[purposeOf(p)]!);
  final byMethod = by(paid, (p) => '${methodLabel(p.paymentMethod)} (${p.isOnline ? 'online' : 'manual'})');
  final byStatus = {
    'Paid': (paid.length, collected),
    'Pending / in review': (waiting.length, sum(waiting)),
    'Failed / rejected': (failed.length, sum(failed)),
    'Cancelled': (cancelled.length, sum(cancelled)),
  };

  // ── Filters in plain words ──
  final scope = <(String, String)>[
    if (handPicked) ...[
      ('Selection', '${payments.length} payment${payments.length == 1 ? '' : 's'} chosen by hand'),
      ('Dates covered', period),
      ('Customers', '${payments.map((p) => p.userId.isEmpty ? customerName(p) : p.userId).toSet().length}'),
    ] else ...[
    ('Period', period),
    ('Service', query.purpose == null ? 'All services' : purposeLabels[query.purpose] ?? query.purpose!),
    ('Status', query.attention ? 'Needs attention' : (query.status == null ? 'All statuses' : _statusFilterLabels[query.status] ?? query.status!)),
    ('Channel', query.channel == null ? 'Online and manual' : (query.channel == 'online' ? 'Online (iTechPay)' : 'Manual (admin approval)')),
    ('Method', query.method == null ? 'All methods' : methodLabel(query.method!)),
    if (query.search.trim().isNotEmpty) ('Search', '"${query.search.trim()}"'),
    ],
  ];

  final doc = pw.Document(
    title: 'ECH payments report - $period',
    author: 'ECH',
    creator: 'ECH Admin',
    theme: pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold(), italic: pw.Font.helveticaOblique()),
  );

  pw.TextStyle t(double size, {PdfColor color = _ink, bool bold = false}) =>
      pw.TextStyle(fontSize: size, color: color, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal);

  // ── Pieces ──
  pw.Widget brand(double h) => pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
        if (logo != null) ...[pw.Image(logo, height: h), pw.SizedBox(width: 8)],
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, mainAxisSize: pw.MainAxisSize.min, children: [
          pw.Text('ECH', style: t(h * 0.55, bold: true, color: _accent)),
          pw.Text('Excellence Coaching Hub', style: t(7.5, color: _muted)),
        ]),
      ]);

  pw.Widget header(pw.Context ctx) {
    if (ctx.pageNumber > 1) {
      return pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 10),
        padding: const pw.EdgeInsets.only(bottom: 6),
        decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _line))),
        child: pw.Row(children: [
          pw.Text('ECH', style: t(10, bold: true, color: _accent)),
          pw.SizedBox(width: 8),
          pw.Text(_s('Payments report  |  $period'), style: t(9, color: _muted)),
          pw.Spacer(),
          pw.Text(_s('${_money(collected)} RWF collected'), style: t(9, color: _muted)),
        ]),
      );
    }
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 14),
      padding: const pw.EdgeInsets.only(bottom: 10),
      decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _accent, width: 2))),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        brand(30),
        pw.Spacer(),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(handPicked ? 'SELECTED PAYMENTS' : 'PAYMENTS REPORT', style: t(18, bold: true).copyWith(letterSpacing: 1.2)),
          pw.SizedBox(height: 2),
          pw.Text(_s(period), style: t(11, color: _accent, bold: true)),
          pw.SizedBox(height: 2),
          pw.Text(_s('Generated ${DateFormat('d MMM yyyy, HH:mm').format(now)}${generatedBy == null || generatedBy.isEmpty ? '' : ' by $generatedBy'}'),
              style: t(8, color: _muted)),
        ]),
      ]),
    );
  }

  pw.Widget footer(pw.Context ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 10),
        padding: const pw.EdgeInsets.only(top: 6),
        decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _line))),
        child: pw.Row(children: [
          pw.Text('Confidential - for internal use. Amounts in Rwandan francs (RWF).', style: t(7.5, color: _muted)),
          pw.Spacer(),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: t(7.5, color: _muted)),
        ]),
      );

  pw.Widget sectionTitle(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 16, bottom: 6),
        child: pw.Row(children: [
          pw.Container(width: 3, height: 11, color: _accent),
          pw.SizedBox(width: 6),
          pw.Text(_s(s.toUpperCase()), style: t(9.5, bold: true).copyWith(letterSpacing: 0.8)),
        ]),
      );

  pw.Widget scopeBox() => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: pw.BoxDecoration(color: _zebra, border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(4)),
        child: pw.Wrap(spacing: 22, runSpacing: 6, children: [
          for (final r in scope)
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, mainAxisSize: pw.MainAxisSize.min, children: [
              pw.Text(_s(r.$1.toUpperCase()), style: t(6.5, color: _muted, bold: true).copyWith(letterSpacing: 0.6)),
              pw.SizedBox(height: 1),
              pw.Text(_s(r.$2), style: t(9, bold: true)),
            ]),
        ]),
      );

  pw.Widget kpi(String label, String value, String caption, PdfColor color) => pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: pw.BoxDecoration(
            border: pw.Border(left: pw.BorderSide(color: color, width: 3), top: const pw.BorderSide(color: _line), right: const pw.BorderSide(color: _line), bottom: const pw.BorderSide(color: _line)),
          ),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(_s(label.toUpperCase()), style: t(6.5, color: _muted, bold: true).copyWith(letterSpacing: 0.6)),
            pw.SizedBox(height: 3),
            pw.Text(_s(value), style: t(15, bold: true, color: color == _offC ? _ink : color)),
            pw.SizedBox(height: 1),
            pw.Text(_s(caption), style: t(7.5, color: _muted)),
          ]),
        ),
      );

  pw.Widget kpis() {
    final items = [
      kpi('Total collected', 'RWF ${_money(collected)}', '${paid.length} paid payment${paid.length == 1 ? '' : 's'}', _paidC),
      kpi('Average paid', paid.isEmpty ? '-' : 'RWF ${_money((collected / paid.length).round())}', 'per paid payment', _accent),
      kpi('Pending / in review', '${waiting.length}', 'RWF ${_money(sum(waiting))} not yet received', _waitC),
      kpi('Failed / cancelled', '${failed.length + cancelled.length}', 'RWF ${_money(sum(failed) + sum(cancelled))} not received', _failC),
      kpi('Records', '${payments.length}', handPicked ? 'selected' : (payments.length < total ? 'of $total matching' : 'matching the filters'), _offC),
    ];
    return pw.Row(children: [
      for (var i = 0; i < items.length; i++) ...[if (i > 0) pw.SizedBox(width: 8), items[i]],
    ]);
  }

  pw.Widget cell(String text, {pw.TextAlign align = pw.TextAlign.left, pw.TextStyle? style}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: pw.Text(_s(text), textAlign: align, style: style ?? t(8)),
      );

  pw.Widget headCell(String text, {pw.TextAlign align = pw.TextAlign.left}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        child: pw.Text(_s(text.toUpperCase()), textAlign: align, style: t(7, color: PdfColors.white, bold: true).copyWith(letterSpacing: 0.5)),
      );

  /// Small "name | count | amount | share" table.
  pw.Widget breakdown(String title, Map<String, (int, num)> rows, num base, {bool share = true}) {
    final sorted = rows.entries.toList()..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(_s(title), style: t(8.5, bold: true)),
      pw.SizedBox(height: 4),
      pw.Table(
        border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5), bottom: pw.BorderSide(color: _line, width: 0.5)),
        columnWidths: {0: const pw.FlexColumnWidth(3), 1: const pw.FlexColumnWidth(1.1), 2: const pw.FlexColumnWidth(2.2), if (share) 3: const pw.FlexColumnWidth(1.2)},
        children: [
          pw.TableRow(decoration: const pw.BoxDecoration(color: _ink), children: [
            headCell(''),
            headCell('No.', align: pw.TextAlign.right),
            headCell('RWF', align: pw.TextAlign.right),
            if (share) headCell('Share', align: pw.TextAlign.right),
          ]),
          if (sorted.isEmpty)
            pw.TableRow(children: [cell('No paid payments', style: t(8, color: _muted)), cell(''), cell(''), if (share) cell('')]),
          for (final e in sorted)
            pw.TableRow(children: [
              cell(e.key),
              cell('${e.value.$1}', align: pw.TextAlign.right),
              cell(_money(e.value.$2), align: pw.TextAlign.right, style: t(8, bold: true)),
              if (share) cell(base == 0 ? '-' : '${(e.value.$2 / base * 100).toStringAsFixed(1)}%', align: pw.TextAlign.right, style: t(8, color: _muted)),
            ]),
        ],
      ),
    ]);
  }

  pw.Widget statusTable() => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('All records by status', style: t(8.5, bold: true)),
        pw.SizedBox(height: 4),
        pw.Table(
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5), bottom: pw.BorderSide(color: _line, width: 0.5)),
          columnWidths: const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(1.1), 2: pw.FlexColumnWidth(2.2)},
          children: [
            pw.TableRow(decoration: const pw.BoxDecoration(color: _ink), children: [
              headCell(''),
              headCell('No.', align: pw.TextAlign.right),
              headCell('RWF', align: pw.TextAlign.right),
            ]),
            for (final (i, e) in byStatus.entries.indexed)
              pw.TableRow(children: [
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                  child: pw.Row(children: [
                    pw.Container(width: 6, height: 6, decoration: pw.BoxDecoration(color: _groupColor(_Group.values[i]), shape: pw.BoxShape.circle)),
                    pw.SizedBox(width: 5),
                    pw.Text(_s(e.key), style: t(8)),
                  ]),
                ),
                cell('${e.value.$1}', align: pw.TextAlign.right),
                cell(_money(e.value.$2), align: pw.TextAlign.right, style: t(8, bold: true)),
              ]),
          ],
        ),
      ]);

  // ── Detail table ──
  const headers = ['#', 'Date', 'Customer', 'For', 'Service', 'Method', 'Reference', 'Status', 'Amount (RWF)'];
  const widths = {
    0: pw.FixedColumnWidth(24),
    1: pw.FixedColumnWidth(62),
    2: pw.FlexColumnWidth(2.6),
    3: pw.FlexColumnWidth(2.8),
    4: pw.FlexColumnWidth(1.3),
    5: pw.FlexColumnWidth(1.5),
    6: pw.FlexColumnWidth(1.7),
    7: pw.FlexColumnWidth(1.4),
    8: pw.FixedColumnWidth(80),
  };
  const right = {0, 8};

  pw.Widget details() {
    final rows = <pw.TableRow>[
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(color: _ink),
        children: [for (var c = 0; c < headers.length; c++) headCell(headers[c], align: right.contains(c) ? pw.TextAlign.right : pw.TextAlign.left)],
      ),
    ];
    for (var i = 0; i < payments.length; i++) {
      final p = payments[i];
      final g = _group(p);
      final contact = p.user?.phone?.isNotEmpty == true ? p.user!.phone! : (p.user?.email ?? p.contactInfo);
      final ref = p.gatewayReference?.isNotEmpty == true ? p.gatewayReference! : p.transactionId;
      rows.add(pw.TableRow(
        decoration: i.isOdd ? const pw.BoxDecoration(color: _zebra) : null,
        verticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          cell('${i + 1}', align: pw.TextAlign.right, style: t(7.5, color: _muted)),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(DateFormat('d MMM yyyy').format(p.createdAt.toLocal()), style: t(8)),
              pw.Text(DateFormat('HH:mm').format(p.createdAt.toLocal()), style: t(6.5, color: _muted)),
            ]),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(_s(_cut(customerName(p), 34)), style: t(8, bold: true)),
              if (contact.isNotEmpty) pw.Text(_s(_cut(contact, 38)), style: t(6.5, color: _muted)),
            ]),
          ),
          cell(_cut(itemTitle(p), 60)),
          cell(purposeLabels[purposeOf(p)]!),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(_s(methodLabel(p.paymentMethod)), style: t(8)),
              pw.Text(p.isOnline ? 'Online' : 'Manual', style: t(6.5, color: _muted)),
            ]),
          ),
          cell(ref.isEmpty ? '-' : _cut(ref, 24), style: t(7, color: _muted)),
          cell(statusLook(p).label, style: t(7.5, bold: true, color: _groupColor(g))),
          cell(_money(p.amount),
              align: pw.TextAlign.right,
              style: t(8, bold: g == _Group.paid, color: g == _Group.paid ? _ink : _muted).copyWith(decoration: g == _Group.paid || g == _Group.waiting ? null : pw.TextDecoration.lineThrough)),
        ],
      ));
    }
    return pw.Table(
      columnWidths: widths,
      border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5), bottom: pw.BorderSide(color: _ink, width: 0.8)),
      children: rows,
    );
  }

  pw.Widget totals() {
    pw.Widget line(String label, String value, {bool strong = false, PdfColor color = _ink}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
            pw.SizedBox(width: 190, child: pw.Text(_s(label), textAlign: pw.TextAlign.right, style: t(strong ? 9.5 : 8.5, color: strong ? _ink : _muted, bold: strong))),
            pw.SizedBox(width: 110, child: pw.Text(_s(value), textAlign: pw.TextAlign.right, style: t(strong ? 11 : 8.5, bold: true, color: color))),
          ]),
        );
    return pw.Container(
      alignment: pw.Alignment.centerRight,
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        line('Pending / in review', 'RWF ${_money(sum(waiting))}', color: _waitC),
        line('Failed, rejected or cancelled', 'RWF ${_money(sum(failed) + sum(cancelled))}', color: _muted),
        pw.Container(width: 300, height: 0.8, color: _ink, margin: const pw.EdgeInsets.symmetric(vertical: 3)),
        line('TOTAL COLLECTED', 'RWF ${_money(collected)}', strong: true, color: _paidC),
      ]),
    );
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(32, 28, 32, 24),
      header: header,
      footer: footer,
      build: (ctx) => [
        scopeBox(),
        pw.SizedBox(height: 12),
        kpis(),
        sectionTitle('Summary'),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(child: breakdown('Collected by service', byService, collected)),
          pw.SizedBox(width: 14),
          pw.Expanded(child: breakdown('Collected by method', byMethod, collected)),
          pw.SizedBox(width: 14),
          pw.Expanded(child: statusTable()),
        ]),
        sectionTitle('Payment details'),
        if (payments.length < total)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 6),
            child: pw.Text(_s('Showing the latest ${payments.length} of $total matching payments. Narrow the dates or filters to include all of them.'),
                style: t(8, color: _failC)),
          ),
        if (payments.isEmpty)
          pw.Container(
            padding: const pw.EdgeInsets.all(18),
            alignment: pw.Alignment.center,
            decoration: pw.BoxDecoration(border: pw.Border.all(color: _line)),
            child: pw.Text('No payments match these filters.', style: t(9.5, color: _muted)),
          )
        else ...[
          details(),
          totals(),
        ],
        pw.SizedBox(height: 18),
        pw.Text(
          _s('"Total collected" counts only paid payments (confirmed by iTechPay or approved by an admin). Struck-through amounts were not received. '
              'Dates are when the payment was started.'),
          style: t(7.5, color: _muted).copyWith(fontStyle: pw.FontStyle.italic),
        ),
      ],
    ),
  );
  return doc.save();
}

/// Earliest to latest date among hand-picked payments.
String _pickedPeriod(List<Payment> l) {
  if (l.isEmpty) return '-';
  final dates = l.map((p) => p.createdAt.toLocal()).toList()..sort();
  return _sameDay(dates.first, dates.last) ? _day.format(dates.first) : '${_day.format(dates.first)} - ${_day.format(dates.last)}';
}

/// File name like "ech-payments-2026-12-01_to_2026-12-23.pdf".
String paymentsReportFileName(AdminPaymentsQuery q, {bool handPicked = false}) {
  final f = DateFormat('yyyy-MM-dd');
  if (handPicked) return 'ech-payments-selected-${f.format(DateTime.now())}.pdf';
  final range = q.from != null && q.to != null
      ? '${f.format(q.from!)}_to_${f.format(q.to!)}'
      : q.from != null
          ? 'from-${f.format(q.from!)}'
          : q.to != null
              ? 'to-${f.format(q.to!)}'
              : 'all-dates';
  return 'ech-payments-$range.pdf';
}
