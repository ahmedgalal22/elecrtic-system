import 'dart:io';

import 'app_database.dart';

/// Owns the single live database file so it can be closed, replaced and
/// reopened during a restore without leaving a stale connection behind.
class DatabaseHandle {
  DatabaseHandle(this.file);
  final File file;
  AppDatabase? _current;

  bool get isOpen => _current != null;

  AppDatabase get current =>
      _current ?? (throw StateError('Database is not open'));

  Future<AppDatabase> open() async => _current = AppDatabase.file(file);

  Future<void> close() async {
    final database = _current;
    _current = null;
    if (database != null) {
      await database.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').get();
      await database.close();
    }
  }

  Future<AppDatabase> reopen() async {
    await close();
    return open();
  }
}
