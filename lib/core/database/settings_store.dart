import 'package:drift/drift.dart';

import 'app_database.dart';

enum NumberFormat { latin, arabic }

class SettingsStore {
  SettingsStore(this.db);
  final AppDatabase db;

  Future<String?> _get(String key) async =>
      (await db
              .customSelect(
                'SELECT value FROM settings WHERE key=?',
                variables: [Variable(key)],
              )
              .getSingleOrNull())
          ?.read<String>('value');

  Future<void> _set(String key, String value) => db.customStatement(
    'INSERT INTO settings(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [key, value],
  );

  Future<NumberFormat> numberFormat() async =>
      switch (await _get('number_format')) {
        'latin' || null => NumberFormat.latin,
        'arabic' => NumberFormat.arabic,
        _ => throw const FormatException('Invalid number_format'),
      };
  Future<void> setNumberFormat(NumberFormat value) =>
      _set('number_format', value.name);

  Future<bool> backupReminderEnabled() async =>
      switch (await _get('backup_reminder_enabled')) {
        'true' => true,
        'false' || null => false,
        _ => throw const FormatException('Invalid backup_reminder_enabled'),
      };
  Future<void> setBackupReminderEnabled(bool value) =>
      _set('backup_reminder_enabled', value.toString());

  Future<int?> lastBackupAt() async {
    final value = await _get('last_backup_at');
    return value == null ? null : int.parse(value);
  }

  Future<void> setLastBackupAt(DateTime time) =>
      _set('last_backup_at', time.toUtc().millisecondsSinceEpoch.toString());
}
