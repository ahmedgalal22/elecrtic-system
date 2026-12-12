import 'package:drift/drift.dart' show Variable;
import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/utils/money.dart';
import 'package:flutter_test/flutter_test.dart';

const date = '2026-12-15';
MaterialDraft item(int cost) =>
    (name: 'سلك', unit: 'متر', quantityMilli: 1000, unitPrice: cost);
Matcher moneyError(String code) =>
    throwsA(isA<MoneyException>().having((e) => e.code, 'code', code));

void main() {
  late AppDatabase db;
  late LedgerStore store;
  late int customer;
  setUp(() async {
    db = AppDatabase.memory();
    store = LedgerStore(db, clock: () => DateTime.utc(2026, 12, 12));
    customer = await store.createCustomer(name: 'أحمد');
  });
  tearDown(() => db.close());

  test(
    'six specified baseline tables, nine indexes and enforced FK on independently opened databases',
    () async {
      final rows = await db
          .customSelect(
            "SELECT name,sql FROM sqlite_master WHERE type='table' ORDER BY name",
          )
          .get();
      expect(rows.map((r) => r.read<String>('name')), [
        'customers',
        'jobs',
        'materials',
        'payments',
        'settings',
        'vault_transactions',
      ]);
      expect(
        rows.map((r) => r.read<String>('sql')).join(' '),
        isNot(contains('AUTOINCREMENT')),
      );
      expect(
        (await db
                .customSelect(
                  "SELECT COUNT(*) n FROM sqlite_master WHERE type='index' AND name LIKE 'idx_%'",
                )
                .getSingle())
            .read<int>('n'),
        9,
      );
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        1,
      );
      final second = AppDatabase.memory();
      try {
        for (final c in [db, second]) {
          expect(
            (await c.customSelect('PRAGMA foreign_keys').getSingle()).read<int>(
              'foreign_keys',
            ),
            1,
          );
          await expectLater(
            c.customStatement(
              "INSERT INTO payments(customer_id,amount,payment_date,payment_method,created_at,updated_at) VALUES (99,1,'$date','cash',1,1)",
            ),
            throwsA(isA<Exception>()),
          );
        }
      } finally {
        await second.close();
      }
    },
  );

  test(
    'SQLite amount, timestamp, trimmed name, method, and date format constraints',
    () async {
      Future<void> reject(String sql) =>
          expectLater(db.customStatement(sql), throwsA(isA<Exception>()));
      await reject("UPDATE customers SET name=' ' WHERE id=$customer");
      await reject("UPDATE customers SET updated_at=4.2 WHERE id=$customer");
      await reject("UPDATE customers SET phone='123' WHERE id=$customer");
      final pay = await store.createPayment(
        customerId: customer,
        amount: maxAmount,
        date: date,
        method: 'cash',
      );
      for (final amount in [
        '0',
        '-1',
        '${maxAmount + 1}',
        '1.25',
        "'not-integer'",
      ]) {
        await reject('UPDATE payments SET amount=$amount WHERE id=$pay');
      }
      await reject(
        "UPDATE payments SET payment_date='2026-2-02' WHERE id=$pay",
      );
      await reject("UPDATE payments SET payment_method='card' WHERE id=$pay");
      await expectLater(
        store.updatePayment(pay, amount: 1, date: '2026-02-30', method: 'cash'),
        throwsFormatException,
      );
      final fixed = await store.createJob(
        customerId: customer,
        title: 'ثابت',
        date: date,
        fixed: maxAmount,
      );
      for (final fragment in [
        'fixed_amount=NULL',
        'fixed_amount=0',
        'fixed_amount=${maxAmount + 1}',
        'labor_amount=0',
        "status='unknown'",
        "calculation_type='unknown'",
      ]) {
        await reject('UPDATE jobs SET $fragment WHERE id=$fixed');
      }
      final detailed = await store.createJob(
        customerId: customer,
        title: 'تفصيلي',
        date: date,
        labor: maxAmount,
      );
      for (final fragment in [
        'labor_amount=NULL',
        'labor_amount=-1',
        'labor_amount=${maxAmount + 1}',
        'fixed_amount=1',
      ]) {
        await reject('UPDATE jobs SET $fragment WHERE id=$detailed');
      }
    },
  );

  test(
    'foreign restrictions, immutable customer and vault kind, fixed material triggers',
    () async {
      final second = await store.createCustomer(name: 'أحمد');
      final fixed = await store.createJob(
        customerId: customer,
        title: 'ثابت',
        date: date,
        fixed: 100,
      );
      final detailed = await store.createJob(
        customerId: customer,
        title: 'تفصيلي',
        date: date,
        labor: 10,
      );
      final material = await store.addMaterial(detailed, item(1));
      final payment = await store.createPayment(
        customerId: customer,
        amount: 5,
        date: date,
        method: 'wallet',
      );
      Future<void> reject(String sql) =>
          expectLater(db.customStatement(sql), throwsA(isA<Exception>()));
      await reject(
        "INSERT INTO materials(job_id,name,name_normalized,quantity_milli,unit,unit_price,created_at,updated_at) VALUES ($fixed,'a','a',1000,'m',1,0,0)",
      );
      await reject('UPDATE materials SET job_id=$fixed WHERE id=$material');
      await reject(
        "UPDATE jobs SET calculation_type='fixed',fixed_amount=7,labor_amount=NULL WHERE id=$detailed",
      );
      await reject('UPDATE jobs SET customer_id=$second WHERE id=$fixed');
      await reject('UPDATE payments SET customer_id=$second WHERE id=$payment');
      await reject('DELETE FROM customers WHERE id=$customer');
      await reject('DELETE FROM jobs WHERE id=$detailed');
      await db.customStatement(
        "INSERT INTO vault_transactions(type,amount,transaction_date,created_at,updated_at) VALUES ('withdrawal',42,'2099-01-01',1,1)",
      );
      await reject("UPDATE vault_transactions SET type='deposit'");
      await db.customStatement(
        "UPDATE vault_transactions SET type='withdrawal', notes='مسموح'",
      );
      expect(await db.vaultBalance(), -42);
      await store.convertJob(detailed, fixed: 80);
      expect(await db.jobTotal(detailed), 80);
      await store.convertJob(detailed, labor: 0, materials: [item(15)]);
      expect(await db.jobTotal(detailed), 15);
      await store.deleteCustomer(customer);
      for (final table in ['jobs', 'payments', 'materials', 'customers']) {
        expect(
          (await db.customSelect('SELECT COUNT(*) n FROM $table').getSingle())
              .read<int>('n'),
          table == 'customers' ? 1 : 0,
        );
      }
      expect(await db.vaultBalance(), -42);
    },
  );

  test(
    'mutations preserve zero/ceiling invariants and roll back after temporary child deletion',
    () async {
      await expectLater(
        store.createJob(customerId: customer, title: '0', date: date, labor: 0),
        moneyError('zero_job'),
      );
      await expectLater(
        store.createJob(
          customerId: customer,
          title: 'سقف',
          date: date,
          labor: maxAmount,
          materials: [item(1)],
        ),
        moneyError('job_limit'),
      );
      final id = await store.createJob(
        customerId: customer,
        title: 'أ',
        date: date,
        labor: 0,
        materials: [item(maxAmount - 1)],
      );
      final material =
          (await db.customSelect('SELECT id FROM materials').getSingle())
              .read<int>('id');
      await expectLater(store.deleteMaterial(material), moneyError('zero_job'));
      await expectLater(
        store.addMaterial(id, item(2)),
        moneyError('job_limit'),
      );
      await store.updateMaterial(material, item(maxAmount));
      expect(await db.jobTotal(id), maxAmount);
      await db.customStatement(
        "CREATE TRIGGER fail_change BEFORE UPDATE OF calculation_type ON jobs BEGIN SELECT RAISE(ABORT,'test rollback'); END",
      );
      await expectLater(
        store.convertJob(id, fixed: 6),
        throwsA(isA<Exception>()),
      );
      expect(await db.jobTotal(id), maxAmount);
      await db.customStatement('DROP TRIGGER fail_change');
      await store.setJobCancelled(id, true);
      await store.updateMaterial(material, item(99));
      expect(await db.balances(), (receivables: 0, advances: 0));
      await store.changeLabor(id, 1);
      await store.setJobCancelled(id, false);
      expect(await db.balances(), (receivables: 100, advances: 0));
      await store.deleteMaterial(material);
      expect(await db.jobTotal(id), 1);
    },
  );

  test(
    'SQL material view matches Dart, including the over-cap mathematical result',
    () async {
      final job = await store.createJob(
        customerId: customer,
        title: 'أ',
        date: date,
        labor: 1,
      );
      for (final (q, p) in [
        (1, 0),
        (1000, 1),
        (1500, 1),
        (499, 1),
        (500, 1),
        (1000, maxAmount),
        (1001, maxAmount),
        (maxQuantityMilli, maxAmount),
      ]) {
        final math = await db
            .customSelect(
              'SELECT (?1 * ?2 + 500) / 1000 AS cost',
              variables: [Variable(q), Variable(p)],
            )
            .getSingle();
        final cost = math.read<int>('cost');
        expect(cost, rawMaterialCost(q, p));
        Future<void> insert() => db.customStatement(
          "INSERT INTO materials(job_id,name,name_normalized,quantity_milli,unit,unit_price,created_at,updated_at) VALUES (?,'a','a',?,'m',?,0,0)",
          [job, q, p],
        );
        if (cost > maxAmount) {
          expect(() => materialCost(q, p), moneyError('material_limit'));
          await expectLater(insert(), throwsA(isA<Exception>()));
        } else {
          expect(materialCost(q, p), cost);
          await insert();
          final row = await db
              .customSelect(
                'SELECT cost FROM material_costs ORDER BY id DESC LIMIT 1',
              )
              .getSingle();
          expect(row.read<int>('cost'), cost);
        }
      }
    },
  );

  test(
    'jobs and payments aggregate separately; future rows count and cancelled jobs do not',
    () async {
      final advance = await store.createCustomer(name: 'ثاني');
      final debtor = await store.createCustomer(name: 'ثالث');
      await store.createCustomer(name: 'بلا حركات');
      for (final amount in [4000, 2000]) {
        await store.createJob(
          customerId: customer,
          title: 'أ',
          date: date,
          fixed: amount,
        );
      }
      for (final amount in [900, 100]) {
        await store.createPayment(
          customerId: customer,
          amount: amount,
          date: date,
          method: 'cash',
        );
      }
      await store.createPayment(
        customerId: advance,
        amount: 3000,
        date: '2099-01-01',
        method: 'cash',
      );
      final cancelled = await store.createJob(
        customerId: advance,
        title: 'ب',
        date: date,
        fixed: 99,
      );
      await store.setJobCancelled(cancelled, true);
      await store.createJob(
        customerId: debtor,
        title: 'ت',
        date: '2099-01-01',
        fixed: 2000,
      );
      expect(await db.balances(), (receivables: 7000, advances: 3000));
      final row = await db
          .customSelect(
            'SELECT * FROM customer_balances WHERE customer_id=?',
            variables: [Variable(customer)],
          )
          .getSingle();
      expect(row.read<int>('balance'), 5000);
      expect(row.read<int>('active_job_count'), 2);
      expect(row.read<int>('payment_count'), 2);
      expect(await db.vaultBalance(), 0);
      await db.customStatement(
        "INSERT INTO vault_transactions(type,amount,transaction_date,created_at,updated_at) VALUES ('withdrawal',999,'$date',1,1)",
      );
      expect(await db.vaultBalance(), -999);
      expect(await db.balances(), (receivables: 7000, advances: 3000));
    },
  );

  test(
    'cumulative sums exceed the business ceiling but SQLite overflow is surfaced',
    () async {
      for (var i = 0; i < 2; i++) {
        await store.createPayment(
          customerId: customer,
          amount: maxAmount,
          date: date,
          method: 'cash',
        );
      }
      expect(await db.balances(), (receivables: 0, advances: 2 * maxAmount));
      await expectLater(
        db.financial(
          () => db
              .customSelect(
                'SELECT SUM(a) n FROM (SELECT 9223372036854775807 a UNION ALL SELECT 1)',
              )
              .getSingle(),
        ),
        moneyError('overflow'),
      );
    },
  );
}
