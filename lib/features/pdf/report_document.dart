import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Rows per table block. A single 2,000-row table made dart_pdf split it
/// incrementally and took about 30 s on the host; the same rows in blocks of
/// this size take about one second, because each block lays out once.
const reportRowsPerBlock = 40;

Future<ByteData>? _regularFont;
Future<ByteData>? _boldFont;

Future<ByteData> _font(String asset) async =>
    ByteData.sublistView(await rootBundle.load(asset));

class ReportDocument {
  const ReportDocument({
    required this.slug,
    required this.title,
    required this.period,
    required this.columns,
    required this.rows,
    this.totals = const [],
    this.notes = const [],
  });
  final String slug, title, period;
  final List<String> columns, notes;
  final List<List<String>> rows;
  final List<(String, String)> totals;
}

/// Renders on a background isolate so a long export never blocks the UI.
/// The Cairo fonts are read once here and reused by every render.
Future<Uint8List> renderReport(ReportDocument report) async {
  final regular = (_regularFont ??= _font('assets/fonts/Cairo-Regular.ttf'));
  final bold = (_boldFont ??= _font('assets/fonts/Cairo-Bold.ttf'));
  final regularBytes = await regular;
  final boldBytes = await bold;
  return Isolate.run(() => renderReportBytes(report, regularBytes, boldBytes));
}

/// Pure render used inside the isolate; it must not touch platform channels.
Future<Uint8List> renderReportBytes(
  ReportDocument report,
  ByteData regularBytes,
  ByteData boldBytes,
) {
  final regular = pw.Font.ttf(regularBytes);
  final bold = pw.Font.ttf(boldBytes);
  final theme = pw.ThemeData.withFont(base: regular, bold: bold);
  const ink = PdfColor.fromInt(0xff172e2a),
      teal = PdfColor.fromInt(0xff1c6159),
      rule = PdfColor.fromInt(0xffd4e2de);
  final doc = pw.Document(title: report.title);
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      maxPages: 1200,
      theme: theme,
      textDirection: pw.TextDirection.rtl,
      header: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Text(
            'حساباتي للكهربائي',
            textAlign: pw.TextAlign.right,
            style: const pw.TextStyle(fontSize: 10, color: teal),
          ),
          pw.Text(
            report.title,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: 19,
              fontWeight: pw.FontWeight.bold,
              color: ink,
            ),
          ),
          pw.Text(
            report.period,
            textAlign: pw.TextAlign.right,
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.Divider(color: rule),
        ],
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'صفحة ${context.pageNumber} من ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9, color: teal),
        ),
      ),
      build: (_) => [
        for (final note in report.notes)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 6),
            child: pw.Text(
              note,
              textAlign: pw.TextAlign.right,
              style: const pw.TextStyle(fontSize: 10),
            ),
          ),
        if (report.totals.isNotEmpty)
          pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 12),
            padding: const pw.EdgeInsets.all(8),
            decoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xffedf5f2),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                for (final (label, value) in report.totals)
                  pw.Text(
                    '$label: $value',
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      color: ink,
                      fontSize: 10,
                    ),
                  ),
              ],
            ),
          ),
        if (report.rows.isEmpty)
          pw.Text('لا توجد سجلات مطابقة.', textAlign: pw.TextAlign.right)
        else
          for (final block in _blocks(report.rows))
            pw.TableHelper.fromTextArray(
              headers: report.columns.reversed.toList(),
              data: [for (final row in block) row.reversed.toList()],
              headerDirection: pw.TextDirection.rtl,
              tableDirection: pw.TextDirection.rtl,
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: ink,
                fontSize: 9,
              ),
              cellStyle: const pw.TextStyle(color: ink, fontSize: 9),
              cellAlignment: pw.Alignment.centerRight,
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 5,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xffe5edf0),
              ),
              border: pw.TableBorder.all(color: rule, width: .4),
            ),
      ],
    ),
  );
  return doc.save();
}

Iterable<List<List<String>>> _blocks(List<List<String>> rows) sync* {
  for (var start = 0; start < rows.length; start += reportRowsPerBlock) {
    final end = start + reportRowsPerBlock;
    yield rows.sublist(start, end > rows.length ? rows.length : end);
  }
}
