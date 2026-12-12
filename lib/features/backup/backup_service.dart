import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_handle.dart';
import '../../core/database/settings_store.dart';
import 'backup_codec.dart';
import 'backup_snapshot.dart';
import 'backup_validator.dart';
import 'restore_service.dart';

const backupReminderAfter = Duration(days: 7);

class BackupService {
  BackupService(this.handle);
  final DatabaseHandle handle;

  SettingsStore get _settings => SettingsStore(handle.current);

  /// Builds the ZIP, then proves the produced bytes decode back to exactly the
  /// same portable content before anything is written elsewhere.
  Future<Uint8List> build() async {
    final snapshot = await snapshotFromDatabase(handle.current);
    final bytes = await encodeBackup(snapshot.toJson(), DateTime.now());
    final decoded = parseBackupData(decodeBackupBytes(bytes));
    _requireSameContent(decoded, snapshot);
    return bytes;
  }

  /// Writes a verified copy, hands it to the Android document picker, and only
  /// then records the backup time (§20.8).
  Future<String?> save() async {
    final bytes = await build();
    final directory = Directory(
      '${(await getTemporaryDirectory()).path}/electrician_backup',
    );
    await directory.create(recursive: true);
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
      RegExp('[:.]'),
      '-',
    );
    final file = File('${directory.path}/electrician-backup-$stamp.zip');
    try {
      await file.writeAsBytes(bytes, flush: true);
      final onDisk = await file.readAsBytes();
      if (!_sameBytes(onDisk, bytes)) {
        throw const BackupException('تعذّر التحقق من ملف النسخة بعد كتابته.');
      }
      parseBackupData(decodeBackupBytes(onDisk));
      final result = await FilePicker.saveFile(
        fileName: 'electrician-backup-$stamp.zip',
        bytes: bytes,
        mimeType: 'application/zip',
      );
      if (result == null) return null;
      await _settings.setLastBackupAt(DateTime.now());
      return result.toString();
    } finally {
      if (await file.exists()) {
        try {
          await file.delete();
        } on FileSystemException {
          // The temporary copy is pruned on the next export.
        }
      }
    }
  }

  Future<DateTime?> lastBackupAt() async {
    final value = await _settings.lastBackupAt();
    return value == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  }

  Future<bool> reminderDue({DateTime? now}) async {
    if (!await _settings.backupReminderEnabled()) return false;
    final last = await lastBackupAt();
    if (last == null) return true;
    return (now ?? DateTime.now()).toUtc().difference(last) >
        backupReminderAfter;
  }

  /// Restores from verified bytes. The live file is reopened whatever happens,
  /// and the device's own last backup time is kept because it is local data.
  Future<BackupSnapshot> restore(Uint8List bytes) async {
    final previous = await _settings.lastBackupAt();
    final engine = RestoreEngine(
      target: handle.file,
      openDatabase: (file) async => AppDatabase.file(file),
      closeDatabase: handle.close,
    );
    try {
      return await engine.restore(bytes);
    } finally {
      if (!handle.isOpen) {
        await handle.open();
        if (previous != null) {
          await SettingsStore(
            handle.current,
          ).setLastBackupAt(DateTime.fromMillisecondsSinceEpoch(previous));
        }
      }
    }
  }
}

void _requireSameContent(BackupSnapshot a, BackupSnapshot b) {
  if (!_sameBytes(a.canonicalBytes(), b.canonicalBytes())) {
    throw const BackupException('محتوى النسخة لا يطابق بيانات التطبيق.');
  }
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
