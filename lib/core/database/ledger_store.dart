import 'package:drift/drift.dart';

import '../utils/money.dart';
import '../utils/text_limits.dart';
import 'app_database.dart';

const vaultDepositCategories = [
  'دخل العمل',
  'دخل إضافي',
  'استرداد مبلغ',
  'هدايا',
  'أخرى',
];
const vaultWithdrawalCategories = [
  'المعيشة',
  'الطعام والشراب',
  'المواصلات',
  'فواتير والتزامات',
  'مساعدات وطلبات',
  'الصحة',
  'مشتريات شخصية',
  'ادخار أو استثمار',
  'تطوير الدخل',
  'طوارئ',
  'أخرى',
];

class VaultCategoryMismatch extends ArgumentError {
  VaultCategoryMismatch() : super('التصنيف لا يناسب نوع الحركة');
}

typedef MaterialDraft = ({
  String name,
  String unit,
  int quantityMilli,
  int unitPrice,
});

/// Central transactional write path. Presentation code must use this API rather
/// than issuing writes directly. SQL constraints are a second line of defense.
class LedgerStore {
  LedgerStore(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final AppDatabase db;
  final DateTime Function() _clock;
  int get _now => _clock().toUtc().millisecondsSinceEpoch;

  Future<int> _insert(String sql, List<Object?> arguments) =>
      db.customInsert(sql, variables: _args(arguments));
  Future<int> _update(String sql, List<Object?> arguments) =>
      db.customUpdate(sql, variables: _args(arguments));
  static List<Variable> _args(List<Object?> args) => [
    for (final arg in args) Variable(arg),
  ];

  Future<T> _atomic<T>(Future<T> Function() action) =>
      db.financial(() => db.transaction(action));

  String _requiredText(String value, String field) {
    if (value.trim().isEmpty) throw ArgumentError.value(value, field);
    return value;
  }

  /// Rejects over-limit text at the write path as well as in the forms, so no
  /// screen can store a value the backup validator would refuse.
  void _limit(String? value, int limit) => validateTextLength(value, limit);

  Future<int> createCustomer({
    required String name,
    String? phone,
    String? address,
    String? notes,
  }) async {
    _requiredText(name, 'name');
    _limit(name, nameTextLimit);
    _limit(address, addressTextLimit);
    _limit(notes, longTextLimit);
    final normalizedPhone = normalizePhone(phone);
    return _atomic(() async {
      final now = _now;
      return _insert(
        'INSERT INTO customers(name,name_normalized,phone,phone_normalized,address,notes,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?)',
        [
          name,
          normalizeArabic(name),
          phone,
          normalizedPhone,
          address,
          notes,
          now,
          now,
        ],
      );
    });
  }

  Future<void> updateCustomer(
    int id, {
    required String name,
    String? phone,
    String? address,
    String? notes,
  }) => _atomic(() async {
    _requiredText(name, 'name');
    _limit(name, nameTextLimit);
    _limit(address, addressTextLimit);
    _limit(notes, longTextLimit);
    await _update(
      'UPDATE customers SET name=?,name_normalized=?,phone=?,phone_normalized=?,address=?,notes=?,updated_at=? WHERE id=?',
      [
        name,
        normalizeArabic(name),
        phone,
        normalizePhone(phone),
        address,
        notes,
        _now,
        id,
      ],
    );
  });

  Future<int> createJob({
    required int customerId,
    required String title,
    required String date,
    int? labor,
    int? fixed,
    List<MaterialDraft> materials = const [],
    String? description,
    String? notes,
  }) => _atomic(() async {
    _requiredText(title, 'title');
    _limit(title, nameTextLimit);
    _limit(description, longTextLimit);
    _limit(notes, longTextLimit);
    validateAccountingDate(date);
    _validateJob(labor, fixed, materials);
    final now = _now;
    final id = await _insert(
      '''INSERT INTO jobs(customer_id,title,title_normalized,job_date,calculation_type,status,labor_amount,fixed_amount,description,notes,created_at,updated_at) VALUES (?,?,?,?,?,'active',?,?,?,?,?,?)''',
      [
        customerId,
        title,
        normalizeArabic(title),
        date,
        fixed == null ? 'detailed' : 'fixed',
        labor,
        fixed,
        description,
        notes,
        now,
        now,
      ],
    );
    for (final draft in materials) {
      await _insertMaterial(id, draft, now);
    }
    await db.balances();
    return id;
  });

  void _validateJob(int? labor, int? fixed, List<MaterialDraft> materials) {
    if (fixed != null && labor == null && materials.isEmpty) {
      validateAmount(fixed);
      return;
    }
    if (fixed == null && labor != null) {
      detailedJobTotal(
        labor,
        materials.map(
          (draft) => materialCost(draft.quantityMilli, draft.unitPrice),
        ),
      );
      return;
    }
    throw ArgumentError(
      'Invalid combination of labour, fixed amount and materials',
    );
  }

  Future<int> _insertMaterial(int jobId, MaterialDraft draft, int now) {
    _requiredText(draft.name, 'name');
    _limit(draft.name, nameTextLimit);
    _requiredText(draft.unit, 'unit');
    _limit(draft.unit, unitTextLimit);
    return _insert(
      'INSERT INTO materials(job_id,name,name_normalized,quantity_milli,unit,unit_price,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?)',
      [
        jobId,
        draft.name,
        normalizeArabic(draft.name),
        draft.quantityMilli,
        draft.unit,
        draft.unitPrice,
        now,
        now,
      ],
    );
  }

  Future<int> addMaterial(int jobId, MaterialDraft draft) => _atomic(() async {
    final job = await db
        .customSelect(
          'SELECT calculation_type FROM jobs WHERE id=?',
          variables: [Variable(jobId)],
        )
        .getSingle();
    if (job.read<String>('calculation_type') == 'fixed') {
      throw const FormatException('العمل بسعر ثابت لا يقبل الخامات');
    }
    final cost = materialCost(draft.quantityMilli, draft.unitPrice);
    final before = await db.jobTotal(jobId);
    if (cost > maxAmount - before) throw jobLimit;
    final id = await _insertMaterial(jobId, draft, _now);
    await db.balances();
    return id;
  });

  Future<({int jobId, int cost})> _storedMaterial(int id) async {
    final row = await db
        .customSelect(
          'SELECT job_id,quantity_milli,unit_price FROM materials WHERE id=?',
          variables: [Variable(id)],
        )
        .getSingle();
    return (
      jobId: row.read<int>('job_id'),
      cost: materialCost(
        row.read<int>('quantity_milli'),
        row.read<int>('unit_price'),
      ),
    );
  }

  Future<void> updateMaterial(int id, MaterialDraft draft) => _atomic(() async {
    final existing = await _storedMaterial(id);
    final before = await db.jobTotal(existing.jobId);
    final newCost = materialCost(draft.quantityMilli, draft.unitPrice);
    detailedJobTotal(checkedSubtract(before, existing.cost), [newCost]);
    await _update(
      'UPDATE materials SET name=?,name_normalized=?,quantity_milli=?,unit=?,unit_price=?,updated_at=? WHERE id=?',
      [
        draft.name,
        normalizeArabic(draft.name),
        draft.quantityMilli,
        draft.unit,
        draft.unitPrice,
        _now,
        id,
      ],
    );
    await db.balances();
  });

  Future<void> deleteMaterial(int id) => _atomic(() async {
    final existing = await _storedMaterial(id);
    final before = await db.jobTotal(existing.jobId);
    detailedJobTotal(checkedSubtract(before, existing.cost), const []);
    await _update('DELETE FROM materials WHERE id=?', [id]);
    await db.balances();
  });

  Future<void> changeLabor(int jobId, int labor) => _atomic(() async {
    validateAmount(labor, allowZero: true);
    if (await _update(
          "UPDATE jobs SET labor_amount=?, updated_at=? WHERE id=? AND calculation_type='detailed'",
          [labor, _now, jobId],
        ) !=
        1) {
      throw StateError('Detailed job not found');
    }
    await db.jobTotal(jobId);
    await db.balances();
  });

  Future<void> convertJob(
    int jobId, {
    int? labor,
    int? fixed,
    List<MaterialDraft> materials = const [],
  }) => _atomic(() async {
    _validateJob(labor, fixed, materials);
    final now = _now;
    if (fixed != null) {
      await _update('DELETE FROM materials WHERE job_id=?', [jobId]);
      if (await _update(
            "UPDATE jobs SET calculation_type='fixed',labor_amount=NULL,fixed_amount=?,updated_at=? WHERE id=? AND calculation_type='detailed'",
            [fixed, now, jobId],
          ) !=
          1) {
        throw StateError('Detailed job not found');
      }
    } else {
      if (await _update(
            "UPDATE jobs SET calculation_type='detailed',fixed_amount=NULL,labor_amount=?,updated_at=? WHERE id=? AND calculation_type='fixed'",
            [labor, now, jobId],
          ) !=
          1) {
        throw StateError('Fixed job not found');
      }
      for (final draft in materials) {
        await _insertMaterial(jobId, draft, now);
      }
    }
    await db.jobTotal(jobId);
    await db.balances();
  });

  Future<void> updateJobDetails(
    int id, {
    required String title,
    required String date,
    String? description,
    String? notes,
  }) => _atomic(() async {
    _requiredText(title, 'title');
    _limit(title, nameTextLimit);
    _limit(description, longTextLimit);
    _limit(notes, longTextLimit);
    validateAccountingDate(date);
    await db.jobTotal(id);
    await _update(
      'UPDATE jobs SET title=?,title_normalized=?,job_date=?,description=?,notes=?,updated_at=? WHERE id=?',
      [title, normalizeArabic(title), date, description, notes, _now, id],
    );
    await db.balances();
  });

  Future<void> updateJob(
    int id, {
    required String title,
    required String date,
    required int amount,
    String? description,
    String? notes,
  }) => _atomic(() async {
    _requiredText(title, 'title');
    _limit(title, nameTextLimit);
    _limit(description, longTextLimit);
    _limit(notes, longTextLimit);
    validateAccountingDate(date);
    final job = await db
        .customSelect(
          'SELECT calculation_type FROM jobs WHERE id=?',
          variables: [Variable(id)],
        )
        .getSingle();
    final fixed = job.read<String>('calculation_type') == 'fixed';
    validateAmount(amount, allowZero: !fixed);
    await _update(
      'UPDATE jobs SET title=?,title_normalized=?,job_date=?,description=?,notes=?,labor_amount=?,fixed_amount=?,updated_at=? WHERE id=?',
      [
        title,
        normalizeArabic(title),
        date,
        description,
        notes,
        fixed ? null : amount,
        fixed ? amount : null,
        _now,
        id,
      ],
    );
    await db.jobTotal(id);
    await db.balances();
  });

  Future<void> changeFixedAmount(int id, int amount) => _atomic(() async {
    validateAmount(amount);
    if (await _update(
          "UPDATE jobs SET fixed_amount=?,updated_at=? WHERE id=? AND calculation_type='fixed'",
          [amount, _now, id],
        ) !=
        1) {
      throw StateError('Fixed job not found');
    }
    await db.balances();
  });

  Future<void> setJobCancelled(int id, bool cancelled) => _atomic(() async {
    await db.jobTotal(id);
    await _update('UPDATE jobs SET status=?,updated_at=? WHERE id=?', [
      cancelled ? 'cancelled' : 'active',
      _now,
      id,
    ]);
    await db.balances();
  });

  Future<int> createPayment({
    required int customerId,
    required int amount,
    required String date,
    required String method,
    String? notes,
  }) => _atomic(() async {
    validateAccountingDate(date);
    validateAmount(amount);
    _limit(notes, longTextLimit);
    final now = _now;
    final id = await _insert(
      'INSERT INTO payments(customer_id,amount,payment_date,payment_method,notes,created_at,updated_at) VALUES (?,?,?,?,?,?,?)',
      [customerId, amount, date, method, notes, now, now],
    );
    await db.balances();
    return id;
  });

  Future<void> updatePayment(
    int id, {
    required int amount,
    required String date,
    required String method,
    String? notes,
  }) => _atomic(() async {
    validateAccountingDate(date);
    validateAmount(amount);
    await _update(
      'UPDATE payments SET amount=?,payment_date=?,payment_method=?,notes=?,updated_at=? WHERE id=?',
      [amount, date, method, notes, _now, id],
    );
    await db.balances();
  });

  Future<void> deletePayment(int id) => _atomic(() async {
    await _update('DELETE FROM payments WHERE id=?', [id]);
    await db.balances();
  });

  Future<void> deleteJob(int id) => _atomic(() async {
    await _deleteJob(id);
    await db.balances();
  });

  Future<void> _deleteJob(int id) async {
    await _update('DELETE FROM materials WHERE job_id=?', [id]);
    await _update('DELETE FROM jobs WHERE id=?', [id]);
  }

  Future<void> deleteCustomer(int id) => _atomic(() async {
    await _update(
      'DELETE FROM materials WHERE job_id IN (SELECT id FROM jobs WHERE customer_id=?)',
      [id],
    );
    await _update('DELETE FROM jobs WHERE customer_id=?', [id]);
    await _update('DELETE FROM payments WHERE customer_id=?', [id]);
    await _update('DELETE FROM customers WHERE id=?', [id]);
    await db.balances();
  });

  String? _normalizedVaultCategory(String type, String? category) {
    if (type != 'deposit' && type != 'withdrawal') {
      throw ArgumentError.value(type, 'type');
    }
    if (category == null) return null;
    final normalized = normalizeArabic(category);
    if (normalized.isEmpty) throw ArgumentError.value(category, 'category');
    final own = type == 'deposit'
        ? vaultDepositCategories
        : vaultWithdrawalCategories;
    final other = type == 'deposit'
        ? vaultWithdrawalCategories
        : vaultDepositCategories;
    if (other.map(normalizeArabic).contains(normalized) &&
        !own.map(normalizeArabic).contains(normalized)) {
      throw VaultCategoryMismatch();
    }
    return normalized;
  }

  void _validateVaultDate(String date) {
    validateAccountingDate(date);
    final today = _clock().toIso8601String().substring(0, 10);
    if (date.compareTo(today) > 0) {
      throw const FormatException('لا يجوز تسجيل حركة خزنة بتاريخ مستقبلي');
    }
  }

  Future<int> createVaultEntry({
    required String type,
    required int amount,
    required String date,
    String? category,
    String? description,
    String? notes,
  }) => _atomic(() async {
    _validateVaultDate(date);
    validateAmount(amount);
    _limit(category, nameTextLimit);
    _limit(description, longTextLimit);
    _limit(notes, longTextLimit);
    final normalized = _normalizedVaultCategory(type, category);
    final now = _now;
    final id = await _insert(
      'INSERT INTO vault_transactions(type,amount,category,category_normalized,description,transaction_date,notes,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?)',
      [type, amount, category, normalized, description, date, notes, now, now],
    );
    await db.vaultBalance();
    return id;
  });

  Future<void> updateVaultEntry(
    int id, {
    required int amount,
    required String date,
    String? category,
    String? description,
    String? notes,
  }) => _atomic(() async {
    _validateVaultDate(date);
    validateAmount(amount);
    final row = await db
        .customSelect(
          'SELECT type FROM vault_transactions WHERE id=?',
          variables: [Variable(id)],
        )
        .getSingle();
    final normalized = _normalizedVaultCategory(
      row.read<String>('type'),
      category,
    );
    await _update(
      'UPDATE vault_transactions SET amount=?,category=?,category_normalized=?,description=?,transaction_date=?,notes=?,updated_at=? WHERE id=?',
      [amount, category, normalized, description, date, notes, _now, id],
    );
    await db.vaultBalance();
  });

  Future<void> deleteVaultEntry(int id) => _atomic(() async {
    await _update('DELETE FROM vault_transactions WHERE id=?', [id]);
    await db.vaultBalance();
  });
}
