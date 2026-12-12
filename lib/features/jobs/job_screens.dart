import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/app_repository.dart';
import '../../core/database/collections_repository.dart';
import '../../core/database/ledger_store.dart';
import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../../core/utils/text_limits.dart';
import '../customers/customer_screens.dart';
import '../materials/material_screens.dart' show materialReportProvider;

final jobsProvider = FutureProvider.autoDispose
    .family<List<JobRecord>, ({int? customer, String query})>(
      (ref, args) async => (await ref.watch(
        repositoryProvider.future,
      )).jobs(customerId: args.customer, search: args.query),
    );
final jobProvider = FutureProvider.autoDispose.family<JobRecord, int>(
  (ref, id) async => (await ref.watch(repositoryProvider.future)).job(id),
);

class JobListScreen extends ConsumerStatefulWidget {
  const JobListScreen({this.customer, super.key});
  final int? customer;
  @override
  ConsumerState<JobListScreen> createState() => _JobListScreenState();
}

class _JobListScreenState extends ConsumerState<JobListScreen> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final filter = (customer: widget.customer, query: query);
    final results = ref.watch(jobsProvider(filter));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.customer == null ? 'الأعمال' : 'أعمال العميل'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('new-job'),
        onPressed: () => context.push(
          widget.customer == null
              ? '/jobs/new'
              : '/jobs/new?customer=${widget.customer}',
        ),
        icon: const Icon(Icons.add),
        label: const Text('إضافة عمل'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              onChanged: (s) => setState(() => query = s),
              decoration: const InputDecoration(
                labelText: 'بحث بعنوان العمل',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: results.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ProblemNotice(
                e,
                retry: () => ref.invalidate(jobsProvider(filter)),
              ),
              data: (jobs) => jobs.isEmpty
                  ? Center(
                      child: Text(
                        query.trim().isEmpty
                            ? 'لا توجد أعمال بعد.'
                            : 'لا توجد نتائج للبحث.',
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                      itemCount: jobs.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final j = jobs[i];
                        return ListTile(
                          title: Text(j.title),
                          subtitle: Text(
                            '${j.date}  •  ${j.cancelled
                                ? 'ملغى'
                                : j.fixed
                                ? 'سعر ثابت'
                                : 'تفصيلي'}',
                          ),
                          trailing: Text(
                            egp(
                              j.total,
                              format: ref
                                  .watch(numberFormatProvider)
                                  .asData
                                  ?.value,
                            ),
                          ),
                          onTap: () => context.push('/jobs/${j.id}'),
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

class JobDetailScreen extends ConsumerStatefulWidget {
  const JobDetailScreen(this.id, {super.key});
  final int id;
  @override
  ConsumerState<JobDetailScreen> createState() => _JobDetailScreenState();
}

class _JobDetailScreenState extends ConsumerState<JobDetailScreen> {
  bool busy = false;
  String? problem;
  Future<void> _change(JobRecord job, {bool remove = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final next = !job.cancelled;
      if (!await confirmAction(
        context,
        title: remove
            ? 'حذف العمل نهائيًا؟'
            : next
            ? 'إلغاء العمل؟'
            : 'إعادة تفعيل العمل؟',
        message: remove
            ? 'سيُحذف العمل وخاماته نهائيًا. لن تتغير تحصيلات العميل.'
            : next
            ? 'سيظل العمل ظاهرًا، ولن يدخل في رصيد العميل. لن تتغير تحصيلاته.'
            : 'سيُعاد احتساب العمل ضمن رصيد العميل.',
        action: remove
            ? 'حذف نهائي'
            : next
            ? 'تأكيد إلغاء العمل'
            : 'إعادة التفعيل',
      )) {
        return;
      }
      final ledger = (await ref.read(repositoryProvider.future)).ledger;
      if (remove) {
        await ledger.deleteJob(job.id);
      } else {
        await ledger.setJobCancelled(job.id, next);
      }
      ref.invalidate(jobsProvider);
      ref.invalidate(materialReportProvider);
      invalidateFinancialViews(ref);
      if (mounted && remove) {
        context.pop();
      } else if (mounted) {
        ref.invalidate(jobProvider(job.id));
      }
    } catch (e) {
      if (mounted) setState(() => problem = errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('بيانات العمل')),
    body: ref
        .watch(jobProvider(widget.id))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ProblemNotice(
            e,
            retry: () => ref.invalidate(jobProvider(widget.id)),
          ),
          data: (job) {
            final client = ref
                .watch(customerProvider(job.customerId))
                .asData
                ?.value;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  job.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  job.cancelled
                      ? 'الحالة: ملغى • لا يدخل في رصيد العميل'
                      : 'الحالة: نشط',
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('العميل'),
                  subtitle: Text(client?.name ?? '…'),
                  onTap: () => context.push('/customers/${job.customerId}'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تاريخ العمل'),
                  subtitle: Text(job.date),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(job.fixed ? 'السعر الثابت' : 'المصنعية'),
                  subtitle: Text(
                    egp(
                      job.amount,
                      format: ref.watch(numberFormatProvider).asData?.value,
                    ),
                  ),
                ),
                if (!job.fixed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('إجمالي العمل'),
                    subtitle: Text(
                      egp(
                        job.total,
                        format: ref.watch(numberFormatProvider).asData?.value,
                      ),
                    ),
                  ),
                if (job.description case final text?)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('الوصف'),
                    subtitle: Text(text),
                  ),
                if (job.notes case final text?)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('ملاحظات'),
                    subtitle: Text(text),
                  ),
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => context.push('/jobs/${job.id}/edit'),
                  child: const Text('تعديل العمل'),
                ),
                if (!job.fixed)
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => context.push('/jobs/${job.id}/materials'),
                    child: const Text('خامات العمل'),
                  ),
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => context.push('/jobs/${job.id}/convert'),
                  child: Text(
                    job.fixed ? 'تحويل إلى عمل تفصيلي' : 'تحويل إلى سعر ثابت',
                  ),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => _change(job),
                  child: Text(
                    job.cancelled ? 'إعادة تفعيل العمل' : 'إلغاء العمل',
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : () => _change(job, remove: true),
                  child: const Text('حذف العمل'),
                ),
                if (busy) const Text('جارٍ تنفيذ العملية…'),
                if (problem case final text?) Text(text),
              ],
            );
          },
        ),
  );
}

class JobEditScreen extends ConsumerWidget {
  const JobEditScreen({
    this.id,
    this.customer,
    this.convert = false,
    super.key,
  });
  final int? id, customer;
  final bool convert;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = id;
    if (key == null) return JobForm(customer: customer);
    return ref
        .watch(jobProvider(key))
        .when(
          data: (job) => JobForm(initial: job, convert: convert),
          loading: () => Scaffold(
            appBar: AppBar(),
            body: const Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Scaffold(appBar: AppBar(), body: ProblemNotice(e)),
        );
  }
}

class _MaterialFields {
  final name = TextEditingController(),
      unit = TextEditingController(),
      quantity = TextEditingController(),
      price = TextEditingController();
  void dispose() {
    for (final controller in [name, unit, quantity, price]) {
      controller.dispose();
    }
  }

  MaterialDraft read() => (
    name: name.text.trim(),
    unit: unit.text.trim(),
    quantityMilli: parseQuantityMilli(quantity.text),
    unitPrice: parsePiastres(price.text, allowZero: true),
  );
}

class JobForm extends ConsumerStatefulWidget {
  const JobForm({this.initial, this.customer, this.convert = false, super.key});
  final JobRecord? initial;
  final int? customer;
  final bool convert;
  @override
  ConsumerState<JobForm> createState() => _JobFormState();
}

class _JobFormState extends ConsumerState<JobForm> {
  final form = GlobalKey<FormState>();
  late final title = TextEditingController(text: widget.initial?.title);
  late final date = TextEditingController(
    text: widget.initial?.date ?? isoDate(DateTime.now()),
  );
  late final amount = TextEditingController(
    text: widget.convert || widget.initial == null
        ? ''
        : amountInput(widget.initial!.amount),
  );
  late final description = TextEditingController(
    text: widget.initial?.description,
  );
  late final notes = TextEditingController(text: widget.initial?.notes);
  late bool fixed = widget.convert
      ? !widget.initial!.fixed
      : widget.initial?.fixed ?? false;
  late int? customer = widget.initial?.customerId ?? widget.customer;
  final materials = <_MaterialFields>[];
  bool saving = false;
  String? error;
  bool get fresh => widget.initial == null;
  bool get canAddInline => !fixed && (fresh || widget.convert);
  @override
  void dispose() {
    for (final c in [title, date, amount, description, notes]) {
      c.dispose();
    }
    for (final row in materials) {
      row.dispose();
    }
    super.dispose();
  }

  String? _validation(String? value, void Function(String) parse) {
    try {
      parse(value ?? '');
      return null;
    } catch (e) {
      return errorMessage(e);
    }
  }

  Future<void> _chooseDate() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate:
          RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date.text) &&
              (DateTime.tryParse(date.text)?.year ?? 0) >= 1
          ? DateTime.tryParse(date.text)!
          : today,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (mounted && picked != null) {
      date.text = isoDate(picked);
    }
  }

  Future<void> _save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final sum = parsePiastres(amount.text, allowZero: !fixed);
      final rows = canAddInline
          ? materials.map((row) => row.read()).toList()
          : <MaterialDraft>[];
      if (!fixed && (fresh || widget.convert)) {
        detailedJobTotal(
          sum,
          rows.map((m) => materialCost(m.quantityMilli, m.unitPrice)),
        );
      }
      if (widget.convert && fixed) {
        if (!await confirmAction(
          context,
          title: 'تحويل إلى سعر ثابت؟',
          message:
              'ستُحذف خامات العمل المرتبطة نهائيًا بعد الحفظ. لا يمكن التراجع.',
          action: 'تحويل وحذف الخامات',
        )) {
          return;
        }
      } else if (rows.any((row) => row.unitPrice == 0)) {
        if (!await confirmAction(
          context,
          title: 'سعر وحدة يساوي صفرًا',
          message: 'خامة واحدة على الأقل لا تضيف تكلفة للعمل. هل تريد الحفظ؟',
          action: 'متابعة الحفظ',
        )) {
          return;
        }
      }
      final ledger = (await ref.read(repositoryProvider.future)).ledger;
      final job = widget.initial;
      if (job == null) {
        await ledger.createJob(
          customerId: customer!,
          title: title.text,
          date: date.text,
          labor: fixed ? null : sum,
          fixed: fixed ? sum : null,
          materials: rows,
          description: optionalText(description.text),
          notes: optionalText(notes.text),
        );
      } else if (widget.convert) {
        await ledger.convertJob(
          job.id,
          labor: fixed ? null : sum,
          fixed: fixed ? sum : null,
          materials: rows,
        );
      } else {
        await ledger.updateJob(
          job.id,
          title: title.text,
          date: date.text,
          amount: sum,
          description: optionalText(description.text),
          notes: optionalText(notes.text),
        );
      }
      ref.invalidate(jobsProvider);
      ref.invalidate(materialReportProvider);
      invalidateFinancialViews(ref);
      if (job != null) ref.invalidate(jobProvider(job.id));
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) setState(() => error = errorMessage(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    Key? key,
    String? Function(String?)? validator,
    TextInputType? keyboard,
    Widget? suffix,
  }) => TextFormField(
    key: key,
    controller: controller,
    enabled: !saving,
    validator: validator,
    keyboardType: keyboard,
    decoration: InputDecoration(labelText: label, suffixIcon: suffix),
  );
  Widget _row(int index, _MaterialFields row) => Card(
    key: ObjectKey(row),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('خامة ${index + 1}'),
              IconButton(
                tooltip: 'إزالة الصف قبل الحفظ',
                onPressed: saving
                    ? null
                    : () {
                        final removed = materials[index];
                        setState(() => materials.removeAt(index));
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => removed.dispose(),
                        );
                      },
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          _field(
            row.name,
            'اسم الخامة',
            validator: (v) => requiredLimitedText(v, nameTextLimit),
          ),
          _field(
            row.unit,
            'الوحدة',
            validator: (v) => requiredLimitedText(v, unitTextLimit),
          ),
          _field(
            row.quantity,
            'الكمية',
            validator: (v) => _validation(v, parseQuantityMilli),
            keyboard: const TextInputType.numberWithOptions(decimal: true),
          ),
          _field(
            row.price,
            'سعر الوحدة (ج.م.)',
            validator: (v) =>
                _validation(v, (s) => parsePiastres(s, allowZero: true)),
            keyboard: const TextInputType.numberWithOptions(decimal: true),
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final people = fresh ? ref.watch(customersProvider('')) : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.convert
              ? 'تغيير نوع العمل'
              : fresh
              ? 'إضافة عمل'
              : 'تعديل العمل',
        ),
      ),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (people != null)
              people.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => Text(errorMessage(e)),
                data: (rows) => rows.isEmpty
                    ? TextButton(
                        onPressed: () => context.push('/customers/new'),
                        child: const Text('أضف عميلًا أولًا'),
                      )
                    : DropdownButtonFormField<int>(
                        initialValue: rows.any((r) => r.id == customer)
                            ? customer
                            : null,
                        items: [
                          for (final entry in rows)
                            DropdownMenuItem(
                              value: entry.id,
                              child: Text(entry.name),
                            ),
                        ],
                        onChanged: saving
                            ? null
                            : (value) => setState(() => customer = value),
                        validator: (value) =>
                            value == null ? 'اختر العميل' : null,
                        decoration: const InputDecoration(
                          labelText: 'العميل *',
                        ),
                      ),
              ),
            if (!widget.convert) ...[
              _field(
                title,
                'عنوان العمل *',
                key: const Key('job-title'),
                validator: (v) => requiredLimitedText(v, nameTextLimit),
              ),
              _field(
                date,
                'تاريخ العمل (YYYY-MM-DD)',
                validator: (v) => _validation(v, validateAccountingDate),
                keyboard: TextInputType.datetime,
                suffix: IconButton(
                  onPressed: saving ? null : _chooseDate,
                  icon: const Icon(Icons.calendar_month),
                ),
              ),
              _field(
                description,
                'الوصف',
                validator: (v) => limitedText(v, longTextLimit),
              ),
              _field(
                notes,
                'ملاحظات',
                validator: (v) => limitedText(v, longTextLimit),
              ),
            ],
            if (fresh)
              DropdownButtonFormField<bool>(
                key: const Key('job-type'),
                initialValue: fixed,
                items: const [
                  DropdownMenuItem(value: false, child: Text('عمل تفصيلي')),
                  DropdownMenuItem(value: true, child: Text('سعر ثابت')),
                ],
                onChanged: saving
                    ? null
                    : (choice) => setState(() => fixed = choice ?? false),
                decoration: const InputDecoration(labelText: 'نوع العمل'),
              ),
            if (widget.convert)
              Text(
                fixed
                    ? 'أدخل السعر النهائي للعمل.'
                    : 'أدخل المصنعية، وأضف الخامات اللازمة قبل الحفظ.',
              ),
            _field(
              amount,
              fixed ? 'السعر الثابت (ج.م.) *' : 'المصنعية (ج.م.) *',
              key: const Key('job-amount'),
              validator: (v) =>
                  _validation(v, (s) => parsePiastres(s, allowZero: !fixed)),
              keyboard: const TextInputType.numberWithOptions(decimal: true),
            ),
            if (canAddInline) ...[
              const SizedBox(height: 16),
              for (var i = 0; i < materials.length; i++) _row(i, materials[i]),
              TextButton.icon(
                onPressed: saving
                    ? null
                    : () => setState(() => materials.add(_MaterialFields())),
                icon: const Icon(Icons.add),
                label: const Text('إضافة خامة لهذا العمل'),
              ),
            ],
            if (error case final text?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  text,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('save-job'),
              onPressed:
                  saving || (fresh && (people?.asData?.value.isEmpty ?? true))
                  ? null
                  : _save,
              child: Text(saving ? 'جارٍ الحفظ…' : 'حفظ العمل'),
            ),
          ],
        ),
      ),
    );
  }
}
