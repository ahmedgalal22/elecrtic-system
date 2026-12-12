import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_repository.dart';
import '../../core/database/collections_repository.dart';
import '../../core/database/materials_repository.dart';
import '../../core/database/settings_store.dart';
import '../../core/database/statement_queries.dart';
import '../../core/database/vault_repository.dart';
import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../pdf/report_document.dart';

enum WorkReport { work, cancelled, labor, collections, due, advance, customers }

extension WorkReportNames on WorkReport {
  String get label => switch (this) {
    WorkReport.work => 'تقرير الأعمال النشطة',
    WorkReport.cancelled => 'تقرير الأعمال الملغاة',
    WorkReport.labor => 'تقرير المصنعية',
    WorkReport.collections => 'تقرير التحصيلات',
    WorkReport.due => 'تقرير المستحقات',
    WorkReport.advance => 'تقرير الأرصدة المقدمة',
    WorkReport.customers => 'تقرير العملاء',
  };
  bool get hasPeriod =>
      this != WorkReport.due &&
      this != WorkReport.advance &&
      this != WorkReport.customers;
}

typedef ReportFilter = ({WorkReport kind, String? start, String? end});
final reportsProvider = FutureProvider.autoDispose
    .family<ReportDocument, ReportFilter>((ref, filter) async {
      final repository = await ref.watch(repositoryProvider.future);
      final format = await ref.watch(numberFormatProvider.future);
      return ReportService(repository).work(filter, format);
    });

String rangeLabel(String? start, String? end) => switch ((start, end)) {
  (null, null) => 'كل التواريخ',
  (final String a, null) => 'من $a',
  (null, final String b) => 'حتى $b',
  (final String a, final String b) => 'من $a إلى $b',
};

class ReportService {
  ReportService(this.repository);
  final AppRepository repository;

  Future<ReportDocument> work(
    ReportFilter filter,
    NumberFormat format,
  ) => repository.db.financial(
    () => repository.db.transaction(() async {
      final kind = filter.kind;
      final period = kind.hasPeriod
          ? rangeLabel(filter.start, filter.end)
          : 'الأرصدة والبيانات الحالية';
      final vars = [Variable(filter.start), Variable(filter.end)];
      if (kind.hasPeriod) {
        if (filter.start case final start?) validateAccountingDate(start);
        if (filter.end case final end?) validateAccountingDate(end);
        if (filter.start != null &&
            filter.end != null &&
            filter.start!.compareTo(filter.end!) > 0) {
          throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
        }
      }
      String money(int amount) => egp(amount, format: format);
      if (kind == WorkReport.customers) {
        final rows = await repository.customers('');
        return ReportDocument(
          slug: kind.name,
          title: kind.label,
          period: period,
          columns: ['العميل', 'الهاتف', 'العنوان'],
          rows: [
            for (final row in rows)
              [row.name, row.phone ?? 'غير مسجل', row.address ?? 'غير مسجل'],
          ],
          totals: [
            ('عدد العملاء', decimalDisplay(rows.length.toString(), format)),
          ],
        );
      }
      if (kind == WorkReport.due || kind == WorkReport.advance) {
        final totals = await repository.db.balances();
        final due = kind == WorkReport.due;
        final rows = await repository.db.customSelect(
          '''SELECT c.name,c.phone,b.balance FROM customer_balances b JOIN customers c ON b.customer_id=c.id
        WHERE b.balance ${due ? '>' : '<'} 0 ORDER BY c.name_normalized,c.id''',
        ).get();
        return ReportDocument(
          slug: kind.name,
          title: kind.label,
          period: period,
          columns: ['العميل', 'الهاتف', 'المبلغ'],
          rows: [
            for (final row in rows)
              [
                row.read<String>('name'),
                row.readNullable<String>('phone') ?? 'غير مسجل',
                money(
                  due
                      ? row.read<int>('balance')
                      : checkedSubtract(0, row.read<int>('balance')),
                ),
              ],
          ],
          totals: [
            (
              due ? 'إجمالي المستحقات' : 'إجمالي الأرصدة المقدمة',
              money(due ? totals.receivables : totals.advances),
            ),
          ],
          notes: [
            'الأرقام تشمل الحسابات الحالية كاملة؛ لا تتغير باختيار فترة لحركات أخرى.',
          ],
        );
      }
      if (kind == WorkReport.collections) {
        final rows = await repository.db.customSelect(
          '''SELECT p.payment_date,c.name,p.payment_method,p.amount FROM payments p JOIN customers c ON c.id=p.customer_id
        WHERE (?1 IS NULL OR p.payment_date>=?1) AND (?2 IS NULL OR p.payment_date<=?2) ORDER BY p.payment_date,p.created_at,p.id''',
          variables: vars,
        ).get();
        var total = 0;
        for (final row in rows) {
          total = checkedAdd(total, row.read<int>('amount'));
        }
        return ReportDocument(
          slug: kind.name,
          title: kind.label,
          period: period,
          columns: ['التاريخ', 'العميل', 'الوسيلة', 'المبلغ'],
          rows: [
            for (final row in rows)
              [
                row.read<String>('payment_date'),
                row.read<String>('name'),
                PaymentMethod.values
                    .singleWhere(
                      (m) => m.key == row.read<String>('payment_method'),
                    )
                    .label,
                money(row.read<int>('amount')),
              ],
          ],
          totals: [('إجمالي التحصيلات', money(total))],
        );
      }
      final isLabor = kind == WorkReport.labor;
      final cancelled = kind == WorkReport.cancelled;
      final rows = await repository.db.customSelect(
        '''SELECT j.job_date,j.title,c.name,j.calculation_type,j.labor_amount,t.total
      FROM jobs j JOIN customers c ON c.id=j.customer_id JOIN job_totals t ON t.id=j.id
      WHERE j.status='${cancelled ? 'cancelled' : 'active'}' ${isLabor ? "AND j.calculation_type='detailed'" : ''}
        AND (?1 IS NULL OR j.job_date>=?1) AND (?2 IS NULL OR j.job_date<=?2) ORDER BY j.job_date,j.created_at,j.id''',
        variables: vars,
      ).get();
      var total = 0;
      final lines = <List<String>>[];
      for (final row in rows) {
        final value = row.readNullable<int>('total');
        if (value == null || value <= 0) throw StateError('Invalid job total');
        final amount = isLabor ? row.read<int>('labor_amount') : value;
        total = checkedAdd(total, amount);
        lines.add([
          row.read<String>('job_date'),
          row.read<String>('title'),
          row.read<String>('name'),
          row.read<String>('calculation_type') == 'fixed' ? 'ثابت' : 'تفصيلي',
          money(amount),
        ]);
      }
      return ReportDocument(
        slug: kind.name,
        title: kind.label,
        period: period,
        columns: [
          'التاريخ',
          'العمل',
          'العميل',
          'النوع',
          isLabor ? 'المصنعية' : 'قيمة العمل',
        ],
        rows: lines,
        totals: [
          (
            isLabor
                ? 'إجمالي المصنعية'
                : cancelled
                ? 'قيمة الأعمال الملغاة للمرجع'
                : 'إجمالي الأعمال النشطة',
            money(total),
          ),
        ],
        notes: [if (cancelled) 'الأعمال الملغاة لا تؤثر في أرصدة العملاء.'],
      );
    }),
  );

  static ReportDocument materials(
    List<MaterialGroup> rows,
    String? from,
    String? to,
    NumberFormat? format,
  ) {
    var total = 0;
    for (final row in rows) {
      total = checkedAdd(total, row.cost);
    }
    return ReportDocument(
      slug: 'materials',
      title: 'تقرير الخامات',
      period: rangeLabel(from, to),
      columns: ['الخامة', 'الوحدة', 'الكمية', 'التكلفة'],
      rows: [
        for (final row in rows)
          [
            row.name,
            row.unit,
            decimalDisplay(quantityInput(row.quantityMilli), format),
            egp(row.cost, format: format),
          ],
      ],
      totals: [('إجمالي تكلفة الخامات', egp(total, format: format))],
      notes: ['خامات الأعمال النشطة حسب تاريخ العمل.'],
    );
  }

  static ReportDocument statement(
    CustomerRecord customer,
    CustomerStatement statement,
    String start,
    String end,
    bool cancelled,
    NumberFormat? format,
  ) => ReportDocument(
    slug: 'statement',
    title: 'كشف حساب العميل',
    period: rangeLabel(start, end),
    columns: ['التاريخ', 'الحركة', 'المبلغ', 'الرصيد التراكمي'],
    rows: [
      for (final row in statement.lines)
        [
          row.date,
          row.kind == MovementKind.job
              ? '${row.cancelled ? 'عمل ملغى' : 'عمل'}: ${row.label}'
              : 'تحصيل: ${PaymentMethod.values.singleWhere((m) => m.key == row.label).label}',
          egp(row.amount, format: format),
          row.cancelled
              ? 'لا أثر على الرصيد'
              : egp(row.runningBalance, format: format),
        ],
    ],
    totals: [
      ('الرصيد الافتتاحي', egp(statement.openingBalance, format: format)),
      ('الرصيد الختامي', egp(statement.closingBalance, format: format)),
    ],
    notes: [
      'العميل: ${customer.name}',
      if (customer.phone case final phone?) 'الهاتف: $phone',
      'يعكس الكشف حالة البيانات الآن، وليس سجلًا ثابتًا وقت الإصدار.',
      if (cancelled) 'الأعمال الملغاة تظهر للمرجع فقط.',
    ],
  );

  static ReportDocument vault(
    VaultReport report,
    VaultFilter filter,
    NumberFormat? format,
  ) => ReportDocument(
    slug: 'vault',
    title: 'تقرير الخزنة الشخصية',
    period: rangeLabel(filter.start, filter.end),
    columns: ['التاريخ', 'النوع', 'التصنيف', 'الوصف', 'المبلغ'],
    rows: [
      for (final row in report.movements)
        [
          row.date,
          row.kind.label,
          row.category ?? 'بدون تصنيف',
          row.description ?? '',
          egp(
            row.kind == VaultKind.withdrawal ? -row.amount : row.amount,
            format: format,
          ),
        ],
    ],
    totals: [
      ('إجمالي الإيداعات', egp(report.deposits, format: format)),
      ('إجمالي السحوبات', egp(report.withdrawals, format: format)),
      (
        'صافي الحركات المطابقة',
        '${report.balance < 0 ? 'عجز: ' : ''}${egp(report.balance, format: format)}',
      ),
    ],
    notes: [
      'تقرير مستقل عن الأعمال وحسابات العملاء.',
      'النوع: ${filter.kind?.label ?? 'الكل'}؛ التصنيف: ${filter.uncategorized ? 'بدون تصنيف' : filter.categoryKey ?? 'الكل'}',
    ],
  );
}
