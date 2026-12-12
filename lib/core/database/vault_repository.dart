import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/money.dart';
import 'app_repository.dart';
import 'ledger_store.dart';

final vaultRepositoryProvider = FutureProvider<VaultRepository>(
  (ref) async => VaultRepository(await ref.watch(repositoryProvider.future)),
);

enum VaultKind { deposit, withdrawal }

extension VaultKindDisplay on VaultKind {
  String get label => this == VaultKind.deposit ? 'إيداع' : 'سحب';
  List<String> get categories => this == VaultKind.deposit
      ? vaultDepositCategories
      : vaultWithdrawalCategories;
}

typedef VaultMovement = ({
  int id,
  VaultKind kind,
  int amount,
  String date,
  String? category,
  String? description,
  String? notes,
});
typedef VaultFilter = ({
  String? start,
  String? end,
  VaultKind? kind,
  String? categoryKey,
  bool uncategorized,
});
const allVaultMovements = (
  start: null,
  end: null,
  kind: null,
  categoryKey: null,
  uncategorized: false,
);
typedef VaultGroup = ({
  VaultKind kind,
  String? category,
  int amount,
  int count,
});
typedef VaultReport = ({
  int deposits,
  int withdrawals,
  int balance,
  List<VaultGroup> groups,
  List<VaultMovement> movements,
});

class VaultRepository {
  VaultRepository(this.app);
  final AppRepository app;
  Future<int> balance() => app.db.vaultBalance();

  VaultMovement _row(QueryRow row) => (
    id: row.read<int>('id'),
    kind: VaultKind.values.byName(row.read<String>('type')),
    amount: row.read<int>('amount'),
    date: row.read<String>('transaction_date'),
    category: row.readNullable<String>('category'),
    description: row.readNullable<String>('description'),
    notes: row.readNullable<String>('notes'),
  );

  Future<VaultMovement> get(int id) async => _row(
    await app.db
        .customSelect(
          'SELECT * FROM vault_transactions WHERE id=?',
          variables: [Variable(id)],
        )
        .getSingle(),
  );

  Future<List<VaultMovement>> movements([
    VaultFilter filter = allVaultMovements,
  ]) async {
    _validateRange(filter);
    final rows = await app.db
        .customSelect(
          'SELECT * FROM vault_transactions $_where ORDER BY transaction_date DESC,created_at DESC,id DESC',
          variables: _parameters(filter),
        )
        .get();
    return rows.map(_row).toList();
  }

  static const _where =
      '''WHERE (?1 IS NULL OR transaction_date>=?1) AND (?2 IS NULL OR transaction_date<=?2)
    AND (?3 IS NULL OR type=?3) AND (?4 IS NULL OR category_normalized=?4)
    AND (?5=0 OR category_normalized IS NULL)''';
  List<Variable> _parameters(VaultFilter f) => [
    Variable(f.start),
    Variable(f.end),
    Variable(f.kind?.name),
    Variable(f.categoryKey),
    Variable(f.uncategorized ? 1 : 0),
  ];
  void _validateRange(VaultFilter f) {
    if (f.start case final start?) validateAccountingDate(start);
    if (f.end case final end?) validateAccountingDate(end);
    if (f.start != null && f.end != null && f.start!.compareTo(f.end!) > 0) {
      throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
    }
  }

  Future<({int deposits, int withdrawals, int balance})> _totals(
    VaultFilter filter,
  ) async {
    final row = await app.db.customSelect(
      '''SELECT COALESCE(SUM(CASE WHEN type='deposit' THEN amount ELSE 0 END),0) deposits,
      COALESCE(SUM(CASE WHEN type='withdrawal' THEN amount ELSE 0 END),0) withdrawals FROM vault_transactions $_where''',
      variables: _parameters(filter),
    ).getSingle();
    final deposits = row.read<int>('deposits'),
        withdrawals = row.read<int>('withdrawals');
    return (
      deposits: deposits,
      withdrawals: withdrawals,
      balance: checkedSubtract(deposits, withdrawals),
    );
  }

  Future<VaultReport> report(VaultFilter filter) => app.db.financial(
    () => app.db.transaction(() async {
      _validateRange(filter);
      final totals = await _totals(filter);
      final rows = await app.db.customSelect(
        '''WITH eligible AS (SELECT * FROM vault_transactions $_where),
      groups AS (SELECT type,category_normalized, MIN(id) representative_id,SUM(amount) amount,COUNT(*) n FROM eligible GROUP BY type,category_normalized)
      SELECT g.type,e.category,g.amount,g.n FROM groups g JOIN eligible e ON e.id=g.representative_id ORDER BY g.type,g.category_normalized''',
        variables: _parameters(filter),
      ).get();
      return (
        deposits: totals.deposits,
        withdrawals: totals.withdrawals,
        balance: totals.balance,
        groups: [
          for (final row in rows)
            (
              kind: VaultKind.values.byName(row.read<String>('type')),
              category: row.readNullable<String>('category'),
              amount: row.read<int>('amount'),
              count: row.read<int>('n'),
            ),
        ],
        movements: await movements(filter),
      );
    }),
  );

  Future<int> create({
    required VaultKind kind,
    required int amount,
    required String date,
    String? category,
    String? description,
    String? notes,
  }) => app.ledger.createVaultEntry(
    type: kind.name,
    amount: amount,
    date: date,
    category: category,
    description: description,
    notes: notes,
  );
  Future<void> update(
    int id, {
    required int amount,
    required String date,
    String? category,
    String? description,
    String? notes,
  }) => app.ledger.updateVaultEntry(
    id,
    amount: amount,
    date: date,
    category: category,
    description: description,
    notes: notes,
  );
  Future<void> delete(int id) => app.ledger.deleteVaultEntry(id);
}
