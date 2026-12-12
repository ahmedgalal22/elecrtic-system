import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:electrician/features/backup/backup_codec.dart';

/// Synthetic book of business with known totals:
/// customer 1 owns fixed job 200.00 and detailed job 100.00 + 75.00 material,
/// one payment of 50.00, vault deposit 100.00 and withdrawal 20.00.
Map<String, Object?> validBackupData() => {
  'customers': [
    {
      'id': 1,
      'name': 'أحمد جلال',
      'phone': '+20 100 000 0001',
      'address': 'طنطا',
      'notes': null,
      'created_at': 1000,
      'updated_at': 1000,
    },
    {
      'id': 2,
      'name': 'سامي',
      'phone': null,
      'address': null,
      'notes': 'عميل قديم',
      'created_at': 1100,
      'updated_at': 1200,
    },
  ],
  'jobs': [
    {
      'id': 10,
      'customer_id': 1,
      'title': 'تركيب لوحة',
      'description': null,
      'job_date': '2026-01-05',
      'calculation_type': 'fixed',
      'status': 'active',
      'labor_amount': null,
      'fixed_amount': 20000,
      'notes': null,
      'created_at': 1300,
      'updated_at': 1300,
    },
    {
      'id': 11,
      'customer_id': 2,
      'title': 'تأسيس شقة',
      'description': 'أعمال كهرباء',
      'job_date': '2026-02-10',
      'calculation_type': 'detailed',
      'status': 'cancelled',
      'labor_amount': 10000,
      'fixed_amount': null,
      'notes': null,
      'created_at': 1400,
      'updated_at': 1400,
    },
  ],
  'materials': [
    {
      'id': 20,
      'job_id': 11,
      'name': 'سلك',
      'quantity_milli': 3000,
      'unit': 'متر',
      'unit_price': 2500,
      'created_at': 1500,
      'updated_at': 1500,
    },
  ],
  'payments': [
    {
      'id': 30,
      'customer_id': 1,
      'amount': 5000,
      'payment_date': '2026-02-01',
      'payment_method': 'cash',
      'notes': null,
      'created_at': 1600,
      'updated_at': 1600,
    },
  ],
  'vault_transactions': [
    {
      'id': 40,
      'type': 'deposit',
      'amount': 10000,
      'category': 'دخل العمل',
      'description': null,
      'transaction_date': '2026-03-01',
      'notes': null,
      'created_at': 1700,
      'updated_at': 1700,
    },
    {
      'id': 41,
      'type': 'withdrawal',
      'amount': 2000,
      'category': null,
      'description': 'مصروف',
      'transaction_date': '2026-03-02',
      'notes': null,
      'created_at': 1800,
      'updated_at': 1800,
    },
  ],
  'settings': {'number_format': 'arabic', 'backup_reminder_enabled': true},
};

Map<String, Object?> copyOf(Map<String, Object?> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, Object?>;

Uint8List zipOf(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(
      ArchiveFile(entry.key, entry.value.length, entry.value)
        ..compression = CompressionType.none,
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List zipWithContent({
  required String data,
  String manifest =
      '{"app_version":"0.1.0","schema_version":1,"backup_date":"2026-12-12T18:00:00.000Z","format_version":1}',
  String? checksum,
}) {
  final manifestBytes = utf8.encode(manifest);
  final dataBytes = utf8.encode(data);
  return zipOf({
    'manifest.json': manifestBytes,
    'data.json': dataBytes,
    'checksum.sha256': ascii.encode(
      '${checksum ?? backupDigest(manifestBytes, dataBytes)}\n',
    ),
  });
}

Uint8List validZip([Map<String, Object?>? data]) =>
    zipWithContent(data: jsonEncode(data ?? validBackupData()));

/// Patches the declared uncompressed size in the local header and the central
/// directory so the parser sees an impossible size without inflating anything.
Uint8List withDeclaredSize(Uint8List zip, int size) {
  final result = Uint8List.fromList(zip);
  final view = ByteData.sublistView(result);
  for (var i = 0; i + 4 <= result.length; i++) {
    final signature = view.getUint32(i, Endian.little);
    if (signature == 0x04034b50) {
      view.setUint32(i + 22, size, Endian.little);
    } else if (signature == 0x02014b50) {
      view.setUint32(i + 24, size, Endian.little);
    }
  }
  return result;
}

/// A three-entry ZIP whose data.json is a large, highly compressible payload,
/// so the declared-to-compressed ratio trips the §20.7 cap.
Uint8List deflatedZipWithLargePayload(int size) {
  final manifest = utf8.encode(
    '{"app_version":"0.1.0","schema_version":1,"backup_date":"2026-12-12T18:00:00.000Z","format_version":1}',
  );
  final payload = Uint8List(size);
  final checksum = ascii.encode('${backupDigest(manifest, payload)}\n');
  final archive = Archive();
  for (final (name, bytes, compression) in [
    ('manifest.json', manifest, CompressionType.none),
    ('data.json', payload, CompressionType.deflate),
    ('checksum.sha256', checksum, CompressionType.none),
  ]) {
    archive.addFile(
      ArchiveFile(name, bytes.length, bytes)..compression = compression,
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// Flips one byte inside the stored data.json payload without touching the
/// checksum file, so the CRC and the digest disagree with the content.
Uint8List flipDataByte(Uint8List zip) {
  final result = Uint8List.fromList(zip);
  final marker = utf8.encode('سامي');
  for (var i = 0; i + marker.length <= result.length; i++) {
    var match = true;
    for (var j = 0; j < marker.length; j++) {
      if (result[i + j] != marker[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      result[i] = result[i] ^ 0x01;
      return result;
    }
  }
  throw StateError('Marker not found in ZIP');
}
