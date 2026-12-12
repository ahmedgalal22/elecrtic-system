import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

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

Future<Uint8List> renderReport(ReportDocument report) async {
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Cairo-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Cairo-Bold.ttf'),
  );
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
          pw.TableHelper.fromTextArray(
            headers: report.columns.reversed.toList(),
            data: [for (final row in report.rows) row.reversed.toList()],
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
              color: PdfColor.fromInt(0xffe5efed),
            ),
            border: pw.TableBorder.all(color: rule, width: .4),
          ),
      ],
    ),
  );
  return doc.save();
}
