import 'package:drift/drift.dart';

import '../utils/money.dart';
import 'app_database.dart';

enum BalanceStatus { due, advance, balanced, noFinancialMovements }

enum MovementKind { job, payment }

typedef CustomerBalance = ({int balance, BalanceStatus status});
typedef StatementLine = ({
  int id,
  MovementKind kind,
  String date,
  int createdAt,
  String label,
  bool cancelled,
  int amount,
  int runningBalance,
});
typedef CustomerStatement = ({
  int openingBalance,
  int closingBalance,
  List<StatementLine> lines,
});

class StatementQueries {
  StatementQueries(this.db);
  final AppDatabase db;

  Future<CustomerBalance> balanceFor(int customerId) => db.financial(() async {
    final row = await db
        .customSelect(
          'SELECT balance,active_job_count,payment_count FROM customer_balances WHERE customer_id=?',
          variables: [Variable(customerId)],
        )
        .getSingle();
    final value = row.readNullable<int>('balance');
    if (value == null) throw StateError('Invalid job total');
    return (
      balance: value,
      status: value > 0
          ? BalanceStatus.due
          : value < 0
          ? BalanceStatus.advance
          : row.read<int>('active_job_count') == 0 &&
                row.read<int>('payment_count') == 0
          ? BalanceStatus.noFinancialMovements
          : BalanceStatus.balanced,
    );
  });

  Future<CustomerStatement> statementFor(
    int customerId, {
    required String start,
    required String end,
    bool showCancelled = true,
  }) => db.financial(
    () => db.transaction(() async {
      validateAccountingDate(start);
      validateAccountingDate(end);
      if (start.compareTo(end) > 0) {
        throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
      }
      final opening = await db
          .customSelect(
            '''SELECT
      COALESCE((SELECT SUM(total) FROM job_totals WHERE customer_id=?1 AND status='active' AND job_date<?2),0) jobs,
      COALESCE((SELECT SUM(amount) FROM payments WHERE customer_id=?1 AND payment_date<?2),0) payments,
      EXISTS(SELECT 1 FROM job_totals WHERE customer_id=?1 AND status='active' AND job_date<?2 AND (total IS NULL OR total<=0)) invalid
      ''',
            variables: [Variable(customerId), Variable(start)],
          )
          .getSingle();
      if (opening.read<int>('invalid') != 0) {
        throw StateError('Invalid opening job total');
      }
      final beginning = checkedSubtract(
        opening.read<int>('jobs'),
        opening.read<int>('payments'),
      );
      final movements = await db
          .customSelect(
            '''SELECT t.id,0 kind,t.job_date account_date,t.created_at,t.status='cancelled' cancelled,t.total amount,j.title label
      FROM job_totals t JOIN jobs j ON j.id=t.id WHERE t.customer_id=?1 AND t.job_date BETWEEN ?2 AND ?3 AND (?4=1 OR t.status='active')
      UNION ALL
      SELECT id,1 kind,payment_date account_date,created_at,0 cancelled,amount,payment_method label
      FROM payments WHERE customer_id=?1 AND payment_date BETWEEN ?2 AND ?3
      ORDER BY account_date,created_at,id,kind''',
            variables: [
              Variable(customerId),
              Variable(start),
              Variable(end),
              Variable(showCancelled ? 1 : 0),
            ],
          )
          .get();
      var running = beginning;
      final lines = <StatementLine>[];
      for (final row in movements) {
        final kind = row.read<int>('kind') == 0
            ? MovementKind.job
            : MovementKind.payment;
        final cancelled = row.read<int>('cancelled') == 1;
        final amount = row.readNullable<int>('amount');
        if (amount == null || amount <= 0) {
          throw StateError('Invalid statement amount');
        }
        if (!cancelled) {
          running = kind == MovementKind.job
              ? checkedAdd(running, amount)
              : checkedSubtract(running, amount);
        }
        lines.add((
          id: row.read<int>('id'),
          kind: kind,
          date: row.read<String>('account_date'),
          createdAt: row.read<int>('created_at'),
          label: row.read<String>('label'),
          cancelled: cancelled,
          amount: amount,
          runningBalance: running,
        ));
      }
      return (
        openingBalance: beginning,
        closingBalance: running,
        lines: List<StatementLine>.unmodifiable(lines),
      );
    }),
  );
}
