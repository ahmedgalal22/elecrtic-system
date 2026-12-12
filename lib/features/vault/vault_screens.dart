import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/app_repository.dart';
import '../../core/database/settings_store.dart';
import '../../core/database/vault_repository.dart';
import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../../core/utils/text_limits.dart';
import '../finance_reports/report_service.dart';
import '../pdf/pdf_actions.dart';

final vaultBalanceProvider = FutureProvider.autoDispose<int>(
  (ref) async => (await ref.watch(vaultRepositoryProvider.future)).balance(),
);
final vaultRowsProvider = FutureProvider.autoDispose<List<VaultMovement>>(
  (ref) async => (await ref.watch(vaultRepositoryProvider.future)).movements(),
);
final vaultMovementProvider = FutureProvider.autoDispose
    .family<VaultMovement, int>(
      (ref, id) async =>
          (await ref.watch(vaultRepositoryProvider.future)).get(id),
    );
final vaultReportProvider = FutureProvider.autoDispose
    .family<VaultReport, VaultFilter>(
      (ref, filters) async =>
          (await ref.watch(vaultRepositoryProvider.future)).report(filters),
    );

String vaultBalanceLabel(int amount, NumberFormat? format) => amount < 0
    ? 'عجز: ${egp(amount, format: format)}'
    : egp(amount, format: format);

class VaultBalanceCard extends ConsumerWidget {
  const VaultBalanceCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final format = ref.watch(numberFormatProvider).asData?.value;
    return Card(
      child: ref
          .watch(vaultBalanceProvider)
          .when(
            loading: () => const Padding(
              padding: EdgeInsets.all(12),
              child: LinearProgressIndicator(),
            ),
            error: (e, _) => ListTile(
              title: const Text('رصيد الخزنة الشخصية'),
              subtitle: Text(errorMessage(e)),
            ),
            data: (balance) => ListTile(
              title: const Text('رصيد الخزنة الشخصية'),
              subtitle: Text(
                vaultBalanceLabel(balance, format),
                key: const Key('vault-balance'),
              ),
              trailing: const Icon(Icons.savings_outlined),
            ),
          ),
    );
  }
}

class VaultScreen extends ConsumerWidget {
  const VaultScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final format = ref.watch(numberFormatProvider).asData?.value;
    final records = ref.watch(vaultRowsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('الخزنة الشخصية')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-vault-movement'),
        onPressed: () => context.push('/vault/new'),
        icon: const Icon(Icons.add),
        label: const Text('إضافة حركة'),
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: VaultBalanceCard(),
          ),
          TextButton.icon(
            onPressed: () => context.push('/vault/report'),
            icon: const Icon(Icons.receipt_long),
            label: const Text('تقرير الخزنة'),
          ),
          Expanded(
            child: records.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ProblemNotice(
                e,
                retry: () => ref.invalidate(vaultRowsProvider),
              ),
              data: (rows) => rows.isEmpty
                  ? const Center(child: Text('لا توجد حركات في الخزنة.'))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final row = rows[i];
                        return VaultTile(
                          row,
                          format: format,
                          onTap: () => context.push('/vault/${row.id}'),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class VaultTile extends StatelessWidget {
  const VaultTile(this.row, {this.format, this.onTap, super.key});
  final VaultMovement row;
  final NumberFormat? format;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    title: Text('${row.kind.label} • ${row.category ?? 'بدون تصنيف'}'),
    subtitle: Text(
      row.description == null ? row.date : '${row.date} • ${row.description}',
    ),
    trailing: Text(
      egp(
        row.kind == VaultKind.withdrawal ? -row.amount : row.amount,
        format: format,
      ),
    ),
    onTap: onTap,
  );
}

class VaultMovementScreen extends ConsumerWidget {
  const VaultMovementScreen({this.id, super.key});
  final int? id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = this.id;
    if (id == null) return const VaultMovementForm();
    return ref
        .watch(vaultMovementProvider(id))
        .when(
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (e, _) => Scaffold(
            appBar: AppBar(title: const Text('حركة الخزنة')),
            body: ProblemNotice(e),
          ),
          data: (row) => VaultMovementForm(initial: row),
        );
  }
}

class VaultMovementForm extends ConsumerStatefulWidget {
  const VaultMovementForm({this.initial, super.key});
  final VaultMovement? initial;
  @override
  ConsumerState<VaultMovementForm> createState() => _VaultMovementFormState();
}

class _VaultMovementFormState extends ConsumerState<VaultMovementForm> {
  final form = GlobalKey<FormState>();
  late VaultKind kind = widget.initial?.kind ?? VaultKind.deposit;
  late final date = TextEditingController(
    text: widget.initial?.date ?? isoDate(DateTime.now()),
  );
  late final amount = TextEditingController(
    text: widget.initial == null ? '' : amountInput(widget.initial!.amount),
  );
  late final category = TextEditingController(text: widget.initial?.category);
  late final description = TextEditingController(
    text: widget.initial?.description,
  );
  late final notes = TextEditingController(text: widget.initial?.notes);
  bool busy = false;
  String? error;
  @override
  void dispose() {
    for (final c in [date, amount, category, description, notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> pick() async {
    final now = DateTime.now();
    final entered = DateTime.tryParse(date.text);
    final suggested =
        entered != null && entered.year >= 1 && !entered.isAfter(now)
        ? entered
        : now;
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(1),
      lastDate: now,
      initialDate: suggested,
    );
    if (value != null && mounted) date.text = isoDate(value);
  }

  String? validate(String? v, void Function(String) parse) {
    try {
      parse(v ?? '');
      return null;
    } catch (e) {
      return errorMessage(e);
    }
  }

  Future<void> submit({bool delete = false}) async {
    if (busy || (!delete && !form.currentState!.validate())) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final existing = widget.initial;
      if (delete &&
          !await confirmAction(
            context,
            title: 'حذف حركة الخزنة نهائيًا؟',
            message: 'سيُعاد حساب رصيد الخزنة. لن تتغيّر حسابات العملاء.',
            action: 'حذف نهائي',
          )) {
        return;
      }
      final repo = await ref.read(vaultRepositoryProvider.future);
      if (delete) {
        await repo.delete(existing!.id);
      } else if (existing == null) {
        await repo.create(
          kind: kind,
          amount: parsePiastres(amount.text),
          date: date.text,
          category: optionalText(category.text),
          description: optionalText(description.text),
          notes: optionalText(notes.text),
        );
      } else {
        await repo.update(
          existing.id,
          amount: parsePiastres(amount.text),
          date: date.text,
          category: optionalText(category.text),
          description: optionalText(description.text),
          notes: optionalText(notes.text),
        );
      }
      if (mounted) {
        ref.invalidate(vaultBalanceProvider);
        ref.invalidate(vaultRowsProvider);
        ref.invalidate(vaultReportProvider);
        if (existing != null) {
          ref.invalidate(vaultMovementProvider(existing.id));
        }
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => error = errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.initial == null ? 'إضافة حركة للخزنة' : 'تعديل حركة الخزنة',
      ),
    ),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.initial != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('نوع الحركة'),
              subtitle: Text('${kind.label} • لا يمكن تغييره'),
            )
          else
            DropdownButtonFormField<VaultKind>(
              key: const Key('vault-kind'),
              initialValue: kind,
              items: [
                for (final k in VaultKind.values)
                  DropdownMenuItem(value: k, child: Text(k.label)),
              ],
              onChanged: busy
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() {
                          kind = value;
                          category.clear();
                        });
                      }
                    },
              decoration: const InputDecoration(labelText: 'نوع الحركة'),
            ),
          TextFormField(
            key: const Key('vault-amount'),
            controller: amount,
            enabled: !busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (s) => validate(s, (v) {
              if (parsePiastres(v, allowZero: true) == 0) {
                throw const FormatException('يجب أن يكون المبلغ أكبر من صفر');
              }
            }),
            decoration: const InputDecoration(labelText: 'المبلغ (ج.م.) *'),
          ),
          TextFormField(
            key: const Key('vault-date'),
            controller: date,
            enabled: !busy,
            keyboardType: TextInputType.datetime,
            validator: (s) => validate(s, (v) {
              validateAccountingDate(v);
              if (v.compareTo(isoDate(DateTime.now())) > 0) {
                throw const FormatException(
                  'لا يجوز تسجيل حركة خزنة بتاريخ مستقبلي',
                );
              }
            }),
            decoration: InputDecoration(
              labelText: 'تاريخ الحركة (YYYY-MM-DD)',
              suffixIcon: IconButton(
                onPressed: busy ? null : pick,
                icon: const Icon(Icons.calendar_month),
              ),
            ),
          ),
          TextFormField(
            key: const Key('vault-category'),
            controller: category,
            enabled: !busy,
            validator: (v) => limitedText(v, nameTextLimit),
            decoration: InputDecoration(
              labelText: 'التصنيف (اختياري)',
              hintText: 'بدون تصنيف',
              suffixIcon: PopupMenuButton<String>(
                tooltip: 'اختر تصنيفًا',
                enabled: !busy,
                onSelected: (value) => category.text = value,
                itemBuilder: (_) => [
                  const PopupMenuItem(value: '', child: Text('بدون تصنيف')),
                  for (final label in kind.categories)
                    PopupMenuItem(value: label, child: Text(label)),
                ],
              ),
            ),
          ),
          TextFormField(
            controller: description,
            enabled: !busy,
            validator: (v) => limitedText(v, longTextLimit),
            decoration: const InputDecoration(labelText: 'الوصف'),
          ),
          TextFormField(
            controller: notes,
            enabled: !busy,
            maxLines: 3,
            validator: (v) => limitedText(v, longTextLimit),
            decoration: const InputDecoration(labelText: 'ملاحظات'),
          ),
          if (error case final issue?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                issue,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 20),
          FilledButton(
            key: const Key('save-vault'),
            onPressed: busy ? null : submit,
            child: Text(busy ? 'جارٍ الحفظ…' : 'حفظ الحركة'),
          ),
          if (widget.initial != null)
            TextButton(
              onPressed: busy ? null : () => submit(delete: true),
              child: const Text('حذف الحركة'),
            ),
        ],
      ),
    ),
  );
}

class VaultReportScreen extends ConsumerStatefulWidget {
  const VaultReportScreen({super.key});
  @override
  ConsumerState<VaultReportScreen> createState() => _VaultReportScreenState();
}

class _VaultReportScreenState extends ConsumerState<VaultReportScreen> {
  final start = TextEditingController(),
      end = TextEditingController(),
      category = TextEditingController();
  VaultFilter selected = allVaultMovements;
  VaultKind? kind;
  bool uncategorized = false;
  String? failure;
  @override
  void dispose() {
    start.dispose();
    end.dispose();
    category.dispose();
    super.dispose();
  }

  void apply() {
    try {
      final a = optionalText(start.text),
          b = optionalText(end.text),
          c = optionalText(category.text);
      if (a != null) validateAccountingDate(a);
      if (b != null) validateAccountingDate(b);
      if (a != null && b != null && a.compareTo(b) > 0) {
        throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
      }
      setState(() {
        failure = null;
        selected = (
          start: a,
          end: b,
          kind: kind,
          categoryKey: uncategorized || c == null ? null : normalizeArabic(c),
          uncategorized: uncategorized,
        );
      });
    } catch (e) {
      setState(() => failure = errorMessage(e));
    }
  }

  String get period => switch ((selected.start, selected.end)) {
    (null, null) => 'كل التواريخ',
    (final String a, null) => 'من $a',
    (null, final String b) => 'حتى $b',
    (final String a, final String b) => 'من $a إلى $b',
  };
  @override
  Widget build(BuildContext context) {
    final current = ref.watch(vaultReportProvider(selected));
    final format = ref.watch(numberFormatProvider).asData?.value;
    return Scaffold(
      appBar: AppBar(title: const Text('تقرير الخزنة')),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(period, style: Theme.of(context).textTheme.titleLarge),
                  Text(
                    'النوع: ${selected.kind?.label ?? 'الكل'} • التصنيف: ${selected.uncategorized ? 'بدون تصنيف' : selected.categoryKey ?? 'الكل'}',
                  ),
                  const Text(
                    'الأرقام التالية تخص الفترة والتصفية المحددتين فقط.',
                  ),
                  for (final (c, title, key) in [
                    (start, 'تاريخ البداية', 'vault-report-start'),
                    (end, 'تاريخ النهاية', 'vault-report-end'),
                  ])
                    TextField(
                      key: Key(key),
                      controller: c,
                      keyboardType: TextInputType.datetime,
                      decoration: InputDecoration(
                        labelText: title,
                        hintText: 'YYYY-MM-DD',
                      ),
                    ),
                  DropdownButtonFormField<String>(
                    initialValue: kind?.name ?? 'all',
                    items: [
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('كل الأنواع'),
                      ),
                      for (final k in VaultKind.values)
                        DropdownMenuItem(value: k.name, child: Text(k.label)),
                    ],
                    onChanged: (v) => setState(
                      () => kind = v == null || v == 'all'
                          ? null
                          : VaultKind.values.byName(v),
                    ),
                    decoration: const InputDecoration(labelText: 'نوع الحركة'),
                  ),
                  TextField(
                    key: const Key('vault-report-category'),
                    controller: category,
                    enabled: !uncategorized,
                    decoration: const InputDecoration(
                      labelText: 'تصنيف محدد (اختياري)',
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('بدون تصنيف فقط'),
                    value: uncategorized,
                    onChanged: (v) =>
                        setState(() => uncategorized = v ?? false),
                  ),
                  TextButton(
                    onPressed: apply,
                    child: const Text('تطبيق التصفية'),
                  ),
                  if (failure case final error?)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          ...current.when(
            loading: () => [
              const SliverToBoxAdapter(
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
            error: (e, _) => [
              SliverToBoxAdapter(
                child: ProblemNotice(
                  e,
                  retry: () => ref.invalidate(vaultReportProvider(selected)),
                ),
              ),
            ],
            data: (report) => [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: PdfActions(
                    ReportService.vault(report, selected, format),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Card(
                  margin: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      ListTile(
                        title: const Text('إجمالي الإيداعات'),
                        subtitle: Text(egp(report.deposits, format: format)),
                      ),
                      ListTile(
                        title: const Text('إجمالي السحوبات'),
                        subtitle: Text(egp(report.withdrawals, format: format)),
                      ),
                      ListTile(
                        title: const Text('صافي الحركات المطابقة'),
                        subtitle: Text(
                          vaultBalanceLabel(report.balance, format),
                          key: const Key('vault-report-net'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(
                child: ListTile(title: Text('الحركات حسب التصنيف والنوع')),
              ),
              if (report.groups.isEmpty)
                const SliverToBoxAdapter(
                  child: ListTile(title: Text('لا توجد حركات تطابق التصفية.')),
                ),
              SliverList.builder(
                itemCount: report.groups.length,
                itemBuilder: (context, i) {
                  final g = report.groups[i];
                  return ListTile(
                    title: Text(
                      '${g.kind.label} • ${g.category ?? 'بدون تصنيف'}',
                    ),
                    subtitle: Text(
                      'عدد الحركات: ${decimalDisplay(g.count.toString(), format)}',
                    ),
                    trailing: Text(egp(g.amount, format: format)),
                  );
                },
              ),
              const SliverToBoxAdapter(
                child: ListTile(title: Text('تفاصيل الحركات')),
              ),
              SliverList.builder(
                itemCount: report.movements.length,
                itemBuilder: (context, i) =>
                    VaultTile(report.movements[i], format: format),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ],
      ),
    );
  }
}
