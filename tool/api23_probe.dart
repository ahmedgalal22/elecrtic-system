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
import 'package:electrician/features/pdf/pdf_actions.dart';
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
      child: const app.ElectricianApp(),
    ),
  );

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
  if (const bool.fromEnvironment('PDF_DEVICE_INTERACTION')) {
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
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      check(picked != null, 'Expected document re-selection');
      expect(
        sha256.convert(await picked!.readAsBytes()).toString(),
        sha256.convert(original).toString(),
      );
      debugPrint('PDF_INTERACTION SAF_BYTES_MATCH');
      _passes++;
    } on PlatformException catch (e) {
      _failures++;
      debugPrint('PDF_INTERACTION FAILED $e');
    } catch (e) {
      _failures++;
      debugPrint('PDF_INTERACTION FAILED $e');
    }
  }
  debugPrint('API23_PROBE DONE pass=$_passes fail=$_failures');
}
