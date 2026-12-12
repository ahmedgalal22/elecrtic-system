import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/core/database/collections_repository.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/database/vault_repository.dart';
import 'package:electrician/core/utils/money.dart';
import 'package:electrician/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late AppRepository app;
  late VaultRepository vault;
  const day = '2026-12-12';
  setUp(() => (db, app, vault) = _setup());
  tearDown(() => db.close());

  test('vault and work money remain independent in both directions', () async {
    final ledger = app.ledger;
    final collections = CollectionsRepository(app);
    final customer = await ledger.createCustomer(name: 'عميل');
    final job = await ledger.createJob(
      customerId: customer,
      title: 'عمل',
      date: day,
      labor: 500,
      materials: [
        (name: 'سلك', unit: 'متر', quantityMilli: 1000, unitPrice: 200),
      ],
    );
    final payment = await collections.create(
      customer: customer,
      amount: 300,
      date: day,
      method: PaymentMethod.cash,
    );
    expect(await vault.balance(), 0);
    expect(await vault.movements(), isEmpty);
    final summary = await db.balances();
    final work =
        (await db
                .customSelect(
                  'SELECT work_total,labor_total FROM active_work_report_by_date',
                )
                .getSingle())
            .data;
    final out = await vault.create(
      kind: VaultKind.withdrawal,
      amount: 1200,
      date: day,
      category: 'المعيشة',
    );
    final incoming = await vault.create(
      kind: VaultKind.deposit,
      amount: 20,
      date: day,
      category: 'دخل العمل',
    );
    expect(await vault.balance(), -1180);
    expect(await db.balances(), summary);
    expect(await db.jobTotal(job), 700);
    expect(
      (await db
              .customSelect(
                'SELECT work_total,labor_total FROM active_work_report_by_date',
              )
              .getSingle())
          .data,
      work,
    );
    expect((await collections.get(payment)).amount, 300);
    await collections.update(
      payment,
      amount: 100,
      date: day,
      method: PaymentMethod.wallet,
    );
    await ledger.setJobCancelled(job, true);
    await collections.delete(payment);
    expect(await vault.balance(), -1180);
    expect((await vault.report(allVaultMovements)).movements.length, 2);
    await vault.update(incoming, amount: 50, date: day, category: 'دخل العمل');
    await vault.delete(incoming);
    expect(await vault.balance(), -1200);
    await vault.delete(out);
    expect(await vault.balance(), 0);
  });

  test(
    'category policy exact cases, normalization, dates and amount boundaries',
    () async {
      for (final kind in VaultKind.values) {
        for (final category in kind.categories) {
          await vault.create(
            kind: kind,
            amount: 1,
            date: day,
            category: category,
          );
        }
      }
      for (final (kind, category) in [
        (VaultKind.deposit, 'المعيشة'),
        (VaultKind.withdrawal, 'دَخْل  العَمَل'),
      ]) {
        await expectLater(
          vault.create(kind: kind, amount: 1, date: day, category: category),
          throwsA(isA<VaultCategoryMismatch>()),
        );
      }
      final id = await vault.create(
        kind: VaultKind.deposit,
        amount: maxAmount,
        date: day,
        category: '  إِمدَادُ  مَدرَسَـة  ',
      );
      expect(
        (await db
                .customSelect(
                  'SELECT category_normalized FROM vault_transactions WHERE id=$id',
                )
                .getSingle())
            .read<String>('category_normalized'),
        'امداد مدرسه',
      );
      await vault.update(id, amount: 1, date: day, category: null);
      expect(
        (await db
                .customSelect(
                  'SELECT category,category_normalized FROM vault_transactions WHERE id=$id',
                )
                .getSingle())
            .data,
        {'category': null, 'category_normalized': null},
      );
      await expectLater(
        vault.update(id, amount: maxAmount + 1, date: day),
        throwsA(same(amountLimit)),
      );
      await expectLater(
        vault.update(id, amount: 0, date: day),
        throwsArgumentError,
      );
      await expectLater(
        vault.update(id, amount: 1, date: '2099-12-13'),
        throwsFormatException,
      );
      await expectLater(
        vault.update(id, amount: 1, date: '2026-02-30'),
        throwsFormatException,
      );
      await expectLater(
        db.customStatement(
          "UPDATE vault_transactions SET type='withdrawal' WHERE id=$id",
        ),
        throwsA(isA<Exception>()),
      );
      await db.customStatement(
        "UPDATE vault_transactions SET type='deposit' WHERE id=$id",
      );
      expect((await vault.get(id)).amount, 1);
    },
  );

  test(
    'report date/type/normalized category filters and future restored-date compatibility',
    () async {
      await vault.create(
        kind: VaultKind.deposit,
        amount: 100,
        date: day,
        category: 'أخرى',
      );
      await vault.create(
        kind: VaultKind.deposit,
        amount: 50,
        date: day,
        category: 'اخري',
      );
      await vault.create(kind: VaultKind.withdrawal, amount: 200, date: day);
      await vault.create(
        kind: VaultKind.withdrawal,
        amount: 200,
        date: '2026-12-11',
        category: 'طوارئ',
      );
      await db.customStatement(
        "INSERT INTO vault_transactions(type,amount,transaction_date,created_at,updated_at) VALUES ('deposit',999,'2099-12-12',1,1)",
      );
      expect(await vault.balance(), 749);
      VaultFilter params({
        String? start = day,
        String? end = day,
        VaultKind? kind,
        String? category,
        bool uncategorized = false,
      }) => (
        start: start,
        end: end,
        kind: kind,
        categoryKey: category,
        uncategorized: uncategorized,
      );
      final daily = await vault.report(params());
      expect(daily.balance, -50);
      expect(daily.movements.length, 3);
      expect(daily.groups.length, 2);
      expect(daily.groups.first.category, 'أخرى');
      expect(daily.groups.first.count, 2);
      final category = await vault.report(
        params(category: normalizeArabic('أخرى')),
      );
      expect(category.balance, 150);
      final withdrawals = await vault.report(
        params(kind: VaultKind.withdrawal, uncategorized: true),
      );
      expect(withdrawals.balance, -200);
      expect(withdrawals.movements.length, 1);
      expect(
        (await vault.report(
          params(start: '2099-12-12', end: '2099-12-12'),
        )).balance,
        999,
      );
      await expectLater(
        vault.report(params(start: '2026-12-13')),
        throwsFormatException,
      );
    },
  );

  test(
    'forced vault overflow rejects writes and leaves customer totals independent',
    () async {
      final id = await vault.create(
        kind: VaultKind.deposit,
        amount: 5,
        date: day,
      );
      final second = await vault.create(
        kind: VaultKind.deposit,
        amount: 1,
        date: day,
      );
      await db.customStatement('DROP VIEW vault_type_totals');
      await db.customStatement(
        '''CREATE VIEW vault_type_totals AS SELECT type,SUM(amount) total FROM (
    SELECT type,9223372036854775807 amount FROM vault_transactions WHERE id=$id UNION ALL SELECT type,amount FROM vault_transactions WHERE id=$second) GROUP BY type''',
      );
      await expectLater(vault.balance(), throwsA(same(overflow)));
      await expectLater(
        vault.update(id, amount: 7, date: day),
        throwsA(same(overflow)),
      );
      expect((await vault.get(id)).amount, 5);
      expect(await db.balances(), (receivables: 0, advances: 0));
    },
  );

  testWidgets(
    'withdrawal deficit, future-date rejection, immutable type and confirmed delete',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWith((_) async => db)],
          child: const ElectricianApp(),
        ),
      );
      await tester.pumpAndSettle();
      Finder key(String s) => find.byKey(Key(s));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tester.scrollUntilVisible(
        key('open-vault'),
        170,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(key('open-vault'));
      await tap(key('add-vault-movement'));
      await tap(key('vault-kind'));
      await tap(find.text('سحب').last);
      await tester.enterText(key('vault-amount'), '٥٠٠');
      await tester.enterText(key('vault-date'), '2099-12-12');
      await tap(key('save-vault'));
      expect(
        find.text('لا يجوز تسجيل حركة خزنة بتاريخ مستقبلي'),
        findsOneWidget,
      );
      await tester.enterText(key('vault-date'), day);
      await tap(key('save-vault'));
      expect(find.text('عجز: -500.00 ج.م.'), findsOneWidget);
      await tap(find.text('سحب • بدون تصنيف'));
      expect(key('vault-kind'), findsNothing);
      expect(find.text('سحب • لا يمكن تغييره'), findsOneWidget);
      await tap(find.text('حذف الحركة'));
      await tap(find.text('رجوع'));
      expect(find.text('تعديل حركة الخزنة'), findsOneWidget);
      await tap(find.text('حذف الحركة'));
      await tap(find.text('حذف نهائي'));
      expect(find.text('لا توجد حركات في الخزنة.'), findsOneWidget);
    },
  );

  testWidgets('vault report renders deficit and rejects reversed dates', (
    tester,
  ) async {
    await tester.runAsync(
      () => vault.create(
        kind: VaultKind.withdrawal,
        amount: 150,
        date: day,
        category: 'طوارئ',
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWith((_) async => db)],
        child: const ElectricianApp(),
      ),
    );
    await tester.pumpAndSettle();
    Finder key(String s) => find.byKey(Key(s));
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(
      key('open-vault'),
      170,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(key('open-vault'));
    await tap(find.text('تقرير الخزنة'));
    expect(find.text('كل التواريخ'), findsOneWidget);
    await tester.enterText(key('vault-report-start'), '2026-12-13');
    await tester.enterText(key('vault-report-end'), day);
    await tap(find.text('تطبيق التصفية'));
    expect(find.text('تاريخ البداية بعد تاريخ النهاية'), findsOneWidget);
    final scroll = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.scrollUntilVisible(
      key('vault-report-net'),
      150,
      scrollable: scroll,
    );
    expect(
      tester.widget<Text>(key('vault-report-net')).data,
      'عجز: -1.50 ج.م.',
    );
  });
}

(AppDatabase, AppRepository, VaultRepository) _setup() {
  final db = AppDatabase.memory(), app = AppRepository(db);
  final repo = AppRepository(db);
  // All existing sample transaction dates are on or before the runtime date.
  return (db, app, VaultRepository(repo));
}
