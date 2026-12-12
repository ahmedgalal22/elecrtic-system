import '../../core/utils/money.dart';
import '../../core/utils/text_limits.dart';
import 'backup_codec.dart';
import 'backup_snapshot.dart';

const _topLevelKeys = {
  'customers',
  'jobs',
  'materials',
  'payments',
  'settings',
  'vault_transactions',
};
const _customerKeys = {
  'id',
  'name',
  'phone',
  'address',
  'notes',
  'created_at',
  'updated_at',
};
const _jobKeys = {
  'id',
  'customer_id',
  'title',
  'description',
  'job_date',
  'calculation_type',
  'status',
  'labor_amount',
  'fixed_amount',
  'notes',
  'created_at',
  'updated_at',
};
const _materialKeys = {
  'id',
  'job_id',
  'name',
  'quantity_milli',
  'unit',
  'unit_price',
  'created_at',
  'updated_at',
};
const _paymentKeys = {
  'id',
  'customer_id',
  'amount',
  'payment_date',
  'payment_method',
  'notes',
  'created_at',
  'updated_at',
};
const _vaultKeys = {
  'id',
  'type',
  'amount',
  'category',
  'description',
  'transaction_date',
  'notes',
  'created_at',
  'updated_at',
};
const _paymentMethods = {'cash', 'bank_transfer', 'wallet', 'other'};

BackupException _reject(String reason) => BackupException(reason);

/// Full §20.10 validation. Nothing here touches a database: a rejected backup
/// never reaches staging, let alone the live file.
BackupSnapshot parseBackupData(Map<String, Object?> data) {
  if (!_sameKeys(data, _topLevelKeys)) {
    throw _reject('ملف البيانات لا يحتوي على الأقسام المتوقعة فقط.');
  }
  final customers = _objects(data['customers'], 'العملاء');
  final jobs = _objects(data['jobs'], 'الأعمال');
  final materials = _objects(data['materials'], 'الخامات');
  final payments = _objects(data['payments'], 'التحصيلات');
  final vault = _objects(data['vault_transactions'], 'الخزنة');
  final settings = data['settings'];
  if (settings is! Map<String, Object?>) {
    throw _reject('إعدادات النسخة غير صالحة.');
  }
  final parsed = BackupSnapshot(
    customers: _customers(customers),
    jobs: _jobs(jobs),
    materials: _materials(materials),
    payments: _payments(payments),
    vault: _vault(vault),
    settings: _settings(settings),
  );
  _checkRelations(parsed);
  _checkTotals(parsed);
  return parsed;
}

bool _sameKeys(Map<String, Object?> map, Set<String> expected) =>
    map.length == expected.length && map.keys.every(expected.contains);

List<Map<String, Object?>> _objects(Object? value, String label) {
  if (value is! List<Object?>) throw _reject('قسم $label غير صالح.');
  return [
    for (final item in value)
      if (item is Map<String, Object?>)
        item
      else
        throw _reject('قسم $label يحتوي على سجل غير صالح.'),
  ];
}

int _integer(
  Map<String, Object?> row,
  String key,
  String label, {
  int minimum = 0,
  int maximum = maxSqlInt,
}) {
  final value = row[key];
  if (value is! int || value < minimum || value > maximum) {
    throw _reject('$label: قيمة $key غير صالحة.');
  }
  return value;
}

int? _optionalInteger(
  Map<String, Object?> row,
  String key,
  String label, {
  int minimum = 0,
  int maximum = maxSqlInt,
}) => row[key] == null
    ? null
    : _integer(row, key, label, minimum: minimum, maximum: maximum);

String _text(
  Map<String, Object?> row,
  String key,
  String label,
  int limit, {
  bool blankAllowed = false,
}) {
  final value = row[key];
  if (value is! String) throw _reject('$label: قيمة $key غير صالحة.');
  if (!blankAllowed && value.trim().isEmpty) {
    throw _reject('$label: قيمة $key مطلوبة.');
  }
  try {
    validateTextLength(value, limit);
  } on TextTooLong catch (error) {
    throw _reject('$label: ${error.message}');
  }
  return value;
}

String? _optionalText(
  Map<String, Object?> row,
  String key,
  String label,
  int limit,
) {
  if (row[key] == null) return null;
  return _text(row, key, label, limit, blankAllowed: true);
}

String _date(Map<String, Object?> row, String key, String label) {
  final value = row[key];
  if (value is! String) throw _reject('$label: التاريخ غير صالح.');
  try {
    return validateAccountingDate(value);
  } on FormatException {
    throw _reject('$label: التاريخ غير صحيح تقويميًا.');
  }
}

String _enumValue(
  Map<String, Object?> row,
  String key,
  String label,
  Set<String> allowed,
) {
  final value = row[key];
  if (value is! String || !allowed.contains(value)) {
    throw _reject('$label: قيمة $key غير معروفة.');
  }
  return value;
}

void _uniqueIds(Iterable<int> ids, String label) {
  final seen = <int>{};
  for (final id in ids) {
    if (id < 1) throw _reject('$label: معرّف غير صالح.');
    if (!seen.add(id)) throw _reject('$label: معرّفات مكررة.');
  }
}

List<SnapshotCustomer> _customers(List<Map<String, Object?>> rows) {
  final result = <SnapshotCustomer>[];
  for (final row in rows) {
    if (!_sameKeys(row, _customerKeys)) {
      throw _reject('سجل عميل يحتوي على حقول غير معروفة.');
    }
    const label = 'عميل';
    final phone = _optionalText(row, 'phone', label, addressTextLimit);
    if (phone != null) {
      try {
        normalizePhone(phone);
      } on FormatException {
        throw _reject('$label: رقم الهاتف غير صالح.');
      }
    }
    result.add(
      SnapshotCustomer(
        id: _integer(row, 'id', label, minimum: 1),
        name: _text(row, 'name', label, nameTextLimit),
        phone: phone,
        address: _optionalText(row, 'address', label, addressTextLimit),
        notes: _optionalText(row, 'notes', label, longTextLimit),
        createdAt: _integer(row, 'created_at', label),
        updatedAt: _integer(row, 'updated_at', label),
      ),
    );
  }
  _uniqueIds(result.map((c) => c.id), 'العملاء');
  return result;
}

List<SnapshotJob> _jobs(List<Map<String, Object?>> rows) {
  final result = <SnapshotJob>[];
  for (final row in rows) {
    if (!_sameKeys(row, _jobKeys)) {
      throw _reject('سجل عمل يحتوي على حقول غير معروفة.');
    }
    const label = 'عمل';
    final type = _enumValue(row, 'calculation_type', label, {
      'detailed',
      'fixed',
    });
    final status = _enumValue(row, 'status', label, {'active', 'cancelled'});
    final labor = _optionalInteger(
      row,
      'labor_amount',
      label,
      maximum: maxAmount,
    );
    final fixed = _optionalInteger(
      row,
      'fixed_amount',
      label,
      minimum: 1,
      maximum: maxAmount,
    );
    if (type == 'fixed' && (fixed == null || labor != null)) {
      throw _reject('$label: القيمة الثابتة أو المصنعية لا تناسب نوع العمل.');
    }
    if (type == 'detailed' && (labor == null || fixed != null)) {
      throw _reject('$label: القيمة الثابتة أو المصنعية لا تناسب نوع العمل.');
    }
    result.add(
      SnapshotJob(
        id: _integer(row, 'id', label, minimum: 1),
        customerId: _integer(row, 'customer_id', label, minimum: 1),
        title: _text(row, 'title', label, nameTextLimit),
        description: _optionalText(row, 'description', label, longTextLimit),
        jobDate: _date(row, 'job_date', label),
        fixed: type == 'fixed',
        cancelled: status == 'cancelled',
        laborAmount: labor,
        fixedAmount: fixed,
        notes: _optionalText(row, 'notes', label, longTextLimit),
        createdAt: _integer(row, 'created_at', label),
        updatedAt: _integer(row, 'updated_at', label),
      ),
    );
  }
  _uniqueIds(result.map((j) => j.id), 'الأعمال');
  return result;
}

List<SnapshotMaterial> _materials(List<Map<String, Object?>> rows) {
  final result = <SnapshotMaterial>[];
  for (final row in rows) {
    if (!_sameKeys(row, _materialKeys)) {
      throw _reject('سجل خامة يحتوي على حقول غير معروفة.');
    }
    const label = 'خامة';
    final quantity = _integer(
      row,
      'quantity_milli',
      label,
      minimum: 1,
      maximum: maxQuantityMilli,
    );
    final price = _integer(row, 'unit_price', label, maximum: maxAmount);
    try {
      materialCost(quantity, price);
    } on MoneyException {
      throw _reject('$label: تكلفة الخامة تتجاوز الحد الأقصى.');
    }
    result.add(
      SnapshotMaterial(
        id: _integer(row, 'id', label, minimum: 1),
        jobId: _integer(row, 'job_id', label, minimum: 1),
        name: _text(row, 'name', label, nameTextLimit),
        quantityMilli: quantity,
        unit: _text(row, 'unit', label, unitTextLimit),
        unitPrice: price,
        createdAt: _integer(row, 'created_at', label),
        updatedAt: _integer(row, 'updated_at', label),
      ),
    );
  }
  _uniqueIds(result.map((m) => m.id), 'الخامات');
  return result;
}

List<SnapshotPayment> _payments(List<Map<String, Object?>> rows) {
  final result = <SnapshotPayment>[];
  for (final row in rows) {
    if (!_sameKeys(row, _paymentKeys)) {
      throw _reject('سجل تحصيل يحتوي على حقول غير معروفة.');
    }
    const label = 'تحصيل';
    result.add(
      SnapshotPayment(
        id: _integer(row, 'id', label, minimum: 1),
        customerId: _integer(row, 'customer_id', label, minimum: 1),
        amount: _integer(row, 'amount', label, minimum: 1, maximum: maxAmount),
        paymentDate: _date(row, 'payment_date', label),
        method: _enumValue(row, 'payment_method', label, _paymentMethods),
        notes: _optionalText(row, 'notes', label, longTextLimit),
        createdAt: _integer(row, 'created_at', label),
        updatedAt: _integer(row, 'updated_at', label),
      ),
    );
  }
  _uniqueIds(result.map((p) => p.id), 'التحصيلات');
  return result;
}

List<SnapshotVault> _vault(List<Map<String, Object?>> rows) {
  final result = <SnapshotVault>[];
  for (final row in rows) {
    if (!_sameKeys(row, _vaultKeys)) {
      throw _reject('سجل خزنة يحتوي على حقول غير معروفة.');
    }
    const label = 'حركة خزنة';
    result.add(
      SnapshotVault(
        id: _integer(row, 'id', label, minimum: 1),
        type: _enumValue(row, 'type', label, {'deposit', 'withdrawal'}),
        amount: _integer(row, 'amount', label, minimum: 1, maximum: maxAmount),
        category: _optionalText(row, 'category', label, nameTextLimit),
        description: _optionalText(row, 'description', label, longTextLimit),
        transactionDate: _date(row, 'transaction_date', label),
        notes: _optionalText(row, 'notes', label, longTextLimit),
        createdAt: _integer(row, 'created_at', label),
        updatedAt: _integer(row, 'updated_at', label),
      ),
    );
  }
  _uniqueIds(result.map((v) => v.id), 'الخزنة');
  return result;
}

SnapshotSettings _settings(Map<String, Object?> row) {
  const allowed = {'number_format', 'backup_reminder_enabled'};
  if (!row.keys.every(allowed.contains)) {
    throw _reject('النسخة تحتوي على إعدادات غير مسموح بنقلها.');
  }
  final format = row['number_format'] ?? 'latin';
  if (format is! String || (format != 'latin' && format != 'arabic')) {
    throw _reject('إعداد تنسيق الأرقام غير صالح.');
  }
  final reminder = row['backup_reminder_enabled'] ?? false;
  if (reminder is! bool) {
    throw _reject('إعداد تذكير النسخ الاحتياطي غير صالح.');
  }
  return SnapshotSettings(numberFormat: format, reminder: reminder);
}

void _checkRelations(BackupSnapshot snapshot) {
  final customerIds = {for (final c in snapshot.customers) c.id};
  final jobs = {for (final j in snapshot.jobs) j.id: j};
  for (final job in snapshot.jobs) {
    if (!customerIds.contains(job.customerId)) {
      throw _reject('عمل مرتبط بعميل غير موجود.');
    }
  }
  for (final material in snapshot.materials) {
    final job = jobs[material.jobId];
    if (job == null) throw _reject('خامة مرتبطة بعمل غير موجود.');
    if (job.fixed) throw _reject('خامة مرتبطة بعمل بقيمة ثابتة.');
  }
  for (final payment in snapshot.payments) {
    if (!customerIds.contains(payment.customerId)) {
      throw _reject('تحصيل مرتبط بعميل غير موجود.');
    }
  }
}

/// §20.10 (هـ): recompute every job total with the central Dart function. The
/// stored columns are never trusted, and the sum is checked per step.
void _checkTotals(BackupSnapshot snapshot) {
  final costs = <int, List<int>>{};
  for (final material in snapshot.materials) {
    (costs[material.jobId] ??= []).add(
      materialCost(material.quantityMilli, material.unitPrice),
    );
  }
  for (final job in snapshot.jobs) {
    final int total;
    try {
      total = job.fixed
          ? validateAmount(job.fixedAmount!)
          : detailedJobTotal(job.laborAmount!, costs[job.id] ?? const []);
    } on MoneyException {
      throw _reject('إجمالي أحد الأعمال غير صالح أو يتجاوز الحد الأقصى.');
    } on ArgumentError {
      throw _reject('إجمالي أحد الأعمال غير صالح.');
    }
    if (total <= 0 || total > maxAmount) {
      throw _reject('إجمالي أحد الأعمال غير صالح.');
    }
  }
}
