import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/pdf_probe.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Cairo PDF fixture serializes; optionally export for visual review',
    () async {
      final bytes = await arabicPdfProbe();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(10000));
      final output = Platform.environment['ARABIC_PDF_FIXTURE'];
      if (output != null) await File(output).writeAsBytes(bytes);
    },
  );
}
