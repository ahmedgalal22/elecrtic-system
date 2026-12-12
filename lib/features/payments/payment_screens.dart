import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/app_repository.dart';
import '../../core/database/collections_repository.dart';
import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../../core/utils/text_limits.dart';
import '../customers/customer_screens.dart';

final paymentListProvider = FutureProvider.autoDispose
    .family<List<PaymentRecord>, int?>(
      (ref, id) async =>
          (await ref.watch(collectionRepositoryProvider.future)).list(id),
    );
final paymentProvider = FutureProvider.autoDispose.family<PaymentRecord, int>(
  (ref, id) async =>
      (await ref.watch(collectionRepositoryProvider.future)).get(id),
);

class PaymentListScreen extends ConsumerWidget {
  const PaymentListScreen({this.customer, super.key});
  final int? customer;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final format = ref.watch(numberFormatProvider).asData?.value;
    return Scaffold(
      appBar: AppBar(
        title: Text(customer == null ? 'التحصيلات' : 'تحصيلات العميل'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-payment'),
        onPressed: () => context.push(
          customer == null
              ? '/payments/new'
              : '/payments/new?customer=$customer',
        ),
        icon: const Icon(Icons.add),
        label: const Text('تسجيل تحصيل'),
      ),
      body: ref
          .watch(paymentListProvider(customer))
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ProblemNotice(
              e,
              retry: () => ref.invalidate(paymentListProvider(customer)),
            ),
            data: (rows) => rows.isEmpty
                ? const Center(child: Text('لا توجد تحصيلات.'))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final row = rows[i];
                      return ListTile(
                        title: Text(row.customerName),
                        subtitle: Text('${row.date} • ${row.method.label}'),
                        trailing: Text(egp(row.amount, format: format)),
                        onTap: () => context.push('/payments/${row.id}'),
                      );
                    },
                  ),
          ),
    );
  }
}

class PaymentEditScreen extends ConsumerWidget {
  const PaymentEditScreen({this.id, this.customer, super.key});
  final int? id, customer;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = id;
    if (value == null) return PaymentForm(customer: customer);
    return ref
        .watch(paymentProvider(value))
        .when(
          data: (row) => PaymentForm(initial: row),
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (e, _) => Scaffold(
            appBar: AppBar(title: const Text('التحصيل')),
            body: ProblemNotice(e),
          ),
        );
  }
}

class PaymentForm extends ConsumerStatefulWidget {
  const PaymentForm({this.initial, this.customer, super.key});
  final PaymentRecord? initial;
  final int? customer;
  @override
  ConsumerState<PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends ConsumerState<PaymentForm> {
  final form = GlobalKey<FormState>();
  late final amount = TextEditingController(
        text: widget.initial == null ? '' : amountInput(widget.initial!.amount),
      ),
      date = TextEditingController(
        text: widget.initial?.date ?? isoDate(DateTime.now()),
      ),
      notes = TextEditingController(text: widget.initial?.notes);
  late int? customer = widget.initial?.customerId ?? widget.customer;
  late PaymentMethod method = widget.initial?.method ?? PaymentMethod.cash;
  bool busy = false;
  String? issue;
  @override
  void dispose() {
    for (final c in [amount, date, notes]) {
      c.dispose();
    }
    super.dispose();
  }

  String? validate(String? value, void Function(String) parser) {
    try {
      parser(value ?? '');
      return null;
    } catch (e) {
      return errorMessage(e);
    }
  }

  Future<void> selectDate() async {
    final value = DateTime.tryParse(date.text);
    final picked = await showDatePicker(
      context: context,
      initialDate: value != null && value.year >= 1 && value.year <= 9999
          ? value
          : DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (picked != null && mounted) date.text = isoDate(picked);
  }

  Future<void> submit({bool delete = false}) async {
    if (busy || (!delete && !form.currentState!.validate())) return;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      final row = widget.initial;
      if (delete &&
          !await confirmAction(
            context,
            title: 'حذف التحصيل نهائيًا؟',
            message: 'سيُحذف التحصيل ويعاد حساب رصيد العميل. لن تتغيّر الخزنة.',
            action: 'حذف نهائي',
          )) {
        return;
      }
      final repo = await ref.read(collectionRepositoryProvider.future);
      if (delete) {
        await repo.delete(row!.id);
      } else if (row == null) {
        await repo.create(
          customer: customer!,
          amount: parsePiastres(amount.text),
          date: date.text,
          method: method,
          notes: optionalText(notes.text),
        );
      } else {
        await repo.update(
          row.id,
          amount: parsePiastres(amount.text),
          date: date.text,
          method: method,
          notes: optionalText(notes.text),
        );
      }
      if (mounted) {
        ref.invalidate(paymentListProvider);
        if (row != null) ref.invalidate(paymentProvider(row.id));
        invalidateFinancialViews(ref);
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => issue = errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.initial;
    final people = row == null ? ref.watch(customersProvider('')) : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(row == null ? 'تسجيل تحصيل' : 'تعديل التحصيل'),
      ),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (row != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('العميل'),
                subtitle: Text(row.customerName),
              ),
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
                        key: const Key('payment-customer'),
                        initialValue: rows.any((e) => e.id == customer)
                            ? customer
                            : null,
                        items: [
                          for (final person in rows)
                            DropdownMenuItem(
                              value: person.id,
                              child: Text(person.name),
                            ),
                        ],
                        onChanged: busy
                            ? null
                            : (value) => setState(() => customer = value),
                        validator: (value) =>
                            value == null ? 'اختر العميل' : null,
                        decoration: const InputDecoration(
                          labelText: 'العميل *',
                        ),
                      ),
              ),
            TextFormField(
              key: const Key('payment-amount'),
              controller: amount,
              enabled: !busy,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'المبلغ (ج.م.) *'),
              validator: (value) => validate(value, (s) {
                if (parsePiastres(s, allowZero: true) == 0) {
                  throw const FormatException(
                    'يجب أن يكون مبلغ التحصيل أكبر من صفر',
                  );
                }
              }),
            ),
            TextFormField(
              key: const Key('payment-date'),
              controller: date,
              enabled: !busy,
              validator: (value) => validate(value, validateAccountingDate),
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText: 'تاريخ التحصيل (YYYY-MM-DD)',
                suffixIcon: IconButton(
                  onPressed: busy ? null : selectDate,
                  icon: const Icon(Icons.calendar_month),
                ),
              ),
            ),
            DropdownButtonFormField<PaymentMethod>(
              key: const Key('payment-method'),
              initialValue: method,
              items: [
                for (final m in PaymentMethod.values)
                  DropdownMenuItem(value: m, child: Text(m.label)),
              ],
              onChanged: busy
                  ? null
                  : (value) => setState(() => method = value ?? method),
              decoration: const InputDecoration(labelText: 'وسيلة التحصيل'),
            ),
            TextFormField(
              controller: notes,
              enabled: !busy,
              maxLines: 3,
              validator: (v) => limitedText(v, longTextLimit),
              decoration: const InputDecoration(labelText: 'ملاحظات'),
            ),
            if (issue case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('save-payment'),
              onPressed:
                  busy ||
                      (row == null && (people?.asData?.value.isEmpty ?? true))
                  ? null
                  : submit,
              child: Text(busy ? 'جارٍ الحفظ…' : 'حفظ التحصيل'),
            ),
            if (row != null)
              TextButton(
                onPressed: busy ? null : () => submit(delete: true),
                child: const Text('حذف التحصيل'),
              ),
          ],
        ),
      ),
    );
  }
}
