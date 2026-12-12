import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_repository.dart';
import 'statement_queries.dart';

enum PaymentMethod { cash, bankTransfer, wallet, other }

extension PaymentMethodLabel on PaymentMethod {
  String get key => switch (this) {
    PaymentMethod.cash => 'cash',
    PaymentMethod.bankTransfer => 'bank_transfer',
    PaymentMethod.wallet => 'wallet',
    PaymentMethod.other => 'other',
  };
  String get label => switch (this) {
    PaymentMethod.cash => 'نقدي',
    PaymentMethod.bankTransfer => 'تحويل بنكي',
    PaymentMethod.wallet => 'محفظة إلكترونية',
    PaymentMethod.other => 'أخرى',
  };
}

typedef PaymentRecord = ({
  int id,
  int customerId,
  String customerName,
  int amount,
  String date,
  PaymentMethod method,
  String? notes,
});

final collectionRepositoryProvider = FutureProvider<CollectionsRepository>(
  (ref) async =>
      CollectionsRepository(await ref.watch(repositoryProvider.future)),
);
final customerBalanceProvider = FutureProvider.autoDispose
    .family<CustomerBalance, int>((ref, id) async {
      final repo = await ref.watch(collectionRepositoryProvider.future);
      return repo.statements.balanceFor(id);
    });
final balanceSummaryProvider =
    FutureProvider.autoDispose<({int receivables, int advances})>((ref) async {
      final repo = await ref.watch(repositoryProvider.future);
      return repo.db.balances();
    });
final statementProvider = FutureProvider.autoDispose
    .family<
      CustomerStatement,
      ({int customer, String start, String end, bool showCancelled})
    >((ref, args) async {
      final repo = await ref.watch(collectionRepositoryProvider.future);
      return repo.statements.statementFor(
        args.customer,
        start: args.start,
        end: args.end,
        showCancelled: args.showCancelled,
      );
    });

void invalidateFinancialViews(WidgetRef ref) {
  ref.invalidate(customerBalanceProvider);
  ref.invalidate(balanceSummaryProvider);
  ref.invalidate(statementProvider);
}

class CollectionsRepository {
  CollectionsRepository(this.repo) : statements = StatementQueries(repo.db);
  final AppRepository repo;
  final StatementQueries statements;

  PaymentRecord _read(QueryRow row) => (
    id: row.read<int>('id'),
    customerId: row.read<int>('customer_id'),
    customerName: row.read<String>('customer_name'),
    amount: row.read<int>('amount'),
    date: row.read<String>('payment_date'),
    method: PaymentMethod.values.singleWhere(
      (m) => m.key == row.read<String>('payment_method'),
    ),
    notes: row.readNullable<String>('notes'),
  );

  Future<List<PaymentRecord>> list(int? customer) async {
    final rows = await repo.db
        .customSelect(
          '''SELECT p.*,c.name customer_name FROM payments p JOIN customers c ON c.id=p.customer_id
      WHERE (?1 IS NULL OR p.customer_id=?1) ORDER BY p.payment_date DESC,p.created_at DESC,p.id DESC''',
          variables: [Variable(customer)],
        )
        .get();
    return rows.map(_read).toList();
  }

  Future<PaymentRecord> get(int id) async => _read(
    await repo.db
        .customSelect(
          'SELECT p.*,c.name customer_name FROM payments p JOIN customers c ON c.id=p.customer_id WHERE p.id=?',
          variables: [Variable(id)],
        )
        .getSingle(),
  );

  Future<int> create({
    required int customer,
    required int amount,
    required String date,
    required PaymentMethod method,
    String? notes,
  }) => repo.ledger.createPayment(
    customerId: customer,
    amount: amount,
    date: date,
    method: method.key,
    notes: notes,
  );
  Future<void> update(
    int id, {
    required int amount,
    required String date,
    required PaymentMethod method,
    String? notes,
  }) => repo.ledger.updatePayment(
    id,
    amount: amount,
    date: date,
    method: method.key,
    notes: notes,
  );
  Future<void> delete(int id) => repo.ledger.deletePayment(id);
}
