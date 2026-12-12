import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../utils/money.dart';
import 'schema_v1.dart';

class AppDatabase extends GeneratedDatabase {
  AppDatabase(super.executor);
  AppDatabase.file(File file)
    : this(
        NativeDatabase.createInBackground(
          file,
          setup: (database) => database.select('PRAGMA journal_mode = WAL'),
        ),
      );
  AppDatabase.memory() : this(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  // Schema SQL is versioned explicitly. All queries use Drift connections and
  // migrations; no second SQLite client or generated shadow schema exists.
  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await transaction(() async {
        for (final statement in schemaV1) {
          await customStatement(statement);
        }
      });
    },
    // V2.2 does not define earlier released schema/backup formats.
    onUpgrade: (_, from, to) async =>
        throw UnsupportedError('Unknown schema migration $from -> $to'),
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
      final enabled = (await customSelect(
        'PRAGMA foreign_keys',
      ).getSingle()).read<int>('foreign_keys');
      if (enabled != 1) throw StateError('SQLite foreign keys are required');
    },
  );

  Future<T> financial<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on Exception catch (e) {
      if (e.toString().contains('integer overflow')) throw overflow;
      rethrow;
    }
  }

  Future<int> jobTotal(int id) async {
    final row = await customSelect(
      'SELECT calculation_type, labor_amount, fixed_amount FROM jobs WHERE id=?',
      variables: [Variable(id)],
    ).getSingle();
    if (row.read<String>('calculation_type') == 'fixed') {
      return validateAmount(row.read<int>('fixed_amount'));
    }
    final materials = await customSelect(
      'SELECT quantity_milli, unit_price FROM materials WHERE job_id=?',
      variables: [Variable(id)],
    ).get();
    return detailedJobTotal(
      row.read<int>('labor_amount'),
      materials.map(
        (row) => materialCost(
          row.read<int>('quantity_milli'),
          row.read<int>('unit_price'),
        ),
      ),
    );
  }

  Future<({int receivables, int advances})> balances() => financial(() async {
    final row = await customSelect(
      '''SELECT
       COALESCE(SUM(CASE WHEN balance > 0 THEN balance ELSE 0 END),0) AS receivables,
       COALESCE(SUM(CASE WHEN balance < 0 THEN -balance ELSE 0 END),0) AS advances,
       COUNT(*) - COUNT(balance) AS invalid_count FROM customer_balances''',
    ).getSingle();
    if (row.read<int>('invalid_count') != 0) {
      throw StateError('Invalid job total');
    }
    return (
      receivables: row.read<int>('receivables'),
      advances: row.read<int>('advances'),
    );
  });

  Future<int> vaultBalance() => financial(() async {
    final rows = await customSelect(
      'SELECT type,total FROM vault_type_totals',
    ).get();
    final totals = {
      for (final row in rows) row.read<String>('type'): row.read<int>('total'),
    };
    return checkedSubtract(totals['deposit'] ?? 0, totals['withdrawal'] ?? 0);
  });
}
