import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

Future<Uint8List> arabicPdfProbe() async {
  final doc = pw.Document();
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Cairo-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Cairo-Bold.ttf'),
  );
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      header: (_) => pw.Header(
        level: 0,
        child: pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'حساباتي للكهربائي: اختبار كشف حساب متعدد الصفحات باللغة العربية مع عنوان طويل للتحقق من التفاف السطور',
            textAlign: pw.TextAlign.right,
          ),
        ),
      ),
      build: (_) => [
        pw.Text(
          'اختبار اتصال الحروف العربية وتنسيق الأرقام ١٢٣٫٤٥ و 123.45 ج.م.',
        ),
        pw.TableHelper.fromTextArray(
          headers: ['البيان', 'المبلغ'],
          data: List.generate(
            70,
            (i) => [
              'حركة رقم ${i + 1}: نص عربي طويل لاختبار التفاف السطر وترتيب الأعمدة في الجدول مع إضافة تفاصيل كافية للتأكد من توزيع أسطر الوصف داخل الخلية بلا قطع',
              '١٢٣٫٤٥',
            ],
          ),
          columnWidths: {
            0: const pw.FlexColumnWidth(4),
            1: const pw.FlexColumnWidth(),
          },
          headerDirection: pw.TextDirection.rtl,
          tableDirection: pw.TextDirection.rtl,
        ),
      ],
    ),
  );
  return doc.save();
}
