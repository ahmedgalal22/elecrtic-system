import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/schema_probe.dart';

void main() {
  test('same on-disk production schema checks as Android API 23', () async {
    final dir = await Directory.systemTemp.createTemp('electrician_schema');
    try {
      await exerciseSchema(File('${dir.path}/production.sqlite'));
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
