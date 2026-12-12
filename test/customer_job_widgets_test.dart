import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.memory());
  tearDown(() => db.close());
  Future<void> launch(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWith((_) async => db)],
        child: const ElectricianApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(Key(value));

  testWidgets(
    'customer add validates, search normalizes, edit and confirmed delete persist',
    (tester) async {
      await tester.runAsync(() async {
        await LedgerStore(db).createCustomer(name: 'عميل آخر');
      });
      await launch(tester);
      await tap(tester, key('open-customers'));
      await tap(tester, key('add-customer'));
      await tap(tester, key('save-customer'));
      expect(find.text('هذا الحقل مطلوب'), findsOneWidget);
      await tester.enterText(key('customer-name'), 'أحمد');
      await tester.enterText(key('customer-phone'), '+٢٠-1');
      await tap(tester, key('save-customer'));
      await tester.enterText(key('customer-search'), '201');
      await tester.pumpAndSettle();
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.text('عميل آخر'), findsNothing);
      await tap(tester, find.text('أحمد'));
      await tap(tester, find.text('تعديل العميل'));
      await tester.enterText(key('customer-name'), 'أحمد جديد');
      await tap(tester, key('save-customer'));
      expect(find.text('أحمد جديد'), findsOneWidget);
      await tap(tester, find.text('حذف العميل'));
      expect(find.textContaining('أعماله وخاماته وتحصيلاته'), findsOneWidget);
      await tap(tester, find.text('رجوع'));
      expect(find.text('أحمد جديد'), findsOneWidget);
      await tap(tester, find.text('حذف العميل'));
      await tap(tester, find.text('حذف نهائي'));
      expect(find.text('أحمد جديد'), findsNothing);
      final data = await tester.runAsync(() => AppRepository(db).customers(''));
      expect(data!.single.name, 'عميل آخر');
    },
  );

  testWidgets(
    'job form renders validation, saves Arab decimal, and toggles cancellation',
    (tester) async {
      await tester.runAsync(() async {
        await LedgerStore(db).createCustomer(name: 'عميل التجربة');
      });
      await launch(tester);
      await tap(tester, key('open-jobs'));
      await tap(tester, key('new-job'));
      await tap(tester, find.text('العميل *'));
      await tap(tester, find.text('عميل التجربة').last);
      await tester.enterText(key('job-title'), 'تركيب');
      await tester.enterText(key('job-amount'), '0');
      await tap(tester, key('save-job'));
      expect(find.text('يجب أن يكون إجمالي العمل أكبر من صفر'), findsOneWidget);
      await tester.enterText(key('job-amount'), '١٢٫٥٠');
      await tap(tester, key('save-job'));
      await tap(tester, find.text('تركيب'));
      expect(find.text('12.50 ج.م.'), findsWidgets);
      await tap(tester, find.text('إلغاء العمل'));
      await tap(tester, find.text('تأكيد إلغاء العمل'));
      await tester.fling(
        find.byType(ListView).last,
        const Offset(0, 700),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('الحالة: ملغى'), findsOneWidget);
      await tap(tester, find.text('إعادة تفعيل العمل'));
      await tap(tester, find.text('إعادة التفعيل'));
      await tester.fling(
        find.byType(ListView).last,
        const Offset(0, 700),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.text('الحالة: نشط'), findsOneWidget);
    },
  );

  testWidgets(
    'both job conversions save atomically with inline materials and destructive confirmation',
    (tester) async {
      final int? id = await tester.runAsync(() async {
        final store = LedgerStore(db);
        final customer = await store.createCustomer(name: 'عميل التحويل');
        return store.createJob(
          customerId: customer,
          title: 'تجربة التحويل',
          date: '2026-12-12',
          fixed: 100,
        );
      });
      await launch(tester);
      await tap(tester, key('open-jobs'));
      await tap(tester, find.text('تجربة التحويل'));
      await tap(tester, find.text('تحويل إلى عمل تفصيلي'));
      await tester.enterText(key('job-amount'), '0');
      await tap(tester, find.text('إضافة خامة لهذا العمل'));
      await tap(tester, find.byTooltip('إزالة الصف قبل الحفظ'));
      expect(find.text('اسم الخامة'), findsNothing);
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('إضافة خامة لهذا العمل'));
      Future<void> enter(String label, String value) async {
        final finder = find.widgetWithText(TextFormField, label);
        await tester.ensureVisible(finder);
        await tester.enterText(finder, value);
        await tester.pump();
      }

      await enter('اسم الخامة', 'سلك');
      await enter('الوحدة', 'متر');
      await enter('الكمية', '١٫٥');
      await enter('سعر الوحدة (ج.م.)', '٢');
      await tap(tester, key('save-job'));
      expect(find.text('إجمالي العمل'), findsOneWidget);
      expect(find.text('3.00 ج.م.'), findsOneWidget);
      await tap(tester, find.text('تحويل إلى سعر ثابت'));
      await tester.enterText(key('job-amount'), '5');
      await tap(tester, key('save-job'));
      expect(find.text('تحويل وحذف الخامات'), findsOneWidget);
      await tap(tester, find.text('رجوع'));
      expect(find.text('تغيير نوع العمل'), findsOneWidget);
      final original = await tester.runAsync(() => AppRepository(db).job(id!));
      expect(original!.fixed, isFalse);
      await tap(tester, key('save-job'));
      await tap(tester, find.text('تحويل وحذف الخامات'));
      expect(find.text('5.00 ج.م.'), findsOneWidget);
      final changed = await tester.runAsync(() => AppRepository(db).job(id!));
      expect(changed!.fixed, isTrue);
      final count = await tester.runAsync(
        () => db.customSelect('SELECT COUNT(*) n FROM materials').getSingle(),
      );
      expect(count!.read<int>('n'), 0);
    },
  );
}
