import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/core/database/ledger_store.dart';
import 'package:electrician/core/database/materials_repository.dart';
import 'package:electrician/core/utils/money.dart';
import 'package:electrician/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late AppRepository repository;
  late int client;
  setUp(() async {
    db = AppDatabase.memory();
    repository = AppRepository(db);
    client = await repository.ledger.createCustomer(name: 'عميل الخامات');
  });
  tearDown(() => db.close());
  Future<int> job(String date, {int? fixed, int? labor}) =>
      repository.ledger.createJob(
        customerId: client,
        title: 'عمل الخامات',
        date: date,
        fixed: fixed,
        labor: labor,
      );
  MaterialDraft draft(String name, String unit, int q, int price) =>
      (name: name, unit: unit, quantityMilli: q, unitPrice: price);
  final day = '2026-12-12';

  test(
    'report period and representative original spelling by lowest eligible ID',
    () async {
      final m = MaterialsRepository(repository);
      final old = await job('2026-12-11', labor: 50),
          current = await job(day, labor: 100),
          canceled = await job(day, labor: 1);
      await repository.ledger.addMaterial(
        old,
        draft('سِلْك', 'متر', 1000, 100),
      );
      await repository.ledger.addMaterial(
        current,
        draft('سلك', 'متر', 500, 150),
      );
      await repository.ledger.addMaterial(
        current,
        draft('سلك', 'لفة', 900, 200),
      );
      await repository.ledger.addMaterial(
        canceled,
        draft('سلك', 'متر', 1000, 990),
      );
      await repository.ledger.setJobCancelled(canceled, true);
      final all = await m.report();
      final perMeter = all.singleWhere((r) => r.unit == 'متر');
      expect(perMeter, (
        name: 'سِلْك',
        unit: 'متر',
        quantityMilli: 1500,
        cost: 175,
        count: 2,
      ));
      expect(all.singleWhere((r) => r.unit == 'لفة').cost, 180);
      final filtered = await m.report(start: day, end: day);
      expect(filtered.singleWhere((r) => r.unit == 'متر'), (
        name: 'سلك',
        unit: 'متر',
        quantityMilli: 500,
        cost: 75,
        count: 1,
      ));
      expect(await m.report(end: '2026-12-10'), isEmpty);
      await expectLater(
        m.report(start: day, end: '2026-12-11'),
        throwsFormatException,
      );
      await expectLater(m.report(end: '2026-02-30'), throwsFormatException);
    },
  );

  test(
    'boundary rounding, per-material cap, add and replacement remaining job ceiling',
    () async {
      expect(materialCost(maxQuantityMilli, 0), 0);
      expect(materialCost(499, 1), 0);
      expect(materialCost(500, 1), 1);
      expect(materialCost(1000, maxAmount), maxAmount);
      expect(() => materialCost(1001, maxAmount), throwsA(same(materialLimit)));
      expect(() => materialCost(maxQuantityMilli + 1, 1), throwsArgumentError);
      final id = await job(day, labor: 5);
      final row = await repository.ledger.addMaterial(
        id,
        draft('سلك', 'متر', 1000, maxAmount - 5),
      );
      await expectLater(
        repository.ledger.updateMaterial(
          row,
          draft('سلك', 'متر', 1000, maxAmount - 4),
        ),
        throwsA(same(jobLimit)),
      );
      await expectLater(
        repository.ledger.addMaterial(id, draft('سلك', 'متر', 1000, 1)),
        throwsA(same(jobLimit)),
      );
      expect(
        (await MaterialsRepository(repository).material(id, row)).cost,
        maxAmount - 5,
      );
      final fixed = await job(day, fixed: 10);
      await expectLater(
        repository.ledger.addMaterial(fixed, draft('سلك', 'متر', 1000, 1)),
        throwsFormatException,
      );
    },
  );

  testWidgets('standalone materials validate, warn on zero, edit and delete', (
    tester,
  ) async {
    final value = await tester.runAsync(() => job(day, labor: 100));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWith((_) async => db)],
        child: const ElectricianApp(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Finder key(String s) => find.byKey(Key(s));
    await tap(key('open-jobs'));
    await tap(find.text('عمل الخامات'));
    await tap(find.text('خامات العمل'));
    await tap(key('new-material'));
    await tester.enterText(key('material-name'), 'سلك');
    await tester.enterText(key('material-unit'), 'متر');
    await tester.enterText(key('material-quantity'), '2.0001');
    await tester.enterText(key('material-price'), '0');
    await tap(key('save-material'));
    expect(find.text('صيغة الرقم أو دقته غير صحيحة'), findsOneWidget);
    await tester.enterText(key('material-quantity'), '٢٫٥');
    await tap(key('save-material'));
    expect(find.text('سعر الوحدة صفر'), findsOneWidget);
    await tap(find.text('متابعة الحفظ'));
    expect(find.textContaining('التكلفة: 0.00 ج.م.'), findsOneWidget);
    await tap(find.byTooltip('خيارات الخامة'));
    await tap(find.text('تعديل الخامة'));
    await tester.enterText(key('material-price'), '٢,٥٠');
    await tap(key('save-material'));
    expect(find.textContaining('التكلفة: 6.25 ج.م.'), findsOneWidget);
    await tap(find.byTooltip('خيارات الخامة'));
    await tap(find.text('حذف الخامة'));
    await tap(find.text('حذف الخامة'));
    expect(find.text('لا توجد خامات مضافة لهذا العمل.'), findsOneWidget);
    expect(await tester.runAsync(() => db.jobTotal(value!)), 100);
  });

  testWidgets(
    'last material delete is blocked and report rejects reversed dates',
    (tester) async {
      await tester.runAsync(() async {
        await repository.ledger.createJob(
          customerId: client,
          title: 'عمل بلا مصنعية',
          date: day,
          labor: 0,
          materials: [draft('مادة', 'قطعة', 1000, 500)],
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWith((_) async => db)],
          child: const ElectricianApp(),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const Key('open-jobs')));
      await tap(find.text('عمل بلا مصنعية'));
      await tap(find.text('خامات العمل'));
      await tap(find.byTooltip('خيارات الخامة'));
      await tap(find.text('حذف الخامة'));
      await tap(find.text('حذف الخامة'));
      expect(find.text('يجب أن يكون إجمالي العمل أكبر من صفر'), findsOneWidget);
      expect(find.text('مادة'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tap(find.byKey(const Key('open-material-report')));
      expect(find.text('كل التواريخ'), findsOneWidget);
      expect(find.text('مادة (قطعة)'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('materials-start')),
        '2026-12-13',
      );
      await tester.enterText(
        find.byKey(const Key('materials-end')),
        '2026-12-11',
      );
      await tap(find.text('تطبيق الفترة'));
      expect(find.text('تاريخ البداية بعد تاريخ النهاية'), findsOneWidget);
      expect(find.text('كل التواريخ'), findsOneWidget);
    },
  );
}
