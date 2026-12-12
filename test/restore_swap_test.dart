import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/core/database/database_handle.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/database/settings_store.dart';
import 'package:electrician/features/backup/backup_codec.dart';
import 'package:electrician/features/backup/backup_service.dart';
import 'package:electrician/features/backup/backup_snapshot.dart';
import 'package:electrician/features/backup/restore_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/backup_fixtures.dart';

class Harness {
  Harness(this.directory);
  final Directory directory;
  late DatabaseHandle handle;
  late BackupService service;
  File get live => File('${directory.path}/electrician.sqlite');

  Future<void> start() async {
    handle = DatabaseHandle(live);
    await handle.open();
    service = BackupService(handle);
  }

  LedgerStore get store => LedgerStore(handle.current);

  Future<void> stop() async {
    if (handle.isOpen) await handle.close();
  }

  Future<void> dispose() async {
    await stop();
    await directory.delete(recursive: true);
  }
}

Future<Harness> newHarness() async {
  final directory = await Directory.systemTemp.createTemp('restore_test');
  final harness = Harness(directory);
  await harness.start();
  return harness;
}

Future<void> seed(Harness harness, {String customer = 'أحمد'}) async {
  final store = harness.store;
  final customerId = await store.createCustomer(
    name: customer,
    phone: '+201000000001',
  );
  final jobId = await store.createJob(
    customerId: customerId,
    title: 'تركيب',
    date: '2026-01-05',
    labor: 10000,
    materials: [
      (name: 'سلك', unit: 'متر', quantityMilli: 3000, unitPrice: 2500),
    ],
  );
  await store.createPayment(
    customerId: customerId,
    amount: 5000,
    date: '2026-01-06',
    method: 'cash',
  );
  await store.createVaultEntry(
    type: 'deposit',
    amount: 20000,
    date: '2026-01-07',
    category: 'دخل العمل',
  );
  await store.createVaultEntry(
    type: 'withdrawal',
    amount: 30000,
    date: '2026-01-08',
  );
  expect(jobId, isPositive);
}

void main() {
  test('the live database runs in WAL mode and keeps a sidecar file', () async {
    final harness = await newHarness();
    try {
      final mode = await harness.handle.current
          .customSelect('PRAGMA journal_mode')
          .getSingle();
      expect(mode.read<String>('journal_mode'), 'wal');
      await seed(harness);
      expect(await File('${harness.live.path}-wal').exists(), true);
    } finally {
      await harness.dispose();
    }
  });

  test('backup then restore round-trips the whole book', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final bytes = await harness.service.build();
      final expected = await snapshotFromDatabase(harness.handle.current);

      // Move the live database on: an extra customer that the backup lacks.
      await harness.store.createCustomer(name: 'عميل لاحق');
      expect(
        (await AppRepository(harness.handle.current).customers('')).length,
        2,
      );

      final restored = await harness.service.restore(bytes);
      expect(restored.customers, hasLength(1));
      final now = await snapshotFromDatabase(harness.handle.current);
      expect(now.canonicalBytes(), expected.canonicalBytes());
      expect(
        (await AppRepository(harness.handle.current).customers('')).single.name,
        'أحمد',
      );
      // A negative vault balance is accepted, never treated as corruption.
      expect(await harness.handle.current.vaultBalance(), -10000);
      // No staging, journal or old copy is left behind.
      expect(await File('${harness.live.path}$stagingSuffix').exists(), false);
      expect(await File('${harness.live.path}$oldSuffix').exists(), false);
      expect(await File('${harness.live.path}$journalSuffix').exists(), false);
    } finally {
      await harness.dispose();
    }
  });

  test('a restore replaces a database that still has WAL sidecars', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final bytes = await harness.service.build();
      await harness.store.createCustomer(name: 'عميل لاحق');
      expect(await File('${harness.live.path}-wal').exists(), true);
      await harness.service.restore(bytes);
      expect(
        (await harness.handle.current
                .customSelect('PRAGMA integrity_check')
                .getSingle())
            .read<String>('integrity_check'),
        'ok',
      );
      expect(
        (await AppRepository(harness.handle.current).customers('')).single.name,
        'أحمد',
      );
      expect(await File('${harness.live.path}$oldSuffix').exists(), false);
      expect(
        await File('${harness.live.path}$stagingSuffix-wal').exists(),
        false,
      );
    } finally {
      await harness.dispose();
    }
  });

  test('an invalid backup is refused and the live data stays usable', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final bytes = await harness.service.build();
      await harness.store.createCustomer(name: 'عميل لاحق');
      final before = await snapshotFromDatabase(harness.handle.current);

      final broken = Uint8List.fromList(bytes);
      broken[broken.length - 40] = broken[broken.length - 40] ^ 0xff;
      await expectLater(
        harness.service.restore(broken),
        throwsA(isA<BackupException>()),
      );
      expect(
        (await snapshotFromDatabase(harness.handle.current)).canonicalBytes(),
        before.canonicalBytes(),
      );
      expect(harness.handle.isOpen, true);
      expect(
        (await AppRepository(harness.handle.current).customers('')).length,
        2,
      );
    } finally {
      await harness.dispose();
    }
  });

  test(
    'a re-checksummed but invalid backup is refused before staging',
    () async {
      final harness = await newHarness();
      try {
        await seed(harness);
        final data = copyOf(validBackupData());
        ((data['customers']! as List)[1] as Map<String, Object?>)['id'] = 1;
        final bytes = zipWithContent(data: jsonEncode(data));
        final before = await snapshotFromDatabase(harness.handle.current);
        await expectLater(
          harness.service.restore(bytes),
          throwsA(
            isA<BackupException>().having(
              (e) => e.message,
              'message',
              contains('مكررة'),
            ),
          ),
        );
        expect(
          (await snapshotFromDatabase(harness.handle.current)).canonicalBytes(),
          before.canonicalBytes(),
        );
        expect(
          await File('${harness.live.path}$stagingSuffix').exists(),
          false,
        );
      } finally {
        await harness.dispose();
      }
    },
  );

  test('staging is built with every constraint, trigger and view', () async {
    final directory = await Directory.systemTemp.createTemp('staging_test');
    final staging = AppDatabase.file(File('${directory.path}/staging.sqlite'));
    try {
      final objects = await staging
          .customSelect(
            "SELECT type,name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
          )
          .get();
      final names = {
        for (final row in objects)
          row.read<String>('type'): row.read<String>('name'),
      };
      expect(
        objects.where((row) => row.read<String>('type') == 'trigger').length,
        6,
      );
      expect(
        objects.where((row) => row.read<String>('type') == 'view').length,
        10,
      );
      expect(names.containsKey('table'), true);
      final foreignKeys = await staging
          .customSelect('PRAGMA foreign_keys')
          .getSingle();
      expect(foreignKeys.read<int>('foreign_keys'), 1);
      await staging.customStatement(
        'INSERT INTO customers(id,name,name_normalized,created_at,updated_at) VALUES (1,?,?,1,1)',
        ['عميل', 'عميل'],
      );
      await staging.customStatement(
        "INSERT INTO jobs(id,customer_id,title,title_normalized,job_date,calculation_type,status,fixed_amount,created_at,updated_at) VALUES (1,1,'عمل','عمل','2026-01-01','fixed','active',1000,1,1)",
      );
      var rejected = false;
      try {
        await staging.customStatement(
          'INSERT INTO materials(id,job_id,name,name_normalized,quantity_milli,unit,unit_price,created_at,updated_at) VALUES (1,1,?,?,1000,?,100,1,1)',
          ['سلك', 'سلك', 'متر'],
        );
      } on Exception catch (error) {
        rejected = error.toString().contains('Fixed job cannot have materials');
      }
      expect(rejected, true);
    } finally {
      await staging.close();
      await directory.delete(recursive: true);
    }
  });

  test('a failed rename rolls back and keeps the current database', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final bytes = await harness.service.build();
      await harness.store.createCustomer(name: 'عميل لاحق');
      final before = await snapshotFromDatabase(harness.handle.current);

      var calls = 0;
      final engine = RestoreEngine(
        target: harness.live,
        openDatabase: (file) async => AppDatabase.file(file),
        closeDatabase: harness.handle.close,
        rename: (from, to) async {
          calls++;
          if (calls == 2) {
            throw const FileSystemException('rename failed');
          }
          await from.rename(to.path);
        },
      );
      await expectLater(
        engine.restore(bytes),
        throwsA(isA<FileSystemException>()),
      );
      await harness.handle.open();
      expect(
        (await snapshotFromDatabase(harness.handle.current)).canonicalBytes(),
        before.canonicalBytes(),
      );
      expect(await File('${harness.live.path}$stagingSuffix').exists(), false);
      expect(await File('${harness.live.path}$journalSuffix').exists(), false);
    } finally {
      await harness.dispose();
    }
  });

  test('a full disk during the swap rolls back', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final bytes = await harness.service.build();
      await harness.store.createCustomer(name: 'عميل لاحق');
      final before = await snapshotFromDatabase(harness.handle.current);
      final engine = RestoreEngine(
        target: harness.live,
        openDatabase: (file) async => AppDatabase.file(file),
        closeDatabase: harness.handle.close,
        rename: (from, to) async =>
            throw const FileSystemException('No space left on device'),
      );
      await expectLater(
        engine.restore(bytes),
        throwsA(isA<FileSystemException>()),
      );
      await harness.handle.open();
      expect(
        (await snapshotFromDatabase(harness.handle.current)).canonicalBytes(),
        before.canonicalBytes(),
      );
    } finally {
      await harness.dispose();
    }
  });

  test('a database that fails to open after the swap rolls back', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final bytes = await harness.service.build();
      await harness.store.createCustomer(name: 'عميل لاحق');
      final before = await snapshotFromDatabase(harness.handle.current);
      var opens = 0;
      final engine = RestoreEngine(
        target: harness.live,
        openDatabase: (file) async {
          opens++;
          if (opens == 2) {
            throw StateError('cannot open the replaced database');
          }
          return AppDatabase.file(file);
        },
        closeDatabase: harness.handle.close,
      );
      await expectLater(engine.restore(bytes), throwsA(isA<StateError>()));
      await harness.handle.open();
      expect(
        (await snapshotFromDatabase(harness.handle.current)).canonicalBytes(),
        before.canonicalBytes(),
      );
      expect(await File('${harness.live.path}$oldSuffix').exists(), false);
    } finally {
      await harness.dispose();
    }
  });

  test('an interrupted swap is rolled back on the next start', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final before = await snapshotFromDatabase(harness.handle.current);
      await harness.handle.close();
      // Simulate a crash after the live file was renamed and a half-written
      // staging file was left behind.
      await harness.live.rename('${harness.live.path}$oldSuffix');
      await File(
        '${harness.live.path}$stagingSuffix',
      ).writeAsBytes([1, 2, 3, 4], flush: true);
      await File('${harness.live.path}$journalSuffix').writeAsString(
        jsonEncode({'phase': 'old-moved', 'target': harness.live.path}),
        flush: true,
      );
      expect(await recoverInterruptedRestore(harness.live), true);
      expect(await File('${harness.live.path}$stagingSuffix').exists(), false);
      expect(await File('${harness.live.path}$journalSuffix').exists(), false);
      await harness.handle.open();
      expect(
        (await snapshotFromDatabase(harness.handle.current)).canonicalBytes(),
        before.canonicalBytes(),
      );
    } finally {
      await harness.dispose();
    }
  });

  test('a restored backup keeps future vault dates', () async {
    final harness = await newHarness();
    try {
      final data = copyOf(validBackupData());
      ((data['vault_transactions']! as List)[1]
              as Map<String, Object?>)['transaction_date'] =
          '2031-12-31';
      await harness.service.restore(zipWithContent(data: jsonEncode(data)));
      final rows = await harness.handle.current
          .customSelect(
            "SELECT transaction_date FROM vault_transactions WHERE id=41",
          )
          .getSingle();
      expect(rows.read<String>('transaction_date'), '2031-12-31');
      expect(await harness.handle.current.vaultBalance(), 8000);
    } finally {
      await harness.dispose();
    }
  });

  test('the device backup time survives a restore', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final bytes = await harness.service.build();
      final stamp = DateTime.utc(2026, 12, 1, 10);
      await SettingsStore(harness.handle.current).setLastBackupAt(stamp);
      await harness.service.restore(bytes);
      expect(
        await SettingsStore(harness.handle.current).lastBackupAt(),
        stamp.millisecondsSinceEpoch,
      );
    } finally {
      await harness.dispose();
    }
  });

  test('the seven-day reminder follows the last successful backup', () async {
    final harness = await newHarness();
    try {
      final service = harness.service;
      final settings = SettingsStore(harness.handle.current);
      expect(await service.reminderDue(), false);
      await settings.setBackupReminderEnabled(true);
      expect(await service.reminderDue(), true);
      await settings.setLastBackupAt(
        DateTime.now().toUtc().subtract(const Duration(days: 6)),
      );
      expect(await service.reminderDue(), false);
      await settings.setLastBackupAt(
        DateTime.now().toUtc().subtract(const Duration(days: 8)),
      );
      expect(await service.reminderDue(), true);
      await settings.setBackupReminderEnabled(false);
      expect(await service.reminderDue(), false);
    } finally {
      await harness.dispose();
    }
  });

  test('protection and device settings are not carried in a backup', () async {
    final harness = await newHarness();
    try {
      await seed(harness);
      final settings = SettingsStore(harness.handle.current);
      await settings.setNumberFormat(NumberFormat.arabic);
      await settings.setBackupReminderEnabled(true);
      await settings.setLastBackupAt(DateTime.utc(2026, 12, 2));
      final bytes = await harness.service.build();
      final decoded = decodeBackupBytes(bytes);
      expect(
        (decoded['settings']! as Map<String, Object?>).keys,
        unorderedEquals(['number_format', 'backup_reminder_enabled']),
      );
      final text = jsonEncode(decoded);
      expect(text.contains('last_backup_at'), false);
      expect(text.contains('_normalized'), false);
      expect(text.contains('pin'), false);
    } finally {
      await harness.dispose();
    }
  });
}
