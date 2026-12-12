import 'dart:io';

import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/database/statement_queries.dart';
import 'package:electrician/core/utils/money.dart';

/// Identical smoke checks run on the host and on the actual API 23 emulator.
/// The larger host suite covers additional cases individually.
Future<void> exerciseSchema(File file) async {
  const day = '2026-12-12';
  var db = AppDatabase.file(file);
  void expect(Object? actual, Object? expected) {
    if (actual != expected) {
      throw StateError('Schema probe: expected $expected, got $actual');
    }
  }

  Future<void> requireFailure(
    Future<dynamic> Function() operation,
    String description,
  ) async {
    try {
      await operation();
    } on Exception catch (error) {
      if (!error.toString().contains(description)) rethrow;
      return;
    }
    throw StateError('Schema probe: expected failure $description');
  }

  const material = (
    name: 'سلك',
    unit: 'متر',
    quantityMilli: 1500,
    unitPrice: 1,
  );
  late int customer;
  try {
    final store = LedgerStore(db, clock: () => DateTime.utc(2026, 12, 12));
    customer = await store.createCustomer(name: 'إبراهيم', phone: '+٢٠ ١٢٣');
    final job = await store.createJob(
      customerId: customer,
      title: 'عمل',
      date: day,
      labor: 10,
      materials: [material],
    );
    final payment = await store.createPayment(
      customerId: customer,
      amount: 7,
      date: day,
      method: 'cash',
    );
    expect(job, payment);
    final cost =
        (await db.customSelect('SELECT cost FROM material_costs').getSingle())
            .read<int>('cost');
    expect(cost, materialCost(1500, 1));
    expect(cost, 2);
    expect(await db.balances(), (receivables: 5, advances: 0));
    final statement = await StatementQueries(
      db,
    ).statementFor(customer, start: day, end: day);
    expect(statement.lines[0].kind, MovementKind.job);
    expect(statement.lines[0].runningBalance, 12);
    expect(statement.closingBalance, 5);
    await requireFailure(
      () => db.customStatement(
        "UPDATE jobs SET calculation_type='fixed', labor_amount=NULL, fixed_amount=1 WHERE id=$job",
      ),
      'Fixed job cannot have materials',
    );
    await requireFailure(
      () => db.customStatement(
        "UPDATE payments SET amount=1.5 WHERE id=$payment",
      ),
      'CHECK constraint failed',
    );
    await requireFailure(
      () => db.customStatement(
        "INSERT INTO payments(customer_id,amount,payment_date,payment_method,created_at,updated_at) VALUES (999,1,'$day','cash',1,1)",
      ),
      'FOREIGN KEY constraint failed',
    );
    await store.convertJob(job, fixed: 9);
    expect(await db.jobTotal(job), 9);
    expect(await db.balances(), (receivables: 2, advances: 0));
    await requireFailure(
      () => db
          .customSelect(
            'SELECT SUM(x) s FROM (SELECT 9223372036854775807 x UNION ALL SELECT 1)',
          )
          .getSingle(),
      'integer overflow',
    );
  } finally {
    await db.close();
  }
  db = AppDatabase.file(file);
  try {
    expect(
      (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
        'user_version',
      ),
      1,
    );
    expect(
      (await db.customSelect('PRAGMA foreign_keys').getSingle()).read<int>(
        'foreign_keys',
      ),
      1,
    );
    expect((await StatementQueries(db).balanceFor(customer)).balance, 2);
  } finally {
    await db.close();
  }
}
