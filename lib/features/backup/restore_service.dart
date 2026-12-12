import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../core/database/app_database.dart';
import '../../core/utils/money.dart';
import 'backup_codec.dart';
import 'backup_snapshot.dart';
import 'backup_validator.dart';

const stagingSuffix = '.restore-staging';
const oldSuffix = '.restore-old';
const journalSuffix = '.restore-journal';

const restoreMismatch = BackupException(
  'محتوى القاعدة بعد الاستعادة لا يطابق النسخة الاحتياطية؛ أُعيدت قاعدة البيانات السابقة.',
);
const restoreDatabaseInvalid = BackupException(
  'قاعدة البيانات الناتجة عن الاستعادة لم تجتز الفحص؛ أُعيدت قاعدة البيانات السابقة.',
);

Future<BackupSnapshot> prepareRestore(Uint8List bytes) =>
    Isolate.run(() => parseBackupData(decodeBackupBytes(bytes)));

/// Staging build, full verification, then the recoverable file swap of §20.12.
class RestoreEngine {
  RestoreEngine({
    required this.target,
    required this.openDatabase,
    required this.closeDatabase,
    Future<void> Function(File from, File to)? rename,
    Future<void> Function(File file)? sync,
  }) : rename = rename ?? _renameFile,
       sync = sync ?? _syncFile;

  final File target;
  final Future<AppDatabase> Function(File file) openDatabase;
  final Future<void> Function() closeDatabase;
  final Future<void> Function(File from, File to) rename;
  final Future<void> Function(File file) sync;

  File get _staging => File('${target.path}$stagingSuffix');
  File get _old => File('${target.path}$oldSuffix');
  File get _journal => File('${target.path}$journalSuffix');

  Future<BackupSnapshot> restore(Uint8List bytes) async {
    final snapshot = await prepareRestore(bytes);
    await _deleteWithSidecars(_staging);
    try {
      final staging = await openDatabase(_staging);
      try {
        await insertSnapshot(staging, snapshot);
        await verifyDatabase(staging, snapshot);
      } finally {
        await staging.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').get();
        await staging.close();
      }
      await _swap(snapshot);
    } catch (_) {
      await _deleteWithSidecars(_staging);
      rethrow;
    }
    return snapshot;
  }

  Future<void> _swap(BackupSnapshot snapshot) async {
    await _deleteWithSidecars(_old);
    // Steps 1-8: every read and write is stopped and every connection closed by
    // the caller's closeDatabase, which checkpoints the WAL first.
    await closeDatabase();
    // Step 10: the checkpoint left nothing to replay, so the sidecars of the
    // file that is about to be replaced are removed before any rename. Leaving
    // them would attach the old WAL to the restored database.
    await _deleteSidecars(target);
    await _writeJournal('start');
    try {
      if (await target.exists()) {
        await rename(target, _old);
      }
      await _writeJournal('old-moved');
      await rename(_staging, target);
      await sync(target);
      await _writeJournal('new-moved');
      final reopened = await openDatabase(target);
      try {
        await verifyDatabase(reopened, snapshot);
      } finally {
        await reopened.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').get();
        await reopened.close();
      }
      await _deleteWithSidecars(_old);
      await _deleteSidecars(_staging);
      if (await _journal.exists()) await _journal.delete();
    } catch (_) {
      await _rollback();
      rethrow;
    }
  }

  Future<void> _writeJournal(String phase) async {
    final payload = jsonEncode({
      'phase': phase,
      'target': target.path,
      'staging': _staging.path,
      'old': _old.path,
    });
    final handle = await _journal.open(mode: FileMode.write);
    try {
      await handle.writeString(payload);
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  Future<void> _rollback() async {
    if (await _old.exists()) {
      await _deleteWithSidecars(target);
      await rename(_old, target);
    }
    await _deleteWithSidecars(_staging);
    if (await _journal.exists()) await _journal.delete();
  }

  static Future<void> _renameFile(File from, File to) async {
    await from.rename(to.path);
  }

  static Future<void> _syncFile(File file) async {
    // Best effort, as §20.12 allows: flush the swapped file itself.
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.flush();
    } finally {
      await handle.close();
    }
  }
}

Future<void> deleteWithSidecars(File file) => _deleteWithSidecars(file);

Future<void> _deleteSidecars(File file) async {
  for (final candidate in [
    File('${file.path}-wal'),
    File('${file.path}-shm'),
  ]) {
    if (await candidate.exists()) {
      try {
        await candidate.delete();
      } on FileSystemException {
        // Retried by the next restore.
      }
    }
  }
}

Future<void> _deleteWithSidecars(File file) async {
  await _deleteSidecars(file);
  if (await file.exists()) {
    try {
      await file.delete();
    } on FileSystemException {
      // Nothing else to do; the next restore attempt retries.
    }
  }
}

/// Runs before the database is opened. A journal means a restore was cut short,
/// so the previous database is put back and the staging file discarded.
Future<bool> recoverInterruptedRestore(File target) async {
  final journal = File('${target.path}$journalSuffix');
  final staging = File('${target.path}$stagingSuffix');
  final old = File('${target.path}$oldSuffix');
  var recovered = false;
  if (await journal.exists()) {
    if (await old.exists()) {
      await _deleteWithSidecars(target);
      await old.rename(target.path);
    }
    recovered = true;
  }
  await _deleteWithSidecars(staging);
  if (await journal.exists()) await journal.delete();
  return recovered;
}

/// §20.11 steps 17-22 plus the canonical content comparison that proves the
/// restored database holds exactly the backup's portable content.
Future<void> verifyDatabase(AppDatabase db, BackupSnapshot snapshot) async {
  final integrity = await db.customSelect('PRAGMA integrity_check').get();
  if (integrity.length != 1 ||
      integrity.single.read<String>('integrity_check') != 'ok') {
    throw restoreDatabaseInvalid;
  }
  if ((await db.customSelect('PRAGMA foreign_key_check').get()).isNotEmpty) {
    throw restoreDatabaseInvalid;
  }
  final counts = await db.customSelect(
    '''SELECT (SELECT COUNT(*) FROM customers) AS c,
        (SELECT COUNT(*) FROM jobs) AS j,
        (SELECT COUNT(*) FROM materials) AS m,
        (SELECT COUNT(*) FROM payments) AS p,
        (SELECT COUNT(*) FROM vault_transactions) AS v''',
  ).getSingle();
  if (counts.read<int>('c') != snapshot.customers.length ||
      counts.read<int>('j') != snapshot.jobs.length ||
      counts.read<int>('m') != snapshot.materials.length ||
      counts.read<int>('p') != snapshot.payments.length ||
      counts.read<int>('v') != snapshot.vault.length) {
    throw restoreMismatch;
  }
  final costs = <int, List<int>>{};
  for (final material in snapshot.materials) {
    (costs[material.jobId] ??= []).add(
      materialCost(material.quantityMilli, material.unitPrice),
    );
  }
  final totals = await db.customSelect('SELECT id,total FROM job_totals').get();
  final expected = <int, int>{
    for (final job in snapshot.jobs)
      job.id: job.fixed
          ? job.fixedAmount!
          : detailedJobTotal(job.laborAmount!, costs[job.id] ?? const []),
  };
  for (final row in totals) {
    final id = row.read<int>('id');
    if (row.readNullable<int>('total') != expected[id]) throw restoreMismatch;
  }
  if ((await db
              .customSelect(
                'SELECT COUNT(*) AS n FROM active_customer_jobs WHERE invalid_count<>0',
              )
              .getSingle())
          .read<int>('n') !=
      0) {
    throw restoreDatabaseInvalid;
  }
  final stored = await snapshotFromDatabase(db);
  if (!_sameBytes(stored.canonicalBytes(), snapshot.canonicalBytes())) {
    throw restoreMismatch;
  }
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
