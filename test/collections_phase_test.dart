import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/core/database/collections_repository.dart';
import 'package:electrician/core/utils/money.dart';
import 'package:electrician/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late AppRepository appRepo;
  late CollectionsRepository repo;
  late int customer;
  const day = '2026-12-12';
  final wire = (name: 'سلك', unit: 'متر', quantityMilli: 1500, unitPrice: 101);
  setUp(() async {
    db = AppDatabase.memory();
    appRepo = AppRepository(db);
    repo = CollectionsRepository(appRepo);
    customer = await appRepo.ledger.createCustomer(
      name: 'عميل التحصيل',
      phone: '20123',
    );
  });
  tearDown(() => db.close());

  test(
    'balance identity and statement reconcile after each mixed mutation',
    () async {
      final store = appRepo.ledger;
      Future<void> check(int jobs, int payments) async {
        final expected = jobs - payments;
        expect((await repo.statements.balanceFor(customer)).balance, expected);
        final entire = await repo.statements.statementFor(
          customer,
          start: '0001-01-01',
          end: '9999-12-31',
        );
        expect(entire.openingBalance, 0);
        expect(entire.closingBalance, expected);
        expect(
          entire.lines.fold(
            0,
            (net, row) =>
                net +
                (row.cancelled
                    ? 0
                    : row.kind.name == 'job'
                    ? row.amount
                    : -row.amount),
          ),
          expected,
        );
        final summary = await db.balances();
        expect(summary.receivables, expected > 0 ? expected : 0);
        expect(summary.advances, expected < 0 ? -expected : 0);
      }

      await check(0, 0);
      final p1 = await repo.create(
        customer: customer,
        amount: 500,
        date: '2099-12-12',
        method: PaymentMethod.bankTransfer,
      );
      await check(0, 500);
      final j1 = await store.createJob(
        customerId: customer,
        title: 'مفصل',
        date: day,
        labor: 200,
        materials: [wire],
      );
      await check(352, 500);
      final j2 = await store.createJob(
        customerId: customer,
        title: 'ثابت',
        date: day,
        fixed: 400,
      );
      await check(752, 500);
      final p2 = await repo.create(
        customer: customer,
        amount: 252,
        date: day,
        method: PaymentMethod.wallet,
      );
      await check(752, 752);
      await store.setJobCancelled(j1, true);
      await check(400, 752);
      await repo.update(
        p1,
        amount: 100,
        date: '2099-12-12',
        method: PaymentMethod.other,
      );
      await check(400, 352);
      await store.convertJob(j2, labor: 0, materials: [wire]);
      await check(152, 352);
      await store.convertJob(j1, fixed: 700);
      await check(152, 352);
      await store.setJobCancelled(j1, false);
      await check(852, 352);
      await repo.delete(p2);
      await check(852, 100);
      await store.deleteJob(j2);
      await check(700, 100);
      expect(await db.vaultBalance(), 0);
      expect((await repo.list(customer)).single.customerId, customer);
    },
  );

  test(
    'money boundary, invalid edit rollback and tech overflow reported without partial totals',
    () async {
      final max = await repo.create(
        customer: customer,
        amount: maxAmount,
        date: day,
        method: PaymentMethod.cash,
      );
      final p2 = await repo.create(
        customer: customer,
        amount: maxAmount,
        date: day,
        method: PaymentMethod.other,
      );
      expect(
        (await repo.statements.balanceFor(customer)).balance,
        -2 * maxAmount,
      );
      await expectLater(
        repo.update(
          max,
          amount: maxAmount + 1,
          date: day,
          method: PaymentMethod.cash,
        ),
        throwsA(same(amountLimit)),
      );
      await expectLater(
        repo.update(
          max,
          amount: 5,
          date: '2026-02-30',
          method: PaymentMethod.cash,
        ),
        throwsFormatException,
      );
      expect((await repo.get(max)).amount, maxAmount);
      await db.customStatement('DROP VIEW customer_payment_totals');
      await db.customStatement(
        '''CREATE VIEW customer_payment_totals AS SELECT customer_id,SUM(amount) AS total,COUNT(*) AS movement_count FROM (
      SELECT customer_id,9223372036854775807 amount FROM payments WHERE id=$max UNION ALL SELECT customer_id,amount FROM payments WHERE id=$p2
    ) GROUP BY customer_id''',
      );
      await expectLater(
        repo.statements.balanceFor(customer),
        throwsA(same(overflow)),
      );
      await expectLater(db.balances(), throwsA(same(overflow)));
      await expectLater(
        repo.update(max, amount: 123, date: day, method: PaymentMethod.wallet),
        throwsA(same(overflow)),
      );
      expect((await repo.get(max)).amount, maxAmount);
      expect((await repo.get(max)).method, PaymentMethod.cash);
    },
  );

  testWidgets(
    'collection validation, customer remains locked on edit and delete confirms',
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

      await tap(key('open-payments'));
      await tap(key('add-payment'));
      await tap(key('payment-customer'));
      await tap(find.text('عميل التحصيل').last);
      await tester.enterText(key('payment-amount'), '0');
      await tap(key('save-payment'));
      expect(find.text('يجب أن يكون مبلغ التحصيل أكبر من صفر'), findsOneWidget);
      await tester.enterText(key('payment-amount'), '١٢٫٣٤');
      await tester.enterText(key('payment-date'), '2099-12-12');
      await tap(key('save-payment'));
      expect(find.text('12.34 ج.م.'), findsOneWidget);
      await tap(find.text('عميل التحصيل'));
      expect(key('payment-customer'), findsNothing);
      await tester.enterText(key('payment-amount'), '20,00');
      await tap(key('save-payment'));
      expect(find.text('20.00 ج.م.'), findsOneWidget);
      await tap(find.text('عميل التحصيل'));
      await tap(find.text('حذف التحصيل'));
      await tap(find.text('رجوع'));
      expect(find.text('تعديل التحصيل'), findsOneWidget);
      await tap(find.text('حذف التحصيل'));
      await tap(find.text('حذف نهائي'));
      expect(find.text('لا توجد تحصيلات.'), findsOneWidget);
    },
  );

  testWidgets(
    'summary splits due and credit; statement shows inclusive range and cancelled reference',
    (tester) async {
      await tester.runAsync(() async {
        final store = appRepo.ledger;
        await store.createJob(
          customerId: customer,
          title: 'أعمال اليوم',
          date: day,
          fixed: 1500,
        );
        final cancelled = await store.createJob(
          customerId: customer,
          title: 'سطر مرجعي',
          date: day,
          fixed: 999,
        );
        await store.setJobCancelled(cancelled, true);
        await repo.create(
          customer: customer,
          amount: 500,
          date: day,
          method: PaymentMethod.cash,
        );
        final credit = await store.createCustomer(name: 'عميل مقدم');
        await repo.create(
          customer: credit,
          amount: 300,
          date: day,
          method: PaymentMethod.wallet,
        );
      });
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

      expect(tester.widget<Text>(key('summary-due')).data, '10.00 ج.م.');
      expect(tester.widget<Text>(key('summary-advance')).data, '3.00 ج.م.');
      await tap(key('open-customers'));
      await tap(find.text('عميل التحصيل'));
      expect(find.text('عليه مبلغ: 10.00 ج.م.'), findsOneWidget);
      await tap(find.text('كشف حساب العميل'));
      await tester.enterText(key('statement-start'), day);
      await tester.enterText(key('statement-end'), day);
      await tap(find.text('عرض الكشف'));
      expect(find.text('الفترة: من $day إلى $day'), findsOneWidget);
      final scroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.scrollUntilVisible(
        find.text('عمل ملغى: سطر مرجعي'),
        180,
        scrollable: scroll,
      );
      expect(find.text('عمل ملغى: سطر مرجعي'), findsOneWidget);
      await tester.scrollUntilVisible(
        key('closing-balance'),
        180,
        scrollable: scroll,
      );
      expect(tester.widget<Text>(key('closing-balance')).data, '10.00 ج.م.');
    },
  );
}
