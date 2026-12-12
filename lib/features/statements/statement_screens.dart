import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_repository.dart';
import '../../core/database/collections_repository.dart';
import '../../core/database/statement_queries.dart';
import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../finance_reports/report_service.dart';
import '../pdf/pdf_actions.dart';
import '../customers/customer_screens.dart';

class CustomerBalanceNotice extends ConsumerWidget {
  const CustomerBalanceNotice(this.customer, {super.key});
  final int customer;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final format = ref.watch(numberFormatProvider).asData?.value;
    return ref
        .watch(customerBalanceProvider(customer))
        .when(
          loading: () => const Padding(
            padding: EdgeInsets.all(8),
            child: LinearProgressIndicator(),
          ),
          error: (e, _) => Text(
            errorMessage(e),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          data: (row) {
            final label = switch (row.status) {
              BalanceStatus.due =>
                'عليه مبلغ: ${egp(row.balance, format: format)}',
              BalanceStatus.advance =>
                'له رصيد مقدم: ${egp(row.balance, format: format).replaceFirst('-', '')}',
              BalanceStatus.balanced => 'متوازن',
              BalanceStatus.noFinancialMovements => 'لا توجد حركات مالية',
            };
            return Card(
              child: ListTile(
                title: const Text('رصيد العميل'),
                subtitle: Text(label, key: const Key('customer-balance-text')),
              ),
            );
          },
        );
  }
}

class BalanceSummaryCard extends ConsumerWidget {
  const BalanceSummaryCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final format = ref.watch(numberFormatProvider).asData?.value;
    return ref
        .watch(balanceSummaryProvider)
        .when(
          loading: () => const Padding(
            padding: EdgeInsets.all(8),
            child: LinearProgressIndicator(),
          ),
          error: (e, _) => Text(
            errorMessage(e),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          data: (row) => Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('إجمالي المستحقات'),
                  subtitle: Text(
                    egp(row.receivables, format: format),
                    key: const Key('summary-due'),
                  ),
                ),
                ListTile(
                  title: const Text('إجمالي الأرصدة المقدمة'),
                  subtitle: Text(
                    egp(row.advances, format: format),
                    key: const Key('summary-advance'),
                  ),
                ),
              ],
            ),
          ),
        );
  }
}

class StatementScreen extends ConsumerStatefulWidget {
  const StatementScreen(this.customer, {super.key});
  final int customer;
  @override
  ConsumerState<StatementScreen> createState() => _StatementState();
}

class _StatementState extends ConsumerState<StatementScreen> {
  late final DateTime today = DateTime.now();
  late final start = TextEditingController(
    text: isoDate(DateTime(today.year, today.month)),
  );
  late final end = TextEditingController(text: isoDate(today));
  late String from = start.text, to = end.text;
  bool cancelled = true;
  String? error;
  @override
  void dispose() {
    start.dispose();
    end.dispose();
    super.dispose();
  }

  void apply() {
    try {
      final a = validateAccountingDate(start.text),
          b = validateAccountingDate(end.text);
      if (a.compareTo(b) > 0) {
        throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
      }
      setState(() {
        from = a;
        to = b;
        error = null;
      });
    } catch (e) {
      setState(() => error = errorMessage(e));
    }
  }

  String lineTitle(StatementLine line) {
    if (line.kind == MovementKind.job) {
      return line.cancelled ? 'عمل ملغى: ${line.label}' : 'عمل: ${line.label}';
    }
    final method = PaymentMethod.values.singleWhere((m) => m.key == line.label);
    return 'تحصيل: ${method.label}';
  }

  Future<void> pick(TextEditingController controller) async {
    final initial = DateTime.tryParse(controller.text);
    final day = await showDatePicker(
      context: context,
      initialDate: initial != null && initial.year >= 1 && initial.year <= 9999
          ? initial
          : today,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (day != null && mounted) controller.text = isoDate(day);
  }

  @override
  Widget build(BuildContext context) {
    final who = ref.watch(customerProvider(widget.customer));
    final args = (
      customer: widget.customer,
      start: from,
      end: to,
      showCancelled: cancelled,
    );
    final statement = ref.watch(statementProvider(args));
    final format = ref.watch(numberFormatProvider).asData?.value;
    return Scaffold(
      appBar: AppBar(title: const Text('كشف حساب العميل')),
      body: who.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ProblemNotice(e),
        data: (customer) => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      customer.name,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    if (customer.phone case final phone?)
                      Text('الهاتف: $phone'),
                    Text('الفترة: من $from إلى $to'),
                    const Text(
                      'يعكس الكشف حالة البيانات الآن، وليس سجلًا ثابتًا وقت الإصدار.',
                    ),
                    for (final (controller, title, key) in [
                      (start, 'تاريخ البداية', 'statement-start'),
                      (end, 'تاريخ النهاية', 'statement-end'),
                    ])
                      TextField(
                        key: Key(key),
                        controller: controller,
                        keyboardType: TextInputType.datetime,
                        decoration: InputDecoration(
                          labelText: title,
                          hintText: 'YYYY-MM-DD',
                          suffixIcon: IconButton(
                            tooltip: 'اختر $title',
                            onPressed: () => pick(controller),
                            icon: const Icon(Icons.calendar_month),
                          ),
                        ),
                      ),
                    TextButton(
                      onPressed: apply,
                      child: const Text('عرض الكشف'),
                    ),
                    if (error case final text?)
                      Text(
                        text,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('إظهار الأعمال الملغاة للمرجع'),
                      value: cancelled,
                      onChanged: (v) => setState(() => cancelled = v),
                    ),
                  ],
                ),
              ),
            ),
            ...statement.when(
              loading: () => [
                const SliverToBoxAdapter(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
              error: (e, _) => [
                SliverToBoxAdapter(
                  child: ProblemNotice(
                    e,
                    retry: () => ref.invalidate(statementProvider(args)),
                  ),
                ),
              ],
              data: (data) => [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: PdfActions(
                      ReportService.statement(
                        customer,
                        data,
                        from,
                        to,
                        cancelled,
                        format,
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: const Text('الرصيد الافتتاحي'),
                    subtitle: Text(
                      egp(data.openingBalance, format: format),
                      key: const Key('opening-balance'),
                    ),
                  ),
                ),
                if (data.lines.isEmpty)
                  const SliverToBoxAdapter(
                    child: ListTile(title: Text('لا توجد حركات في الفترة.')),
                  ),
                SliverList.builder(
                  itemCount: data.lines.length,
                  itemBuilder: (context, i) {
                    final line = data.lines[i];
                    return ListTile(
                      title: Text(lineTitle(line)),
                      subtitle: Text(
                        '${line.date} • ${line.cancelled ? 'لا أثر على الرصيد' : 'الرصيد التراكمي: ${egp(line.runningBalance, format: format)}'}',
                      ),
                      trailing: Text(egp(line.amount, format: format)),
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
                    child: Card(
                      child: ListTile(
                        title: const Text('الرصيد الختامي'),
                        subtitle: Text(
                          egp(data.closingBalance, format: format),
                          key: const Key('closing-balance'),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
