import 'dart:convert';
import 'dart:typed_data';

import 'package:electrician/features/backup/backup_codec.dart';
import 'package:electrician/features/backup/backup_validator.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/backup_fixtures.dart';

void expectRejected(Map<String, Object?> data, [Pattern? message]) {
  expect(
    () => parseBackupData(data),
    throwsA(
      message == null
          ? isA<BackupException>()
          : isA<BackupException>().having(
              (e) => e.message,
              'message',
              contains(message),
            ),
    ),
  );
}

void main() {
  group('ZIP and checksum', () {
    test('create and restore produce the same digest', () {
      final data = validBackupData();
      final bytes = encodeBackupBytes(data, DateTime.utc(2026, 12, 12, 18));
      final decoded = decodeBackupBytes(bytes);
      expect(jsonEncode(decoded), jsonEncode(data));
      final again = encodeBackupBytes(decoded, DateTime.utc(2026, 12, 12, 18));
      expect(again, bytes);
    });

    test('a wrong checksum is refused before parsing', () {
      final bytes = zipWithContent(
        data: jsonEncode(validBackupData()),
        checksum: 'a' * 64,
      );
      expect(() => decodeBackupBytes(bytes), throwsA(same(invalidChecksum)));
    });

    test('one changed byte in manifest or data is refused', () {
      final data = jsonEncode(validBackupData());
      final manifest =
          '{"app_version":"0.1.0","schema_version":1,"backup_date":"2026-12-12T18:00:00.000Z","format_version":1}';
      final staleChecksum = backupDigest(
        utf8.encode(manifest),
        utf8.encode(data),
      );
      // Content changed, checksum left as it was.
      final tamperedData = zipWithContent(
        data: data.replaceFirst('سامي', 'سامى'),
        manifest: manifest,
        checksum: staleChecksum,
      );
      expect(
        () => decodeBackupBytes(tamperedData),
        throwsA(same(invalidChecksum)),
      );
      final tamperedManifest = zipWithContent(
        data: data,
        manifest: manifest.replaceFirst('0.1.0', '0.1.1'),
        checksum: staleChecksum,
      );
      expect(
        () => decodeBackupBytes(tamperedManifest),
        throwsA(same(invalidChecksum)),
      );
      // A raw byte flip inside the stored payload fails the ZIP CRC.
      expect(
        () => decodeBackupBytes(flipDataByte(validZip())),
        throwsA(same(invalidZip)),
      );
    });

    test('corrupt JSON with a recomputed checksum is refused', () {
      final bytes = zipWithContent(data: '{"customers":[');
      expect(() => decodeBackupBytes(bytes), throwsA(same(invalidData)));
    });

    test('duplicate JSON keys are refused', () {
      final bytes = zipWithContent(
        data:
            '{"customers":[],"jobs":[],"materials":[],"payments":[],"settings":{"number_format":"latin"},"vault_transactions":[],"settings":{"number_format":"latin"}}',
      );
      expect(() => decodeBackupBytes(bytes), throwsA(same(invalidData)));
    });

    test('missing, extra, duplicate and traversal entries are refused', () {
      final manifest = utf8.encode(
        '{"app_version":"0.1.0","schema_version":1,"backup_date":"2026-12-12T18:00:00.000Z","format_version":1}',
      );
      final data = utf8.encode(jsonEncode(validBackupData()));
      final checksum = ascii.encode('${backupDigest(manifest, data)}\n');
      final missing = zipOf({'manifest.json': manifest, 'data.json': data});
      expect(() => decodeBackupBytes(missing), throwsA(same(invalidZip)));
      final extra = zipOf({
        'manifest.json': manifest,
        'data.json': data,
        'checksum.sha256': checksum,
        'payload.bin': [1, 2, 3],
      });
      expect(() => decodeBackupBytes(extra), throwsA(same(invalidZip)));
      final traversal = zipOf({
        'manifest.json': manifest,
        'data.json': data,
        '../checksum.sha256': checksum,
      });
      expect(() => decodeBackupBytes(traversal), throwsA(same(invalidZip)));
      final absolute = zipOf({
        'manifest.json': manifest,
        'data.json': data,
        '/checksum.sha256': checksum,
      });
      expect(() => decodeBackupBytes(absolute), throwsA(same(invalidZip)));
      final duplicate = zipOf({
        'manifest.json': manifest,
        'data.json': data,
        'checksum.sha256': checksum,
      });
      final doubled = Uint8List.fromList([...duplicate, ...duplicate]);
      expect(() => decodeBackupBytes(doubled), throwsA(same(invalidZip)));
    });

    test('oversized and over-compressed entries are refused', () {
      final declared = withDeclaredSize(validZip(), 91 * 1024 * 1024);
      expect(() => decodeBackupBytes(declared), throwsA(same(backupTooLarge)));
      final compressed = deflatedZipWithLargePayload(4 * 1024 * 1024);
      expect(
        () => decodeBackupBytes(compressed),
        throwsA(same(backupTooLarge)),
      );
    });

    test('schema newer or older than this build is refused', () {
      final newer = zipWithContent(
        data: jsonEncode(validBackupData()),
        manifest:
            '{"app_version":"0.1.0","schema_version":2,"backup_date":"2026-12-12T18:00:00.000Z","format_version":1}',
      );
      expect(() => decodeBackupBytes(newer), throwsA(same(invalidData)));
      final older = zipWithContent(
        data: jsonEncode(validBackupData()),
        manifest:
            '{"app_version":"0.1.0","schema_version":0,"backup_date":"2026-12-12T18:00:00.000Z","format_version":1}',
      );
      expect(() => decodeBackupBytes(older), throwsA(same(invalidData)));
    });

    test('a newer app_version with the same schema is accepted', () {
      final bytes = zipWithContent(
        data: jsonEncode(validBackupData()),
        manifest:
            '{"app_version":"9.9.9","schema_version":1,"backup_date":"2026-12-12T18:00:00.000Z","format_version":1}',
      );
      expect(decodeBackupBytes(bytes)['settings'], isNotNull);
    });
  });

  group('data validation', () {
    test('the reference backup passes', () {
      final snapshot = parseBackupData(validBackupData());
      expect(snapshot.customers, hasLength(2));
      expect(snapshot.jobs, hasLength(2));
      expect(snapshot.materials, hasLength(1));
      expect(snapshot.vault, hasLength(2));
      expect(snapshot.settings.numberFormat, 'arabic');
    });

    test('duplicate ids are refused', () {
      final data = copyOf(validBackupData());
      (data['customers']! as List)[1] = {
        ...(data['customers']! as List)[1] as Map<String, Object?>,
        'id': 1,
      };
      expectRejected(data, 'مكررة');
    });

    test('broken foreign keys are refused', () {
      final data = copyOf(validBackupData());
      ((data['jobs']! as List)[0] as Map<String, Object?>)['customer_id'] = 99;
      expectRejected(data, 'عميل غير موجود');
      final orphan = copyOf(validBackupData());
      ((orphan['materials']! as List)[0] as Map<String, Object?>)['job_id'] =
          99;
      expectRejected(orphan, 'عمل غير موجود');
      final payment = copyOf(validBackupData());
      ((payment['payments']! as List)[0]
              as Map<String, Object?>)['customer_id'] =
          99;
      expectRejected(payment, 'عميل غير موجود');
    });

    test('wrong value types are refused', () {
      final data = copyOf(validBackupData());
      ((data['payments']! as List)[0] as Map<String, Object?>)['amount'] =
          '5000';
      expectRejected(data, 'amount');
      final fractional = copyOf(validBackupData());
      ((fractional['payments']! as List)[0] as Map<String, Object?>)['amount'] =
          5000.5;
      expectRejected(fractional, 'amount');
      final missing = copyOf(validBackupData());
      ((missing['customers']! as List)[0] as Map<String, Object?>).remove(
        'name',
      );
      expectRejected(missing, 'غير معروفة');
    });

    test('invalid settings are refused', () {
      final format = copyOf(validBackupData());
      (format['settings']! as Map<String, Object?>)['number_format'] = 'roman';
      expectRejected(format, 'تنسيق الأرقام');
      final reminder = copyOf(validBackupData());
      (reminder['settings']!
              as Map<String, Object?>)['backup_reminder_enabled'] =
          'yes';
      expectRejected(reminder, 'تذكير');
      final protection = copyOf(validBackupData());
      (protection['settings']! as Map<String, Object?>)['pin_hash'] = 'x';
      expectRejected(protection, 'غير مسموح');
    });

    test('missing settings fall back to latin and no reminder', () {
      final data = copyOf(validBackupData());
      data['settings'] = <String, Object?>{};
      final snapshot = parseBackupData(data);
      expect(snapshot.settings.numberFormat, 'latin');
      expect(snapshot.settings.reminder, false);
    });

    test('invalid calendar dates are refused, future dates accepted', () {
      final bad = copyOf(validBackupData());
      ((bad['vault_transactions']! as List)[0]
              as Map<String, Object?>)['transaction_date'] =
          '2026-02-30';
      expectRejected(bad, 'تقويميًا');
      final future = copyOf(validBackupData());
      ((future['vault_transactions']! as List)[0]
              as Map<String, Object?>)['transaction_date'] =
          '2030-01-01';
      expect(parseBackupData(future).vault.first.transactionDate, '2030-01-01');
      final futurePayment = copyOf(validBackupData());
      ((futurePayment['payments']! as List)[0]
              as Map<String, Object?>)['payment_date'] =
          '2031-05-05';
      expect(parseBackupData(futurePayment).payments, hasLength(1));
    });

    test('a negative vault balance is accepted', () {
      final data = copyOf(validBackupData());
      ((data['vault_transactions']! as List)[1]
              as Map<String, Object?>)['amount'] =
          30000;
      final snapshot = parseBackupData(data);
      expect(
        snapshot.vault.fold<int>(
          0,
          (sum, row) =>
              sum + (row.type == 'deposit' ? row.amount : -row.amount),
        ),
        -20000,
      );
    });

    test('material cost and job total caps are enforced', () {
      final material = copyOf(validBackupData());
      ((material['materials']! as List)[0]
              as Map<String, Object?>)['unit_price'] =
          9999999900;
      expectRejected(material, 'تكلفة الخامة');
      final job = copyOf(validBackupData());
      ((job['jobs']! as List)[1] as Map<String, Object?>)['labor_amount'] =
          9999999900;
      expectRejected(job, 'غير صالح');
      final zero = copyOf(validBackupData());
      ((zero['jobs']! as List)[1] as Map<String, Object?>)['labor_amount'] = 0;
      zero['materials'] = <Object?>[];
      expectRejected(zero, isA<BackupException>() is Pattern ? null : null);
    });

    test('materials on a fixed job are refused', () {
      final data = copyOf(validBackupData());
      ((data['materials']! as List)[0] as Map<String, Object?>)['job_id'] = 10;
      expectRejected(data, 'قيمة ثابتة');
    });

    test('a detailed job whose total becomes zero is refused', () {
      final data = copyOf(validBackupData());
      ((data['jobs']! as List)[1] as Map<String, Object?>)['labor_amount'] = 0;
      data['materials'] = <Object?>[];
      expect(() => parseBackupData(data), throwsA(isA<BackupException>()));
    });

    test('text length limits are enforced on restore', () {
      final data = copyOf(validBackupData());
      ((data['customers']! as List)[0] as Map<String, Object?>)['name'] =
          'ا' * 201;
      expectRejected(data, 'الحد');
      final notes = copyOf(validBackupData());
      ((notes['customers']! as List)[0] as Map<String, Object?>)['notes'] =
          'ن' * 2001;
      expectRejected(notes, 'الحد');
      final unit = copyOf(validBackupData());
      ((unit['materials']! as List)[0] as Map<String, Object?>)['unit'] =
          'م' * 61;
      expectRejected(unit, 'الحد');
      final ok = copyOf(validBackupData());
      ((ok['customers']! as List)[0] as Map<String, Object?>)['name'] =
          'ا' * 200;
      expect(parseBackupData(ok).customers.first.name.length, 200);
    });

    test('invalid phone numbers are refused', () {
      final data = copyOf(validBackupData());
      ((data['customers']! as List)[0] as Map<String, Object?>)['phone'] =
          'call me';
      expectRejected(data, 'الهاتف');
    });

    test('unknown job type or status is refused', () {
      final data = copyOf(validBackupData());
      ((data['jobs']! as List)[0] as Map<String, Object?>)['status'] = 'done';
      expectRejected(data, 'status');
    });

    test('an extra top-level section is refused', () {
      final data = copyOf(validBackupData());
      data['attachments'] = <Object?>[];
      expectRejected(data, 'الأقسام');
    });
  });
}
