import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/app_repository.dart';
import '../../core/utils/money.dart';
import '../../core/database/collections_repository.dart';
import '../payments/payment_screens.dart' show paymentListProvider;
import '../statements/statement_screens.dart' show CustomerBalanceNotice;
import '../../shared/form_helpers.dart';
import '../../core/utils/text_limits.dart';
import '../materials/material_screens.dart' show materialReportProvider;

final customersProvider = FutureProvider.autoDispose
    .family<List<CustomerRecord>, String>(
      (ref, search) async =>
          (await ref.watch(repositoryProvider.future)).customers(search),
    );
final customerProvider = FutureProvider.autoDispose.family<CustomerRecord, int>(
  (ref, id) async => (await ref.watch(repositoryProvider.future)).customer(id),
);

class CustomerListScreen extends ConsumerStatefulWidget {
  const CustomerListScreen({super.key});
  @override
  ConsumerState<CustomerListScreen> createState() => _CustomerListScreenState();
}

class _CustomerListScreenState extends ConsumerState<CustomerListScreen> {
  String search = '';
  @override
  Widget build(BuildContext context) {
    final result = ref.watch(customersProvider(search));
    return Scaffold(
      appBar: AppBar(title: const Text('العملاء')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-customer'),
        onPressed: () => context.push('/customers/new'),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('إضافة عميل'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              key: const Key('customer-search'),
              onChanged: (value) => setState(() => search = value),
              decoration: const InputDecoration(
                labelText: 'بحث بالاسم أو الهاتف',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: result.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ProblemNotice(
                e,
                retry: () => ref.invalidate(customersProvider(search)),
              ),
              data: (records) => records.isEmpty
                  ? Center(
                      child: Text(
                        search.trim().isEmpty
                            ? 'لا يوجد عملاء بعد. أضف عميلك الأول.'
                            : 'لا توجد نتائج للبحث.',
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                      itemCount: records.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final entry = records[i];
                        return ListTile(
                          title: Text(entry.name),
                          subtitle: entry.phone == null
                              ? null
                              : Text(
                                  entry.phone!,
                                  textDirection: TextDirection.ltr,
                                  textAlign: TextAlign.right,
                                ),
                          trailing: const Icon(Icons.chevron_left),
                          onTap: () => context.push('/customers/${entry.id}'),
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

class CustomerDetailScreen extends ConsumerStatefulWidget {
  const CustomerDetailScreen(this.id, {super.key});
  final int id;
  @override
  ConsumerState<CustomerDetailScreen> createState() =>
      _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends ConsumerState<CustomerDetailScreen> {
  bool busy = false;
  String? problem;
  Future<void> _delete() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (!await confirmAction(
        context,
        title: 'حذف العميل نهائيًا؟',
        message:
            'سيتم حذف العميل وكل أعماله وخاماته وتحصيلاته نهائيًا. لا يمكن التراجع.',
        action: 'حذف نهائي',
      )) {
        return;
      }
      await (await ref.read(
        repositoryProvider.future,
      )).ledger.deleteCustomer(widget.id);
      ref.invalidate(customersProvider);
      ref.invalidate(materialReportProvider);
      ref.invalidate(paymentListProvider);
      invalidateFinancialViews(ref);
      if (mounted) context.go('/customers');
    } catch (e) {
      if (mounted) setState(() => problem = errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('بيانات العميل')),
    body: ref
        .watch(customerProvider(widget.id))
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ProblemNotice(
            e,
            retry: () => ref.invalidate(customerProvider(widget.id)),
          ),
          data: (customer) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                customer.name,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              CustomerBalanceNotice(customer.id),
              if (customer.phone case final phone?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('الهاتف'),
                  subtitle: Text(
                    phone,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                  ),
                ),
              if (customer.address case final address?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('العنوان'),
                  subtitle: Text(address),
                ),
              if (customer.notes case final notes?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('ملاحظات'),
                  subtitle: Text(notes),
                ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: busy
                    ? null
                    : () => context.push('/jobs?customer=${customer.id}'),
                icon: const Icon(Icons.work_outline),
                label: const Text('أعمال العميل'),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => context.push('/customers/${customer.id}/edit'),
                child: const Text('تعديل العميل'),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => context.push('/payments?customer=${customer.id}'),
                child: const Text('تحصيلات العميل'),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => context.push('/customers/${customer.id}/statement'),
                child: const Text('كشف حساب العميل'),
              ),
              TextButton(
                onPressed: busy ? null : _delete,
                child: const Text('حذف العميل'),
              ),
              if (busy) const Text('جارٍ تنفيذ العملية…'),
              if (problem case final message?) Text(message),
            ],
          ),
        ),
  );
}

class CustomerEditScreen extends ConsumerWidget {
  const CustomerEditScreen({this.id, super.key});
  final int? id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = id;
    if (value == null) return const CustomerForm();
    return ref
        .watch(customerProvider(value))
        .when(
          data: (record) => CustomerForm(initial: record),
          loading: () => Scaffold(
            appBar: AppBar(title: const Text('تعديل العميل')),
            body: const Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Scaffold(
            appBar: AppBar(title: const Text('تعديل العميل')),
            body: ProblemNotice(e),
          ),
        );
  }
}

class CustomerForm extends ConsumerStatefulWidget {
  const CustomerForm({this.initial, super.key});
  final CustomerRecord? initial;
  @override
  ConsumerState<CustomerForm> createState() => _CustomerFormState();
}

class _CustomerFormState extends ConsumerState<CustomerForm> {
  final form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.initial?.name);
  late final phone = TextEditingController(text: widget.initial?.phone);
  late final address = TextEditingController(text: widget.initial?.address);
  late final notes = TextEditingController(text: widget.initial?.notes);
  bool saving = false;
  String? error;
  @override
  void dispose() {
    for (final c in [name, phone, address, notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final ledger = (await ref.read(repositoryProvider.future)).ledger;
      final existing = widget.initial;
      if (existing == null) {
        await ledger.createCustomer(
          name: name.text,
          phone: optionalText(phone.text),
          address: optionalText(address.text),
          notes: optionalText(notes.text),
        );
      } else {
        await ledger.updateCustomer(
          existing.id,
          name: name.text,
          phone: optionalText(phone.text),
          address: optionalText(address.text),
          notes: optionalText(notes.text),
        );
        ref.invalidate(customerProvider(existing.id));
        ref.invalidate(paymentListProvider);
      }
      ref.invalidate(customersProvider);
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) setState(() => error = errorMessage(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.initial == null ? 'إضافة عميل' : 'تعديل العميل'),
    ),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextFormField(
            key: const Key('customer-name'),
            controller: name,
            enabled: !saving,
            validator: (v) => requiredLimitedText(v, nameTextLimit),
            decoration: const InputDecoration(labelText: 'اسم العميل *'),
          ),
          TextFormField(
            key: const Key('customer-phone'),
            controller: phone,
            enabled: !saving,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'الهاتف'),
            validator: (v) {
              try {
                normalizePhone(optionalText(v ?? ''));
                return null;
              } catch (e) {
                return errorMessage(e);
              }
            },
          ),
          TextFormField(
            controller: address,
            enabled: !saving,
            validator: (v) => limitedText(v, addressTextLimit),
            decoration: const InputDecoration(labelText: 'العنوان'),
          ),
          TextFormField(
            controller: notes,
            enabled: !saving,
            maxLines: 3,
            validator: (v) => limitedText(v, longTextLimit),
            decoration: const InputDecoration(labelText: 'ملاحظات'),
          ),
          if (error case final message?)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                message,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('save-customer'),
            onPressed: saving ? null : _save,
            child: Text(saving ? 'جارٍ الحفظ…' : 'حفظ العميل'),
          ),
        ],
      ),
    ),
  );
}
