import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart'
    show GeneratedDatabase, MigrationStrategy, TableInfo;
import 'package:drift/native.dart';
import 'package:electrician/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';

import '../test/support/pdf_probe.dart';
import '../test/support/schema_probe.dart';

class _ProbeDb extends GeneratedDatabase {
  _ProbeDb(File file) : super(NativeDatabase.createInBackground(file));

  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('CREATE TABLE parent (id INTEGER PRIMARY KEY)');
      await customStatement(
        'CREATE TABLE child (id INTEGER PRIMARY KEY, parent_id INTEGER NOT NULL REFERENCES parent(id) ON DELETE RESTRICT)',
      );
    },
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );
}

int _failures = 0;
int _passes = 0;

void check(bool valid, String message) {
  if (!valid) throw StateError(message);
}

void expect(Object? actual, Object? expected) {
  check(actual == expected, 'Expected $expected, got $actual');
}

Future<void> probe(String name, Future<void> Function() body) async {
  try {
    await body().timeout(const Duration(seconds: 30));
    _passes++;
    debugPrint('API23_PROBE PASS $name');
  } catch (error, stack) {
    _failures++;
    debugPrint('API23_PROBE FAIL $name: $error\n$stack');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  check(Platform.isAndroid, 'Run on Android');
  app.main();

  await probe(
    'private Android directory and Keystore read/write/delete',
    () async {
      final dir = await getApplicationSupportDirectory();
      expect(await dir.exists(), true);
      const storage = FlutterSecureStorage();
      const key = 'ci.compatibility.synthetic';
      try {
        await storage.write(key: key, value: 'synthetic-test-only');
        expect(await storage.read(key: key), 'synthetic-test-only');
      } finally {
        await storage.delete(key: key);
      }
      expect(await storage.read(key: key), null);
    },
  );

  await probe('local_auth native capability probes on Android', () async {
    final auth = LocalAuthentication();
    final supported = await auth.isDeviceSupported();
    final canCheck = await auth.canCheckBiometrics;
    final enrolled = await auth.getAvailableBiometrics();
    debugPrint(
      'API23 biometrics: supported=$supported canCheck=$canCheck enrolled=$enrolled',
    );
    // A stock emulator may have no enrolled fingerprints. This test does not
    // claim that a biometric authentication challenge passed.
    if (enrolled.isNotEmpty) expect(supported && canCheck, true);
  });

  await probe('notifications initialize, post, and cancel', () async {
    final notifications = FlutterLocalNotificationsPlugin();
    expect(
      await notifications.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      ),
      true,
    );
    await notifications.show(
      id: 23,
      title: 'اختبار',
      body: 'إشعار تجريبي',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('api23-probe', 'اختبار التوافق'),
      ),
    );
    check(
      (await notifications.getActiveNotifications()).any((n) => n.id == 23),
      'Notification missing',
    );
    await notifications.cancel(id: 23);
    check(
      !(await notifications.getActiveNotifications()).any((n) => n.id == 23),
      'Notification still active',
    );
  });

  await probe(
    'ZIP and SHA-256 preserve a synthetic file and detect mutation',
    () async {
      final bytes = utf8.encode('abc');
      final digest = sha256.convert(bytes).toString();
      expect(
        digest,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      final archive = Archive()
        ..addFile(ArchiveFile('probe.txt', bytes.length, bytes));
      final unpacked = ZipDecoder().decodeBytes(
        ZipEncoder().encode(archive),
        verify: true,
      );
      expect(unpacked.files.single.name, 'probe.txt');
      expect(sha256.convert(unpacked.files.single.content).toString(), digest);
      check(
        sha256.convert([...bytes, 0]).toString() != digest,
        'Digest did not change',
      );
    },
  );

  await probe('Cairo PDF builds and writes locally on device', () async {
    final dir = await (await getTemporaryDirectory()).createTemp('pdf_probe');
    try {
      final bytes = await arabicPdfProbe();
      final saved = await File(
        '${dir.path}/probe.pdf',
      ).writeAsBytes(bytes, flush: true);
      check(await saved.length() > 10000, 'PDF too small');
      expect(
        String.fromCharCodes((await saved.readAsBytes()).take(5)),
        '%PDF-',
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });

  await probe(
    'background Drift persists and enables foreign keys on reopen',
    () async {
      final dir = await (await getApplicationSupportDirectory()).createTemp(
        'drift_probe',
      );
      final file = File('${dir.path}/probe.sqlite');
      var database = _ProbeDb(file);
      try {
        expect(
          (await database.customSelect('PRAGMA foreign_keys').getSingle())
              .read<int>('foreign_keys'),
          1,
        );
        await database.customStatement('INSERT INTO parent (id) VALUES (7)');
        var rejected = false;
        try {
          await database.customStatement(
            'INSERT INTO child (id, parent_id) VALUES (1, 99)',
          );
        } on Exception catch (e) {
          rejected = e.toString().contains('FOREIGN KEY constraint failed');
        }
        check(rejected, 'Expected foreign key rejection');
      } finally {
        await database.close();
      }
      database = _ProbeDb(file);
      try {
        expect(
          (await database.customSelect('PRAGMA foreign_keys').getSingle())
              .read<int>('foreign_keys'),
          1,
        );
        expect(
          (await database.customSelect('SELECT id FROM parent').getSingle())
              .read<int>('id'),
          7,
        );
      } finally {
        await database.close();
        await dir.delete(recursive: true);
      }
    },
  );
  await probe(
    'production schema v1 uses Drift and matches accounting invariants',
    () async {
      final directory = await (await getApplicationSupportDirectory())
          .createTemp('schema_v1');
      try {
        await exerciseSchema(File('${directory.path}/production.sqlite'));
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );
  debugPrint('API23_PROBE DONE pass=$_passes fail=$_failures');
}
