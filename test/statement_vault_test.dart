import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/database/settings_store.dart';
import 'package:electrician/core/database/statement_queries.dart';
import 'package:electrician/core/utils/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late LedgerStore store;
  late StatementQueries reads;
  setUp(() {
    db = AppDatabase.memory();
    store = LedgerStore(db, clock: () => DateTime(2026, 12, 12));
    reads = StatementQueries(db);
  });
  tearDown(() => db.close());

  test(
    'inclusive statement with opening, closing and final kind tie-break',
    () async {
      final customer = await store.createCustomer(name: 'أ');
      await store.createJob(
        customerId: customer,
        title: 'أ',
        date: '2026-12-11',
        fixed: 100,
      );
      await store.createPayment(
        customerId: customer,
        amount: 30,
        date: '2026-12-11',
        method: 'cash',
      );
      final job = await store.createJob(
        customerId: customer,
        title: 'ب',
        date: '2026-12-12',
        fixed: 20,
      );
      final payment = await store.createPayment(
        customerId: customer,
        amount: 50,
        date: '2026-12-12',
        method: 'other',
      );
      expect(job, payment);
      final canceled = await store.createJob(
        customerId: customer,
        title: 'ج',
        date: '2026-12-13',
        fixed: 900,
      );
      await store.setJobCancelled(canceled, true);
      await store.createPayment(
        customerId: customer,
        amount: 11,
        date: '2026-12-13',
        method: 'cash',
      );
      await store.createJob(
        customerId: customer,
        title: 'خارج النطاق',
        date: '2026-12-14',
        fixed: 12,
      );
      final statement = await reads.statementFor(
        customer,
        start: '2026-12-12',
        end: '2026-12-13',
      );
      expect(statement.openingBalance, 70);
      expect(statement.closingBalance, 29);
      expect(statement.lines.map((l) => l.kind), [
        MovementKind.job,
        MovementKind.payment,
        MovementKind.job,
        MovementKind.payment,
      ]);
      expect(statement.lines.map((l) => l.runningBalance), [90, 40, 40, 29]);
      expect(statement.lines[2].cancelled, isTrue);
      expect(
        (await reads.statementFor(
          customer,
          start: '2026-12-12',
          end: '2026-12-13',
          showCancelled: false,
        )).lines.length,
        3,
      );
      await expectLater(
        reads.statementFor(customer, start: '2026-12-14', end: '2026-12-13'),
        throwsFormatException,
      );
    },
  );

  test(
    'cancelled-only/no activity, balanced, due and advance are distinct',
    () async {
      final empty = await store.createCustomer(name: 'أ');
      final cancelled = await store.createCustomer(name: 'ب');
      final paid = await store.createCustomer(name: 'ج');
      final c = await store.createJob(
        customerId: cancelled,
        title: 'ملغى',
        date: '2026-12-12',
        fixed: 2,
      );
      await store.setJobCancelled(c, true);
      expect(
        (await reads.balanceFor(empty)).status,
        BalanceStatus.noFinancialMovements,
      );
      expect(
        (await reads.balanceFor(cancelled)).status,
        BalanceStatus.noFinancialMovements,
      );
      await store.createJob(
        customerId: paid,
        title: 'د',
        date: '2026-12-12',
        fixed: 2,
      );
      expect((await reads.balanceFor(paid)).status, BalanceStatus.due);
      await store.createPayment(
        customerId: paid,
        amount: 2,
        date: '2026-12-12',
        method: 'cash',
      );
      expect((await reads.balanceFor(paid)).status, BalanceStatus.balanced);
      await store.createPayment(
        customerId: paid,
        amount: 1,
        date: '2026-12-12',
        method: 'cash',
      );
      expect((await reads.balanceFor(paid)).status, BalanceStatus.advance);
    },
  );

  test(
    'phone normalization and invalid input do not partially change customer',
    () async {
      final id = await store.createCustomer(
        name: ' إِسم ',
        phone: ' +٢٠ -۱۲, 3 ',
      );
      await expectLater(
        store.updateCustomer(id, name: 'wrong', phone: '--'),
        throwsFormatException,
      );
      final row = await db.customSelect('SELECT * FROM customers').getSingle();
      expect(row.read<String>('name'), ' إِسم ');
      expect(row.read<String>('name_normalized'), 'اسم');
      expect(row.read<String>('phone'), ' +٢٠ -۱۲, 3 ');
      expect(row.read<String>('phone_normalized'), '+20123');
      for (final phone in ['+', '0+2', '(123)', '1\t2', '++123']) {
        expect(() => normalizePhone(phone), throwsFormatException);
      }
      expect(normalizePhone('1' * 100), '1' * 100);
      await store.updateCustomer(id, name: 'مدرسة', phone: null);
      final after = await db
          .customSelect('SELECT * FROM customers')
          .getSingle();
      expect(after.readNullable<String>('phone_normalized'), isNull);
      expect(after.read<String>('name_normalized'), 'مدرسه');
    },
  );

  test(
    'vault type, category, same-day edits, deficit and restored future entry',
    () async {
      final out = await store.createVaultEntry(
        type: 'withdrawal',
        amount: maxAmount,
        date: '2026-12-12',
        category: 'أخرى',
      );
      final cash = await store.createVaultEntry(
        type: 'deposit',
        amount: maxAmount,
        date: '2026-12-12',
        category: 'مخصص',
      );
      expect(await db.vaultBalance(), 0);
      await store.updateVaultEntry(cash, amount: 1, date: '2026-12-12');
      expect(await db.vaultBalance(), 1 - maxAmount);
      await store.deleteVaultEntry(cash);
      expect(await db.vaultBalance(), -maxAmount);
      final category = await db
          .customSelect(
            'SELECT category,category_normalized FROM vault_transactions WHERE id=$out',
          )
          .getSingle();
      expect(category.read<String>('category_normalized'), 'اخري');
      await expectLater(
        store.createVaultEntry(
          type: 'deposit',
          amount: 1,
          date: '2026-12-12',
          category: 'المعيشة',
        ),
        throwsArgumentError,
      );
      await expectLater(
        store.createVaultEntry(
          type: 'withdrawal',
          amount: 1,
          date: '2026-12-13',
        ),
        throwsFormatException,
      );
      await db.customStatement(
        "INSERT INTO vault_transactions(type,amount,transaction_date,created_at,updated_at) VALUES ('deposit',1,'2099-12-12',0,0)",
      );
      expect(await db.vaultBalance(), 1 - maxAmount);
    },
  );

  test(
    'settings defaults and portable keys are typed; no security fields',
    () async {
      final settings = SettingsStore(db);
      expect(await settings.numberFormat(), NumberFormat.latin);
      expect(await settings.backupReminderEnabled(), isFalse);
      expect(await settings.lastBackupAt(), isNull);
      await settings.setNumberFormat(NumberFormat.arabic);
      await settings.setBackupReminderEnabled(true);
      await settings.setLastBackupAt(DateTime.utc(2026, 12, 12));
      expect(await settings.numberFormat(), NumberFormat.arabic);
      expect(await settings.backupReminderEnabled(), isTrue);
      expect(
        await settings.lastBackupAt(),
        DateTime.utc(2026, 12, 12).millisecondsSinceEpoch,
      );
      expect(
        (await db.customSelect('SELECT key FROM settings ORDER BY key').get())
            .map((r) => r.read<String>('key')),
        ['backup_reminder_enabled', 'last_backup_at', 'number_format'],
      );
    },
  );
}
