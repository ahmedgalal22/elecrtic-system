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
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';

import '../test/support/pdf_probe.dart';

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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android app boots in Arabic RTL', (tester) async {
    expect(Platform.isAndroid, isTrue);
    app.main();
    await tester.pumpAndSettle();
    final heading = find.text(app.appName);
    expect(heading, findsOneWidget);
    expect(Directionality.of(tester.element(heading)), TextDirection.rtl);
    await tester.pumpAndSettle();
  });

  testWidgets('private Android directory and Keystore read/write/delete', (
    tester,
  ) async {
    final dir = await getApplicationSupportDirectory();
    expect(await dir.exists(), isTrue);
    const storage = FlutterSecureStorage();
    const key = 'ci.compatibility.synthetic';
    try {
      await storage.write(key: key, value: 'synthetic-test-only');
      expect(await storage.read(key: key), 'synthetic-test-only');
    } finally {
      await storage.delete(key: key);
    }
    expect(await storage.read(key: key), isNull);
  });

  testWidgets('local_auth native capability probes on Android', (tester) async {
    final auth = LocalAuthentication();
    final supported = await auth.isDeviceSupported();
    final canCheck = await auth.canCheckBiometrics;
    final enrolled = await auth.getAvailableBiometrics();
    debugPrint(
      'API23 biometrics: supported=$supported canCheck=$canCheck enrolled=$enrolled',
    );
    // A stock emulator may have no enrolled fingerprints. This test does not
    // claim that a biometric authentication challenge passed.
    if (enrolled.isNotEmpty) expect(supported && canCheck, isTrue);
  });

  testWidgets('notifications initialize, post, and cancel', (tester) async {
    final notifications = FlutterLocalNotificationsPlugin();
    expect(
      await notifications.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      ),
      isTrue,
    );
    await notifications.show(id: 23, title: 'اختبار', body: 'إشعار تجريبي');
    expect(
      (await notifications.getActiveNotifications()).map((n) => n.id),
      contains(23),
    );
    await notifications.cancel(id: 23);
    expect(
      (await notifications.getActiveNotifications()).map((n) => n.id),
      isNot(contains(23)),
    );
  });

  testWidgets('ZIP and SHA-256 preserve a synthetic file and detect mutation', (
    tester,
  ) async {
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
    expect(sha256.convert([...bytes, 0]).toString(), isNot(digest));
  });

  testWidgets('Cairo PDF builds and writes locally on device', (tester) async {
    final dir = await (await getTemporaryDirectory()).createTemp('pdf_probe');
    try {
      final bytes = await arabicPdfProbe();
      final saved = await File(
        '${dir.path}/probe.pdf',
      ).writeAsBytes(bytes, flush: true);
      expect(await saved.length(), greaterThan(10000));
      expect(
        String.fromCharCodes((await saved.readAsBytes()).take(5)),
        '%PDF-',
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('background Drift persists and enables foreign keys on reopen', (
    tester,
  ) async {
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
      await expectLater(
        database.customStatement(
          'INSERT INTO child (id, parent_id) VALUES (1, 99)',
        ),
        throwsA(isA<Exception>()),
      );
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
  });
}
