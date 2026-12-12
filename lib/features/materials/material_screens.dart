import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/app_repository.dart';
import '../../core/database/collections_repository.dart';
import '../../core/database/materials_repository.dart';
import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../../core/utils/text_limits.dart';
import '../finance_reports/report_service.dart';
import '../pdf/pdf_actions.dart';
import '../jobs/job_screens.dart';

final jobMaterialsProvider = FutureProvider.autoDispose
    .family<List<MaterialRecord>, int>(
      (ref, id) async =>
          (await ref.watch(materialsRepositoryProvider.future)).forJob(id),
    );
final materialProvider = FutureProvider.autoDispose
    .family<MaterialRecord, ({int job, int material})>(
      (ref, args) async => (await ref.watch(
        materialsRepositoryProvider.future,
      )).material(args.job, args.material),
    );
final materialReportProvider = FutureProvider.autoDispose
    .family<List<MaterialGroup>, ({String? start, String? end})>(
      (ref, range) async => (await ref.watch(
        materialsRepositoryProvider.future,
      )).report(start: range.start, end: range.end),
    );

void _refresh(WidgetRef ref, int job) {
  ref.invalidate(jobMaterialsProvider(job));
  ref.invalidate(jobProvider(job));
  ref.invalidate(jobsProvider);
  ref.invalidate(materialReportProvider);
  invalidateFinancialViews(ref);
}

class MaterialListScreen extends ConsumerStatefulWidget {
  const MaterialListScreen(this.job, {super.key});
  final int job;
  @override
  ConsumerState<MaterialListScreen> createState() => _MaterialListState();
}

class _MaterialListState extends ConsumerState<MaterialListScreen> {
  bool busy = false;
  String? error;
  Future<void> remove(MaterialRecord row) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (!await confirmAction(
        context,
        title: 'حذف الخامة نهائيًا؟',
        message:
            'سيتم حذف «${row.name}» من العمل وإعادة حساب الإجمالي. لا يمكن التراجع.',
        action: 'حذف الخامة',
      )) {
        return;
      }
      await (await ref.read(
        repositoryProvider.future,
      )).ledger.deleteMaterial(row.id);
      if (mounted) _refresh(ref, widget.job);
    } catch (e) {
      if (mounted) setState(() => error = errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = ref.watch(jobProvider(widget.job));
    final records = ref.watch(jobMaterialsProvider(widget.job));
    final format = ref.watch(numberFormatProvider).asData?.value;
    return Scaffold(
      appBar: AppBar(title: const Text('خامات العمل')),
      floatingActionButton: job.asData?.value.fixed == false
          ? FloatingActionButton.extended(
              key: const Key('new-material'),
              onPressed: busy
                  ? null
                  : () => context.push('/jobs/${widget.job}/materials/new'),
              icon: const Icon(Icons.add),
              label: const Text('إضافة خامة'),
            )
          : null,
      body: job.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ProblemNotice(e),
        data: (job) {
          if (job.fixed) {
            return const Center(
              child: Text('العمل بسعر ثابت لا يقبل الخامات.'),
            );
          }
          return records.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ProblemNotice(
              e,
              retry: () => ref.invalidate(jobMaterialsProvider(widget.job)),
            ),
            data: (rows) => ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              children: [
                Text(job.title, style: Theme.of(context).textTheme.titleLarge),
                Text('إجمالي العمل: ${egp(job.total, format: format)}'),
                if (job.cancelled)
                  const Text('العمل ملغى، وخاماته لا تدخل في التقارير النشطة.'),
                if (error case final problem?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      problem,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Text('لا توجد خامات مضافة لهذا العمل.'),
                  ),
                for (final row in rows)
                  Card(
                    child: ListTile(
                      title: Text(row.name),
                      subtitle: Text(
                        '${decimalDisplay(quantityInput(row.quantityMilli), format)} ${row.unit} • سعر الوحدة ${egp(row.unitPrice, format: format)}\nالتكلفة: ${egp(row.cost, format: format)}',
                      ),
                      isThreeLine: true,
                      trailing: PopupMenuButton<String>(
                        enabled: !busy,
                        tooltip: 'خيارات الخامة',
                        onSelected: (option) {
                          if (option == 'delete') {
                            remove(row);
                          } else {
                            context.push(
                              '/jobs/${widget.job}/materials/${row.id}/edit',
                            );
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text('تعديل الخامة'),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('حذف الخامة'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class MaterialEditScreen extends ConsumerWidget {
  const MaterialEditScreen(this.job, {this.id, super.key});
  final int job;
  final int? id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobRecord = ref.watch(jobProvider(job));
    return jobRecord.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(body: ProblemNotice(e)),
      data: (record) {
        if (record.fixed) {
          return Scaffold(
            appBar: AppBar(title: const Text('الخامات')),
            body: const Center(child: Text('العمل بسعر ثابت لا يقبل الخامات.')),
          );
        }
        final value = id;
        if (value == null) return MaterialForm(job: job);
        return ref
            .watch(materialProvider((job: job, material: value)))
            .when(
              loading: () => const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => Scaffold(body: ProblemNotice(e)),
              data: (row) => MaterialForm(job: job, initial: row),
            );
      },
    );
  }
}

class MaterialForm extends ConsumerStatefulWidget {
  const MaterialForm({required this.job, this.initial, super.key});
  final int job;
  final MaterialRecord? initial;
  @override
  ConsumerState<MaterialForm> createState() => _MaterialFormState();
}

class _MaterialFormState extends ConsumerState<MaterialForm> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.initial?.name),
      unit = TextEditingController(text: widget.initial?.unit),
      quantity = TextEditingController(
        text: widget.initial == null
            ? null
            : quantityInput(widget.initial!.quantityMilli),
      ),
      price = TextEditingController(
        text: widget.initial == null
            ? null
            : amountInput(widget.initial!.unitPrice),
      );
  bool saving = false;
  String? error;
  @override
  void dispose() {
    for (final c in [name, unit, quantity, price]) {
      c.dispose();
    }
    super.dispose();
  }

  String? validate(String? input, void Function(String) parse) {
    try {
      parse(input ?? '');
      return null;
    } catch (e) {
      return errorMessage(e);
    }
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final q = parseQuantityMilli(quantity.text),
          p = parsePiastres(price.text, allowZero: true);
      materialCost(q, p);
      if (p == 0 &&
          !await confirmAction(
            context,
            title: 'سعر الوحدة صفر',
            message: 'لن تضيف هذه الخامة أي تكلفة للعمل. هل تريد الحفظ؟',
            action: 'متابعة الحفظ',
          )) {
        return;
      }
      final ledger = (await ref.read(repositoryProvider.future)).ledger;
      final draft = (
        name: name.text.trim(),
        unit: unit.text.trim(),
        quantityMilli: q,
        unitPrice: p,
      );
      final old = widget.initial;
      if (old == null) {
        await ledger.addMaterial(widget.job, draft);
      } else {
        await ledger.updateMaterial(old.id, draft);
        if (mounted) {
          ref.invalidate(materialProvider((job: widget.job, material: old.id)));
        }
      }
      if (mounted) {
        _refresh(ref, widget.job);
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => error = errorMessage(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.initial == null ? 'إضافة خامة' : 'تعديل الخامة'),
    ),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextFormField(
            key: const Key('material-name'),
            controller: name,
            enabled: !saving,
            validator: (v) => requiredLimitedText(v, nameTextLimit),
            decoration: const InputDecoration(labelText: 'اسم الخامة *'),
          ),
          TextFormField(
            key: const Key('material-unit'),
            controller: unit,
            enabled: !saving,
            validator: (v) => requiredLimitedText(v, unitTextLimit),
            decoration: const InputDecoration(
              labelText: 'الوحدة *',
              hintText: 'مثال: متر',
            ),
          ),
          TextFormField(
            key: const Key('material-quantity'),
            controller: quantity,
            enabled: !saving,
            validator: (v) => validate(v, parseQuantityMilli),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'الكمية *',
              helperText: 'حتى ٣ منازل عشرية',
            ),
          ),
          TextFormField(
            key: const Key('material-price'),
            controller: price,
            enabled: !saving,
            validator: (v) =>
                validate(v, (s) => parsePiastres(s, allowZero: true)),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'سعر الوحدة (ج.م.) *',
              helperText: 'حتى منزلتين عشريتين',
            ),
          ),
          if (error case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                problem,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('save-material'),
            onPressed: saving ? null : save,
            child: Text(saving ? 'جارٍ الحفظ…' : 'حفظ الخامة'),
          ),
        ],
      ),
    ),
  );
}

class MaterialReportScreen extends ConsumerStatefulWidget {
  const MaterialReportScreen({super.key});
  @override
  ConsumerState<MaterialReportScreen> createState() => _MaterialReportState();
}

class _MaterialReportState extends ConsumerState<MaterialReportScreen> {
  final start = TextEditingController(), end = TextEditingController();
  ({String? start, String? end}) selected = (start: null, end: null);
  String? error;
  @override
  void dispose() {
    start.dispose();
    end.dispose();
    super.dispose();
  }

  void apply() {
    try {
      final from = optionalText(start.text), to = optionalText(end.text);
      if (from != null) validateAccountingDate(from);
      if (to != null) validateAccountingDate(to);
      if (from != null && to != null && from.compareTo(to) > 0) {
        throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
      }
      setState(() {
        error = null;
        selected = (start: from, end: to);
      });
    } catch (e) {
      setState(() => error = errorMessage(e));
    }
  }

  Future<void> pick(TextEditingController controller) async {
    final raw = DateTime.tryParse(controller.text);
    final parsed = raw != null && raw.year >= 1 && raw.year <= 9999
        ? raw
        : null;
    final value = await showDatePicker(
      context: context,
      initialDate: parsed ?? DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (value != null && mounted) controller.text = isoDate(value);
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(materialReportProvider(selected));
    final format = ref.watch(numberFormatProvider).asData?.value;
    final label = switch (selected) {
      (start: null, end: null) => 'كل التواريخ',
      (start: final s?, end: null) => 'من $s',
      (start: null, end: final e?) => 'حتى $e',
      (start: final s?, end: final e?) => 'من $s إلى $e',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('تقرير الخامات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(label, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          const Text('خامات الأعمال النشطة حسب تاريخ العمل.'),
          for (final (controller, title, key) in [
            (start, 'من تاريخ', 'materials-start'),
            (end, 'إلى تاريخ', 'materials-end'),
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
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: apply,
              child: const Text('تطبيق الفترة'),
            ),
          ),
          if (error case final issue?)
            Text(
              issue,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ...result.when(
            loading: () => [const Center(child: CircularProgressIndicator())],
            error: (e, _) => [
              ProblemNotice(
                e,
                retry: () => ref.invalidate(materialReportProvider(selected)),
              ),
            ],
            data: (rows) => rows.isEmpty
                ? [
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('لا توجد خامات في هذه الفترة.'),
                    ),
                  ]
                : [
                    PdfActions(
                      ReportService.materials(
                        rows,
                        selected.start,
                        selected.end,
                        format,
                      ),
                    ),
                    for (final row in rows)
                      Card(
                        child: ListTile(
                          title: Text('${row.name} (${row.unit})'),
                          subtitle: Text(
                            'الكمية: ${decimalDisplay(quantityInput(row.quantityMilli), format)} ${row.unit}',
                          ),
                          trailing: Text(egp(row.cost, format: format)),
                        ),
                      ),
                  ],
          ),
        ],
      ),
    );
  }
}
