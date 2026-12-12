import 'dart:io';

import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/core/database/materials_repository.dart';
import 'package:electrician/core/database/settings_store.dart';
import 'package:electrician/core/database/statement_queries.dart';
import 'package:electrician/core/database/vault_repository.dart';
import 'package:electrician/features/finance_reports/report_service.dart';
import 'package:electrician/features/pdf/report_document.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'generate every PDF from shared exact screen data and multi-page statement',
    () async {
      final db = AppDatabase.memory();
      final app = AppRepository(db), separate = AppRepository(db);
      final ledger = app.ledger;
      final provider = ReportService(app);
      final out = Platform.environment['PDF_FIXTURES_DIR'];
      const d = '2026-12-12';
      try {
        final id = await ledger.createCustomer(
          name: 'سليم عبد الرحمن',
          phone: '+201020',
          address: 'شارع المحطة',
        );
        final advance = await ledger.createCustomer(name: 'محمود إبراهيم');
        await ledger.createJob(
          customerId: id,
          title:
              'تركيب لوحة ومراجعة الوصلات الكهربائية مع شرح العمل المطلوب في العمارة',
          date: d,
          labor: 12345,
          materials: [
            (
              name: 'سلك نحاسي',
              unit: 'متر',
              quantityMilli: 1500,
              unitPrice: 225,
            ),
          ],
        );
        await ledger.createJob(
          customerId: id,
          title: 'عمل ثابت',
          date: d,
          fixed: 10000,
        );
        final old = await ledger.createJob(
          customerId: id,
          title: 'عمل تم إلغاؤه',
          date: d,
          fixed: 5000,
        );
        await ledger.setJobCancelled(old, true);
        await ledger.createPayment(
          customerId: id,
          amount: 2000,
          date: d,
          method: 'wallet',
        );
        await ledger.createPayment(
          customerId: advance,
          amount: 703,
          date: d,
          method: 'cash',
        );
        final vr = VaultRepository(separate);
        await vr.create(
          kind: VaultKind.deposit,
          amount: 1111,
          date: d,
          category: 'هدايا',
        );
        await vr.create(
          kind: VaultKind.withdrawal,
          amount: 3333,
          date: d,
          category: 'أخرى',
        );
        final docs = <ReportDocument>[];
        for (final kind in WorkReport.values) {
          docs.add(
            await provider.work((
              kind: kind,
              start: d,
              end: d,
            ), NumberFormat.latin),
          );
        }
        final materialRows = await MaterialsRepository(
          app,
        ).report(start: d, end: d);
        docs.add(
          ReportService.materials(materialRows, d, d, NumberFormat.latin),
        );
        docs.add(
          ReportService.vault(
            await vr.report(allVaultMovements),
            allVaultMovements,
            NumberFormat.latin,
          ),
        );
        final statement = await StatementQueries(
          db,
        ).statementFor(id, start: d, end: d);
        docs.add(
          ReportService.statement(
            await app.customer(id),
            statement,
            d,
            d,
            true,
            NumberFormat.latin,
          ),
        );
        final expected = {
          'work': '226.83',
          'cancelled': '50.00',
          'labor': '123.45',
          'collections': '27.03',
          'due': '206.83',
          'advance': '7.03',
          'customers': '2',
          'materials': '3.38',
          'vault': '-22.22',
          'statement': '206.83',
        };
        for (final document in docs) {
          expect(
            document.totals.any(
              (entry) => entry.$2.contains(expected[document.slug]!),
            ),
            isTrue,
            reason: document.slug,
          );
          final bytes = await renderReport(document);
          expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
          if (out != null) {
            await File('$out/${document.slug}.pdf').writeAsBytes(bytes);
          }
        }
        final base = docs.last;
        final pages = ReportDocument(
          slug: 'multipage',
          title: base.title,
          period: base.period,
          columns: base.columns,
          rows: [for (var i = 0; i < 22; i++) ...base.rows],
          totals: base.totals,
          notes: base.notes,
        );
        final bytes = await renderReport(pages);
        if (out != null) await File('$out/multipage.pdf').writeAsBytes(bytes);
      } finally {
        await db.close();
      }
    },
  );
}
