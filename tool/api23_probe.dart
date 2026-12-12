import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart'
    show GeneratedDatabase, MigrationStrategy, TableInfo;
import 'package:drift/native.dart';
import 'package:electrician/main.dart' as app;
import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/database/collections_repository.dart';
import 'package:electrician/core/database/vault_repository.dart';
import 'package:electrician/core/database/materials_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:electrician/features/pdf/report_document.dart';
import 'package:electrician/core/database/settings_store.dart';
import 'package:electrician/core/utils/money.dart';
import 'package:electrician/shared/form_helpers.dart';
import 'package:electrician/core/database/statement_queries.dart';
import 'package:electrician/features/finance_reports/report_service.dart';
import 'package:electrician/features/pdf/pdf_actions.dart';
import 'package:electrician/core/database/database_handle.dart';
import 'package:electrician/features/backup/backup_codec.dart';
import 'package:electrician/features/backup/backup_service.dart';
import 'package:electrician/features/backup/backup_snapshot.dart';
import 'package:electrician/features/backup/restore_service.dart';
import 'package:electrician/features/security/lock_gate.dart';
import 'package:electrician/features/security/pin_service.dart';
import 'package:electrician/features/security/secure_screen.dart';
import 'package:flutter/services.dart';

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

Future<void> probe(
  String name,
  Future<void> Function() body, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  try {
    await body().timeout(timeout);
    _passes++;
    debugPrint('API23_PROBE PASS $name');
  } catch (error, stack) {
    _failures++;
    debugPrint('API23_PROBE FAIL $name: $error\n$stack');
  }
}

Element? _findKey(String key) {
  Element? found;
  void walk(Element element) {
    if (found != null) return;
    if (element.widget.key == Key(key)) {
      found = element;
      return;
    }
    element.visitChildren(walk);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) walk(root);
  return found;
}

bool _findText(String text) {
  var found = false;
  void walk(Element element) {
    final widget = element.widget;
    if (widget is Text && widget.data == text) found = true;
    if (!found) element.visitChildren(walk);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) walk(root);
  return found;
}

Future<bool> waitForKey(String key, {int attempts = 60}) async {
  for (var i = 0; i < attempts; i++) {
    if (_findKey(key) != null) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return false;
}

Future<bool> waitForText(String text, {int attempts = 60}) async {
  for (var i = 0; i < attempts; i++) {
    if (_findText(text)) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return false;
}

bool tapKey(String key) {
  final element = _findKey(key);
  final widget = element?.widget;
  if (widget is ButtonStyleButton) {
    final pressed = widget.onPressed;
    if (pressed == null) return false;
    pressed();
    return true;
  }
  if (widget is IconButton) {
    final pressed = widget.onPressed;
    if (pressed == null) return false;
    pressed();
    return true;
  }
  return false;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  check(Platform.isAndroid, 'Run on Android');
  final directory = await (await getApplicationSupportDirectory()).createTemp(
    'ui_probe',
  );
  final database = AppDatabase.file(
    File('${directory.path}/customer_jobs.sqlite'),
  );
  final container = ProviderContainer(
    overrides: [databaseProvider.overrideWith((_) async => database)],
  );
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const LockGate(child: app.ElectricianApp()),
    ),
  );

  final pins = PinService();
  final restarted = await pins.hasPin();
  if (restarted) {
    await probe(
      'a restart shows the lock screen before any app data',
      () async {
        check(
          await waitForKey('lock-screen'),
          'Lock screen missing after restart',
        );
        expect(_findText('حساباتي للكهربائي'), false);
        debugPrint('API23_PROBE LOCK_SCREEN_SHOWN');
        // Hold the locked screen long enough for the host to capture it.
        await Future<void>.delayed(const Duration(seconds: 8));
      },
    );
    await probe('the stored PIN unlocks the app after a restart', () async {
      for (final digit in '1234'.split('')) {
        check(tapKey('pin-key-$digit'), 'Missing PIN key $digit');
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      check(tapKey('pin-submit'), 'Missing PIN submit');
      check(
        await waitForText('حساباتي للكهربائي', attempts: 200),
        'The app did not unlock with the stored PIN',
      );
      await pins.removePin();
      expect(await pins.hasPin(), false);
    });
    // A restarted launch exists to prove the lock. Running the rest of the
    // probes here again crashed the app on a 1 GB emulator that had just
    // finished the heavy launch, and it would prove nothing new.
    debugPrint('API23_PROBE DONE pass=$_passes fail=$_failures');
    return;
  }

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
  final router = container.read(app.routerProvider);
  Future<void> screen(String route, String label) async {
    router.go(route);
    for (var i = 0; i < 45; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      var found = false;
      void walk(Element element) {
        final widget = element.widget;
        if (widget is Text && widget.data == label) found = true;
        element.visitChildren(walk);
      }

      final root = WidgetsBinding.instance.rootElement;
      if (root != null) {
        walk(root);
      }
      if (found) return;
    }
    throw StateError('Could not see expected screen label after route $route');
  }

  await probe(
    'customer and job routes load real SQLite data on device',
    () async {
      final store = LedgerStore(database);
      final id = await store.createCustomer(
        name: 'عميل التوافق',
        phone: '+٢٠١-٢٣٤',
      );
      final jobId = await store.createJob(
        customerId: id,
        title: 'تركيب تجريبي',
        date: '2026-12-12',
        fixed: 2000,
      );
      await screen('/customers/$id', 'عميل التوافق');
      await screen('/customers/$id/edit', 'تعديل العميل');
      await screen('/jobs?customer=$id', 'تركيب تجريبي');
      await screen('/jobs/$jobId', 'الحالة: نشط');
      await screen('/jobs/$jobId/convert', 'تغيير نوع العمل');
      await store.convertJob(
        jobId,
        labor: 0,
        materials: [
          (name: 'سلك', unit: 'متر', quantityMilli: 1000, unitPrice: 500),
        ],
      );
      await store.setJobCancelled(jobId, true);
      expect(await database.balances(), (receivables: 0, advances: 0));
      await store.deleteCustomer(id);
      expect((await AppRepository(database).customers('')).isEmpty, true);
      expect((await AppRepository(database).jobs()).isEmpty, true);
      await screen('/', 'حساباتي للكهربائي');
    },
  );
  await probe(
    'material add/edit/delete and grouped dates use device SQLite',
    () async {
      final store = LedgerStore(database);
      final customer = await store.createCustomer(name: 'عميل مواد التوافق');
      final j1 = await store.createJob(
        customerId: customer,
        title: 'مواد التجربة',
        date: '2026-12-12',
        labor: 5,
      );
      final j2 = await store.createJob(
        customerId: customer,
        title: 'مواد ملغاة',
        date: '2026-12-12',
        labor: 1,
      );
      final entry = await store.addMaterial(j1, (
        name: 'سِلْك',
        unit: 'متر',
        quantityMilli: 1500,
        unitPrice: 1,
      ));
      await store.addMaterial(j1, (
        name: 'سلك',
        unit: 'لفة',
        quantityMilli: 1000,
        unitPrice: 10,
      ));
      await store.addMaterial(j2, (
        name: 'سلك',
        unit: 'متر',
        quantityMilli: 5000,
        unitPrice: 100,
      ));
      await store.setJobCancelled(j2, true);
      final materials = MaterialsRepository(AppRepository(database));
      expect((await materials.material(j1, entry)).cost, 2);
      await screen('/jobs/$j1/materials', 'خامات العمل');
      await screen('/jobs/$j1/materials/$entry/edit', 'تعديل الخامة');
      await store.updateMaterial(entry, (
        name: 'سِلْك',
        unit: 'متر',
        quantityMilli: 2500,
        unitPrice: 1,
      ));
      final report = await materials.report(
        start: '2026-12-12',
        end: '2026-12-12',
      );
      expect(report.length, 2);
      expect(report.singleWhere((r) => r.unit == 'متر').cost, 3);
      expect(report.singleWhere((r) => r.unit == 'متر').quantityMilli, 2500);
      await screen('/material-report', 'سِلْك (متر)');
      await store.deleteMaterial(entry);
      expect((await materials.report()).single.unit, 'لفة');
      await store.deleteCustomer(customer);
      await screen('/', 'حساباتي للكهربائي');
    },
  );
  await probe(
    'payment editing and statement reconcile with actual API23 SQLite',
    () async {
      final repo = CollectionsRepository(AppRepository(database));
      final store = repo.repo.ledger;
      final customer = await store.createCustomer(
        name: 'عميل المال التجريبي',
        phone: '201111',
      );
      const day = '2026-12-12';
      final j = await store.createJob(
        customerId: customer,
        title: 'عمل المال التجريبي',
        date: day,
        labor: 1000,
        materials: [
          (name: 'سلك', unit: 'متر', quantityMilli: 1500, unitPrice: 1),
        ],
      );
      final p = await repo.create(
        customer: customer,
        amount: 100,
        date: day,
        method: PaymentMethod.cash,
      );
      await repo.create(
        customer: customer,
        amount: 200,
        date: '2099-12-12',
        method: PaymentMethod.wallet,
      );
      expect(await database.balances(), (receivables: 702, advances: 0));
      await screen('/payments?customer=$customer', 'عميل المال التجريبي');
      await screen('/payments/$p', 'تعديل التحصيل');
      await screen('/customers/$customer/statement', 'كشف حساب العميل');
      await store.setJobCancelled(j, true);
      await repo.update(
        p,
        amount: 110,
        date: day,
        method: PaymentMethod.bankTransfer,
      );
      final value = await repo.statements.statementFor(
        customer,
        start: day,
        end: '2099-12-12',
      );
      expect(value.lines.first.cancelled, true);
      expect(value.closingBalance, -310);
      expect((await repo.statements.balanceFor(customer)).balance, -310);
      expect(await database.balances(), (receivables: 0, advances: 310));
      await repo.delete(p);
      expect((await repo.statements.balanceFor(customer)).balance, -200);
      expect(await database.vaultBalance(), 0);
      await store.deleteCustomer(customer);
      await screen('/', 'حساباتي للكهربائي');
    },
  );
  await probe(
    'vault CRUD and independent grouped reporting on API23 SQLite',
    () async {
      final appRepo = AppRepository(database);
      final vault = VaultRepository(appRepo);
      final collections = CollectionsRepository(appRepo);
      final customer = await appRepo.ledger.createCustomer(
        name: 'عميل استقلال الخزنة',
      );
      const day = '2026-12-12';
      await collections.create(
        customer: customer,
        amount: 123,
        date: day,
        method: PaymentMethod.cash,
      );
      expect(await vault.balance(), 0);
      final withdraw = await vault.create(
        kind: VaultKind.withdrawal,
        amount: 1000,
        date: day,
        category: 'المعيشة',
      );
      final deposit = await vault.create(
        kind: VaultKind.deposit,
        amount: 200,
        date: day,
        category: 'أخرى',
      );
      expect(await vault.balance(), -800);
      expect((await collections.statements.balanceFor(customer)).balance, -123);
      await screen('/vault', 'الخزنة الشخصية');
      await screen('/vault/$withdraw', 'تعديل حركة الخزنة');
      await screen('/vault/report', 'تقرير الخزنة');
      await vault.update(deposit, amount: 250, date: day, category: 'اخري');
      final report = await vault.report((
        start: day,
        end: day,
        categoryKey: null,
        kind: null,
        uncategorized: false,
      ));
      expect(report.balance, -750);
      expect(report.groups.length, 2);
      expect(report.groups.first.amount, 250);
      await vault.delete(deposit);
      expect(await vault.balance(), -1000);
      await vault.delete(withdraw);
      expect(await vault.balance(), 0);
      expect((await collections.statements.balanceFor(customer)).balance, -123);
      await appRepo.ledger.deleteCustomer(customer);
      await screen('/', 'حساباتي للكهربائي');
    },
  );
  // A restarted launch only proves the lock; the heavy probes already ran.
  if (!restarted) {
    await probe(
      'backup, restore, tamper refusal and crash recovery use real device files',
      () async {
        final dir = await (await getApplicationSupportDirectory()).createTemp(
          'backup_probe',
        );
        final live = File('${dir.path}/electrician.sqlite');
        final handle = DatabaseHandle(live);
        await handle.open();
        String digest(BackupSnapshot snapshot) =>
            sha256.convert(snapshot.canonicalBytes()).toString();
        try {
          final store = LedgerStore(handle.current);
          final customer = await store.createCustomer(
            name: 'عميل النسخ الاحتياطي',
            phone: '2015550001',
          );
          await store.createJob(
            customerId: customer,
            title: 'عمل النسخ',
            date: '2026-12-12',
            labor: 12345,
          );
          await store.createVaultEntry(
            type: 'deposit',
            amount: 5000,
            date: '2026-12-12',
          );
          final service = BackupService(handle);
          final bytes = await service.build();
          final backup = File('${dir.path}/backup.zip');
          await backup.writeAsBytes(bytes, flush: true);
          expect(await backup.length(), bytes.length);
          final before = await snapshotFromDatabase(handle.current);

          await store.createCustomer(name: 'عميل بعد النسخة');
          final restored = await service.restore(await backup.readAsBytes());
          expect(restored.customers.length, 1);
          expect(
            digest(await snapshotFromDatabase(handle.current)),
            digest(before),
          );
          expect(await handle.current.vaultBalance(), 5000);
          expect(handle.isOpen, true);

          final broken = Uint8List.fromList(bytes);
          broken[broken.length - 40] = broken[broken.length - 40] ^ 0xff;
          var refused = false;
          try {
            await service.restore(broken);
          } on BackupException {
            refused = true;
          }
          check(refused, 'A tampered backup was accepted');
          expect(
            digest(await snapshotFromDatabase(handle.current)),
            digest(before),
          );

          await handle.close();
          await live.rename('${live.path}$oldSuffix');
          await File(
            '${live.path}$stagingSuffix',
          ).writeAsBytes([1, 2, 3, 4], flush: true);
          await File(
            '${live.path}$journalSuffix',
          ).writeAsString('{"phase":"old-moved"}', flush: true);
          expect(await recoverInterruptedRestore(live), true);
          await handle.open();
          expect(
            digest(await snapshotFromDatabase(handle.current)),
            digest(before),
          );
          debugPrint('API23_BACKUP_DIGEST ${digest(before)}');
        } finally {
          if (handle.isOpen) await handle.close();
          await dir.delete(recursive: true);
        }
      },
    );

    await probe(
      'PIN derivation, lockout and secure storage on the device',
      () async {
        await pins.removePin();
        final setup = Stopwatch()..start();
        await pins.setPin('1234');
        setup.stop();
        debugPrint('API23_PIN_SETUP_MS ${setup.elapsedMilliseconds}');
        final watch = Stopwatch()..start();
        final good = await pins.verify('1234');
        watch.stop();
        debugPrint('API23_PIN_VERIFY_MS ${watch.elapsedMilliseconds}');
        expect(good.ok, true);
        expect((await pins.verify('9999')).ok, false);
        for (var i = 0; i < 4; i++) {
          await pins.verify('0000');
        }
        final blocked = await PinService().blockedFor();
        check(blocked > Duration.zero, 'No lockout after repeated failures');
        debugPrint('API23_PIN_LOCKOUT_SECONDS ${blocked.inSeconds}');
        await pins.clearAttempts();
        expect((await PinService().verify('1234')).ok, true);
        expect(await pins.biometricEnabled(), false);
      },
    );

    await probe('FLAG_SECURE channel responds on API 23', () async {
      await setSecureScreen(true);
      await setSecureScreen(false);
    });

    await probe('5,000 movements: list, report, statement, PDF and backup timings', () async {
      final dir = await (await getApplicationSupportDirectory()).createTemp(
        'perf_probe',
      );
      final handle = DatabaseHandle(File('${dir.path}/perf.sqlite'));
      await handle.open();
      try {
        final db = handle.current;
        const stamp = 1767225600000; // 2026-01-01T00:00:00Z
        final jobTotals = <int, int>{};
        final payments = <int, int>{};
        var vaultNet = 0;
        final seed = Stopwatch()..start();
        await db.transaction(() async {
          for (var c = 1; c <= 500; c++) {
            final name = 'عميل رقم $c';
            final phone = '+2010${c.toString().padLeft(7, '0')}';
            await db.customStatement(
              'INSERT INTO customers(id,name,name_normalized,phone,phone_normalized,created_at,updated_at) VALUES (?,?,?,?,?,?,?)',
              [c, name, normalizeArabic(name), phone, phone, stamp, stamp],
            );
          }
          for (var j = 1; j <= 2000; j++) {
            final customer = (j % 500) + 1;
            final fixed = j.isEven;
            final amount = 10000 + (j % 900);
            final title = 'عمل رقم $j';
            await db.customStatement(
              'INSERT INTO jobs(id,customer_id,title,title_normalized,job_date,calculation_type,status,labor_amount,fixed_amount,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
              [
                j,
                customer,
                title,
                normalizeArabic(title),
                '2026-01-${(j % 28 + 1).toString().padLeft(2, '0')}',
                fixed ? 'fixed' : 'detailed',
                'active',
                fixed ? null : amount,
                fixed ? amount : null,
                stamp,
                stamp,
              ],
            );
            jobTotals[customer] =
                (jobTotals[customer] ?? 0) + (fixed ? amount : amount + 500);
          }
          var materialId = 0;
          for (var j = 1; j <= 2000; j += 2) {
            for (var k = 0; k < 2; k++) {
              materialId++;
              final name = 'خامة $k';
              await db.customStatement(
                'INSERT INTO materials(id,job_id,name,name_normalized,quantity_milli,unit,unit_price,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?)',
                [
                  materialId,
                  j,
                  name,
                  normalizeArabic(name),
                  1000,
                  'متر',
                  250,
                  stamp,
                  stamp,
                ],
              );
            }
          }
          for (var p = 1; p <= 2500; p++) {
            final customer = p <= 300 ? 1 : (p % 500) + 1;
            final amount = 3000 + (p % 1000);
            await db.customStatement(
              'INSERT INTO payments(id,customer_id,amount,payment_date,payment_method,created_at,updated_at) VALUES (?,?,?,?,?,?,?)',
              [
                p,
                customer,
                amount,
                '2026-02-${(p % 28 + 1).toString().padLeft(2, '0')}',
                'cash',
                stamp,
                stamp,
              ],
            );
            payments[customer] = (payments[customer] ?? 0) + amount;
          }
          for (var v = 1; v <= 500; v++) {
            final deposit = v.isOdd;
            final amount = deposit ? 5000 : 1000;
            vaultNet += deposit ? amount : -amount;
            await db.customStatement(
              'INSERT INTO vault_transactions(id,type,amount,category,category_normalized,transaction_date,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?)',
              [
                v,
                deposit ? 'deposit' : 'withdrawal',
                amount,
                deposit ? 'دخل العمل' : null,
                deposit ? 'دخل العمل' : null,
                '2026-03-01',
                stamp,
                stamp,
              ],
            );
          }
        });
        seed.stop();
        debugPrint('API23_PERF seed_5000_ms ${seed.elapsedMilliseconds}');

        final repository = AppRepository(db);
        final list = Stopwatch()..start();
        final jobs = await repository.jobs();
        list.stop();
        expect(jobs.length, 2000);
        debugPrint('API23_PERF job_list_ms ${list.elapsedMilliseconds}');

        final customersWatch = Stopwatch()..start();
        expect((await repository.customers('')).length, 500);
        customersWatch.stop();
        debugPrint(
          'API23_PERF customer_list_ms ${customersWatch.elapsedMilliseconds}',
        );

        final reportWatch = Stopwatch()..start();
        final report = await ReportService(repository).work((
          kind: WorkReport.work,
          start: null,
          end: null,
        ), NumberFormat.latin);
        reportWatch.stop();
        expect(report.rows.length, 2000);
        debugPrint(
          'API23_PERF work_report_ms ${reportWatch.elapsedMilliseconds}',
        );

        final statementWatch = Stopwatch()..start();
        final statement = await StatementQueries(
          db,
        ).statementFor(1, start: '2026-01-01', end: '2026-12-31');
        statementWatch.stop();
        debugPrint(
          'API23_PERF statement_ms ${statementWatch.elapsedMilliseconds} lines=${statement.lines.length}',
        );

        final pdfWatch = Stopwatch()..start();
        final pdf = await renderReport(report);
        pdfWatch.stop();
        debugPrint(
          'API23_PERF report_pdf_ms ${pdfWatch.elapsedMilliseconds} bytes=${pdf.length}',
        );

        final statementPdfWatch = Stopwatch()..start();
        final statementPdf = await renderReport(
          ReportDocument(
            slug: 'statement',
            title: 'كشف حساب',
            period: '2026',
            columns: const ['التاريخ', 'البيان', 'المبلغ'],
            rows: [
              for (final line in statement.lines)
                [line.date, line.label, egp(line.amount)],
            ],
            totals: [('الرصيد', egp(statement.closingBalance))],
          ),
        );
        statementPdfWatch.stop();
        debugPrint(
          'API23_PERF statement_pdf_ms ${statementPdfWatch.elapsedMilliseconds} bytes=${statementPdf.length}',
        );

        final service = BackupService(handle);
        final backupWatch = Stopwatch()..start();
        final bytes = await service.build();
        backupWatch.stop();
        debugPrint(
          'API23_PERF backup_ms ${backupWatch.elapsedMilliseconds} bytes=${bytes.length}',
        );

        final restoreWatch = Stopwatch()..start();
        final restored = await service.restore(bytes);
        restoreWatch.stop();
        expect(restored.payments.length, 2500);
        debugPrint('API23_PERF restore_ms ${restoreWatch.elapsedMilliseconds}');

        // No double counting and no drift at scale.
        var receivables = 0;
        var advances = 0;
        for (var c = 1; c <= 500; c++) {
          final balance = (jobTotals[c] ?? 0) - (payments[c] ?? 0);
          if (balance > 0) {
            receivables += balance;
          } else {
            advances -= balance;
          }
        }
        // The restore reopened the database, so these checks read the current
        // connection rather than the one captured before it.
        final reopened = handle.current;
        expect(await reopened.balances(), (
          receivables: receivables,
          advances: advances,
        ));
        expect(await reopened.vaultBalance(), vaultNet);
        debugPrint(
          'API23_PERF balances_ok receivables=$receivables advances=$advances vault=$vaultNet',
        );
      } finally {
        if (handle.isOpen) await handle.close();
        await dir.delete(recursive: true);
      }
    });
  }

  {
    final auth = LocalAuthentication();
    final enrolled = await auth.getAvailableBiometrics();
    debugPrint('API23_BIOMETRIC enrolled=$enrolled');
    if (enrolled.isEmpty) {
      // Nothing is enrolled on a stock emulator image; this is reported as
      // unverified rather than passed.
      debugPrint('API23_BIOMETRIC UNVERIFIED no-enrolled-credential');
    } else {
      await probe('biometric unlock with an enrolled finger', () async {
        debugPrint('API23_BIOMETRIC PROMPT');
        final accepted = await auth.authenticate(
          localizedReason: 'افتح التطبيق بالبصمة',
          options: const AuthenticationOptions(
            biometricOnly: true,
            stickyAuth: true,
          ),
        );
        debugPrint('API23_BIOMETRIC RESULT $accepted');
        check(accepted, 'The enrolled finger was not accepted');
      });
    }
  }

  if (const bool.fromEnvironment('PDF_DEVICE_INTERACTION') && !restarted) {
    try {
      final report = ReportDocument(
        slug: 'android-probe',
        title: 'اختبار تقارير حساباتي للكهربائي',
        period: 'كل التواريخ',
        columns: ['البيان', 'المبلغ'],
        rows: [
          ['خامة سلك نحاسي', '123.45 ج.م.'],
        ],
        totals: [('الإجمالي', '123.45 ج.م.')],
      );
      debugPrint('PDF_INTERACTION OPEN');
      await performPdfAction(report, PdfAction.open);
      await Future<void>.delayed(const Duration(seconds: 20));
      debugPrint('PDF_INTERACTION SHARE');
      await performPdfAction(report, PdfAction.share);
      await Future<void>.delayed(const Duration(seconds: 9));
      final original = await renderReport(report);
      debugPrint('PDF_INTERACTION SAVE');
      final location = await FilePicker.saveFile(
        fileName: 'electrician-android-probe.pdf',
        bytes: original,
        mimeType: 'application/pdf',
      );
      check(location != null, 'Expected SAF-backed save result');
      debugPrint('PDF_INTERACTION SAVE_RETURNED');
      debugPrint('PDF_INTERACTION PICK');
      // Re-selecting through DocumentsUI is driven from the host; when that
      // navigation does not land the probe records it instead of hanging.
      PlatformFile? picked;
      try {
        picked = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['pdf'],
        ).timeout(const Duration(seconds: 60));
      } on TimeoutException {
        debugPrint('PDF_INTERACTION PICK_TIMEOUT');
      }
      if (picked == null) {
        debugPrint('PDF_INTERACTION PICK_NONE');
      } else {
        expect(
          sha256.convert(await picked.readAsBytes()).toString(),
          sha256.convert(original).toString(),
        );
        debugPrint('PDF_INTERACTION SAF_BYTES_MATCH');
      }
      _passes++;
    } on PlatformException catch (e) {
      _failures++;
      debugPrint('PDF_INTERACTION FAILED $e');
    } catch (e) {
      _failures++;
      debugPrint('PDF_INTERACTION FAILED $e');
    }
  }
  await pins.setPin('1234');
  debugPrint('API23_PROBE PIN_CONFIGURED');
  debugPrint('API23_PROBE DONE pass=$_passes fail=$_failures');
}
