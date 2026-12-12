import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/utils/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('5,100 movements aggregate without multiplication or lost rows', () async {
    final db = AppDatabase.memory();
    try {
      final store = LedgerStore(db);
      final id = await store.createCustomer(name: 'اختبار');
      await db.customStatement(
        '''WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM n WHERE x<2550)
      INSERT INTO jobs(customer_id,title,title_normalized,job_date,calculation_type,status,fixed_amount,created_at,updated_at)
      SELECT ?,'job','job','2026-12-12','fixed','active',100,x,x FROM n''',
        [id],
      );
      await db.customStatement(
        '''WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM n WHERE x<2550)
      INSERT INTO payments(customer_id,amount,payment_date,payment_method,created_at,updated_at)
      SELECT ?,25,'2026-12-12','cash',x,x FROM n''',
        [id],
      );
      expect(await db.balances(), (receivables: 191250, advances: 0));
      final income = await db
          .customSelect('SELECT * FROM payment_report_by_date')
          .getSingle();
      expect(income.read<int>('total'), 63750);
      expect(income.read<int>('movement_count'), 2550);
      final settled = await db
          .customSelect('SELECT * FROM active_work_report_by_date')
          .getSingle();
      expect(settled.read<int>('work_total'), 255000);
      expect(settled.read<int>('labor_total'), 0);
      expect(settled.read<int>('job_count'), 2550);
    } finally {
      await db.close();
    }
  });

  test(
    'materials grouped by normalized name and unit; vault grouped independently',
    () async {
      final db = AppDatabase.memory();
      try {
        final store = LedgerStore(db, clock: () => DateTime(2026, 12, 12));
        final id = await store.createCustomer(name: 'أ');
        final job = await store.createJob(
          customerId: id,
          title: 'أ',
          date: '2026-12-12',
          labor: 20,
          materials: [
            (name: 'سِلْك', unit: 'متر', quantityMilli: 1000, unitPrice: 20),
            (name: 'سلك', unit: 'متر', quantityMilli: 500, unitPrice: 40),
            (name: 'سلك', unit: 'لفة', quantityMilli: 1000, unitPrice: 100),
          ],
        );
        final rows = await db
            .customSelect('SELECT * FROM active_material_report ORDER BY total')
            .get();
        expect(rows.map((r) => r.read<int>('total')), [40, 100]);
        expect(rows.map((r) => r.read<int>('quantity_milli')), [1500, 1000]);
        expect(rows.map((r) => r.read<String>('name_normalized')), [
          'سلك',
          'سلك',
        ]);
        await store.setJobCancelled(job, true);
        expect(
          await db.customSelect('SELECT * FROM active_material_report').get(),
          isEmpty,
        );
        await store.createVaultEntry(
          type: 'deposit',
          amount: maxAmount,
          date: '2026-12-12',
          category: 'أخرى',
        );
        await store.createVaultEntry(
          type: 'deposit',
          amount: 10,
          date: '2026-12-12',
          category: 'اخرى',
        );
        await store.createVaultEntry(
          type: 'withdrawal',
          amount: 3,
          date: '2026-12-12',
        );
        final vault = await db
            .customSelect(
              'SELECT * FROM vault_report_by_date_category ORDER BY type',
            )
            .get();
        expect(vault.map((r) => r.read<int>('total')), [maxAmount + 10, 3]);
        expect(vault.first.read<int>('movement_count'), 2);
        expect(vault.last.readNullable<String>('category_normalized'), isNull);
      } finally {
        await db.close();
      }
    },
  );
}
