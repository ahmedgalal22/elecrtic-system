import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/money.dart';

/// Portable content of one backup (§20.3). Protection data, device settings,
/// last_backup_at and derived normalized columns are deliberately absent.
class BackupSnapshot {
  const BackupSnapshot({
    required this.customers,
    required this.jobs,
    required this.materials,
    required this.payments,
    required this.vault,
    required this.settings,
  });

  final List<SnapshotCustomer> customers;
  final List<SnapshotJob> jobs;
  final List<SnapshotMaterial> materials;
  final List<SnapshotPayment> payments;
  final List<SnapshotVault> vault;
  final SnapshotSettings settings;

  Map<String, Object?> toJson() => _sorted({
    'customers': [for (final c in customers) c.toJson()],
    'jobs': [for (final j in jobs) j.toJson()],
    'materials': [for (final m in materials) m.toJson()],
    'payments': [for (final p in payments) p.toJson()],
    'settings': settings.toJson(),
    'vault_transactions': [for (final v in vault) v.toJson()],
  });

  List<int> canonicalBytes() => utf8.encode(jsonEncode(toJson()));
}

Map<String, Object?> _sorted(Map<String, Object?> value) {
  final keys = value.keys.toList()..sort();
  return {
    for (final key in keys)
      key: switch (value[key]) {
        final Map<String, Object?> nested => _sorted(nested),
        final List<Object?> list => [
          for (final item in list)
            item is Map<String, Object?> ? _sorted(item) : item,
        ],
        final other => other,
      },
  };
}

class SnapshotSettings {
  const SnapshotSettings({required this.numberFormat, required this.reminder});
  final String numberFormat;
  final bool reminder;
  Map<String, Object?> toJson() => _sorted({
    'backup_reminder_enabled': reminder,
    'number_format': numberFormat,
  });
}

class SnapshotCustomer {
  const SnapshotCustomer({
    required this.id,
    required this.name,
    required this.phone,
    required this.address,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
  });
  final int id, createdAt, updatedAt;
  final String name;
  final String? phone, address, notes;
  Map<String, Object?> toJson() => _sorted({
    'id': id,
    'name': name,
    'phone': phone,
    'address': address,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
  });
}

class SnapshotJob {
  const SnapshotJob({
    required this.id,
    required this.customerId,
    required this.title,
    required this.description,
    required this.jobDate,
    required this.fixed,
    required this.cancelled,
    required this.laborAmount,
    required this.fixedAmount,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
  });
  final int id, customerId, createdAt, updatedAt;
  final String title, jobDate;
  final bool fixed, cancelled;
  final int? laborAmount, fixedAmount;
  final String? description, notes;
  Map<String, Object?> toJson() => _sorted({
    'id': id,
    'customer_id': customerId,
    'title': title,
    'description': description,
    'job_date': jobDate,
    'calculation_type': fixed ? 'fixed' : 'detailed',
    'status': cancelled ? 'cancelled' : 'active',
    'labor_amount': laborAmount,
    'fixed_amount': fixedAmount,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
  });
}

class SnapshotMaterial {
  const SnapshotMaterial({
    required this.id,
    required this.jobId,
    required this.name,
    required this.quantityMilli,
    required this.unit,
    required this.unitPrice,
    required this.createdAt,
    required this.updatedAt,
  });
  final int id, jobId, quantityMilli, unitPrice, createdAt, updatedAt;
  final String name, unit;
  Map<String, Object?> toJson() => _sorted({
    'id': id,
    'job_id': jobId,
    'name': name,
    'quantity_milli': quantityMilli,
    'unit': unit,
    'unit_price': unitPrice,
    'created_at': createdAt,
    'updated_at': updatedAt,
  });
}

class SnapshotPayment {
  const SnapshotPayment({
    required this.id,
    required this.customerId,
    required this.amount,
    required this.paymentDate,
    required this.method,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
  });
  final int id, customerId, amount, createdAt, updatedAt;
  final String paymentDate, method;
  final String? notes;
  Map<String, Object?> toJson() => _sorted({
    'id': id,
    'customer_id': customerId,
    'amount': amount,
    'payment_date': paymentDate,
    'payment_method': method,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
  });
}

class SnapshotVault {
  const SnapshotVault({
    required this.id,
    required this.type,
    required this.amount,
    required this.category,
    required this.description,
    required this.transactionDate,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
  });
  final int id, amount, createdAt, updatedAt;
  final String type, transactionDate;
  final String? category, description, notes;
  Map<String, Object?> toJson() => _sorted({
    'id': id,
    'type': type,
    'amount': amount,
    'category': category,
    'description': description,
    'transaction_date': transactionDate,
    'notes': notes,
    'created_at': createdAt,
    'updated_at': updatedAt,
  });
}

Future<BackupSnapshot> snapshotFromDatabase(AppDatabase db) async {
  Future<List<QueryRow>> read(String sql) => db.customSelect(sql).get();
  final customers = await read(
    'SELECT id,name,phone,address,notes,created_at,updated_at FROM customers ORDER BY id',
  );
  final jobs = await read(
    'SELECT id,customer_id,title,description,job_date,calculation_type,status,labor_amount,fixed_amount,notes,created_at,updated_at FROM jobs ORDER BY id',
  );
  final materials = await read(
    'SELECT id,job_id,name,quantity_milli,unit,unit_price,created_at,updated_at FROM materials ORDER BY id',
  );
  final payments = await read(
    'SELECT id,customer_id,amount,payment_date,payment_method,notes,created_at,updated_at FROM payments ORDER BY id',
  );
  final vault = await read(
    'SELECT id,type,amount,category,description,transaction_date,notes,created_at,updated_at FROM vault_transactions ORDER BY id',
  );
  final settings = await read(
    "SELECT key,value FROM settings WHERE key IN ('number_format','backup_reminder_enabled')",
  );
  final stored = {
    for (final row in settings)
      row.read<String>('key'): row.read<String>('value'),
  };
  return BackupSnapshot(
    customers: [
      for (final row in customers)
        SnapshotCustomer(
          id: row.read<int>('id'),
          name: row.read<String>('name'),
          phone: row.readNullable<String>('phone'),
          address: row.readNullable<String>('address'),
          notes: row.readNullable<String>('notes'),
          createdAt: row.read<int>('created_at'),
          updatedAt: row.read<int>('updated_at'),
        ),
    ],
    jobs: [
      for (final row in jobs)
        SnapshotJob(
          id: row.read<int>('id'),
          customerId: row.read<int>('customer_id'),
          title: row.read<String>('title'),
          description: row.readNullable<String>('description'),
          jobDate: row.read<String>('job_date'),
          fixed: row.read<String>('calculation_type') == 'fixed',
          cancelled: row.read<String>('status') == 'cancelled',
          laborAmount: row.readNullable<int>('labor_amount'),
          fixedAmount: row.readNullable<int>('fixed_amount'),
          notes: row.readNullable<String>('notes'),
          createdAt: row.read<int>('created_at'),
          updatedAt: row.read<int>('updated_at'),
        ),
    ],
    materials: [
      for (final row in materials)
        SnapshotMaterial(
          id: row.read<int>('id'),
          jobId: row.read<int>('job_id'),
          name: row.read<String>('name'),
          quantityMilli: row.read<int>('quantity_milli'),
          unit: row.read<String>('unit'),
          unitPrice: row.read<int>('unit_price'),
          createdAt: row.read<int>('created_at'),
          updatedAt: row.read<int>('updated_at'),
        ),
    ],
    payments: [
      for (final row in payments)
        SnapshotPayment(
          id: row.read<int>('id'),
          customerId: row.read<int>('customer_id'),
          amount: row.read<int>('amount'),
          paymentDate: row.read<String>('payment_date'),
          method: row.read<String>('payment_method'),
          notes: row.readNullable<String>('notes'),
          createdAt: row.read<int>('created_at'),
          updatedAt: row.read<int>('updated_at'),
        ),
    ],
    vault: [
      for (final row in vault)
        SnapshotVault(
          id: row.read<int>('id'),
          type: row.read<String>('type'),
          amount: row.read<int>('amount'),
          category: row.readNullable<String>('category'),
          description: row.readNullable<String>('description'),
          transactionDate: row.read<String>('transaction_date'),
          notes: row.readNullable<String>('notes'),
          createdAt: row.read<int>('created_at'),
          updatedAt: row.read<int>('updated_at'),
        ),
    ],
    settings: SnapshotSettings(
      numberFormat: stored['number_format'] ?? 'latin',
      reminder: stored['backup_reminder_enabled'] == 'true',
    ),
  );
}

/// Inserts portable content in the order §20.11 requires. Normalized columns are
/// regenerated here, never imported.
Future<void> insertSnapshot(AppDatabase db, BackupSnapshot snapshot) async {
  await db.transaction(() async {
    for (final c in snapshot.customers) {
      await db.customStatement(
        'INSERT INTO customers(id,name,name_normalized,phone,phone_normalized,address,notes,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?)',
        [
          c.id,
          c.name,
          normalizeArabic(c.name),
          c.phone,
          normalizePhone(c.phone),
          c.address,
          c.notes,
          c.createdAt,
          c.updatedAt,
        ],
      );
    }
    for (final j in snapshot.jobs) {
      await db.customStatement(
        'INSERT INTO jobs(id,customer_id,title,title_normalized,job_date,calculation_type,status,labor_amount,fixed_amount,description,notes,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [
          j.id,
          j.customerId,
          j.title,
          normalizeArabic(j.title),
          j.jobDate,
          j.fixed ? 'fixed' : 'detailed',
          j.cancelled ? 'cancelled' : 'active',
          j.laborAmount,
          j.fixedAmount,
          j.description,
          j.notes,
          j.createdAt,
          j.updatedAt,
        ],
      );
    }
    for (final m in snapshot.materials) {
      await db.customStatement(
        'INSERT INTO materials(id,job_id,name,name_normalized,quantity_milli,unit,unit_price,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?)',
        [
          m.id,
          m.jobId,
          m.name,
          normalizeArabic(m.name),
          m.quantityMilli,
          m.unit,
          m.unitPrice,
          m.createdAt,
          m.updatedAt,
        ],
      );
    }
    for (final p in snapshot.payments) {
      await db.customStatement(
        'INSERT INTO payments(id,customer_id,amount,payment_date,payment_method,notes,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?)',
        [
          p.id,
          p.customerId,
          p.amount,
          p.paymentDate,
          p.method,
          p.notes,
          p.createdAt,
          p.updatedAt,
        ],
      );
    }
    for (final v in snapshot.vault) {
      await db.customStatement(
        'INSERT INTO vault_transactions(id,type,amount,category,category_normalized,description,transaction_date,notes,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?,?)',
        [
          v.id,
          v.type,
          v.amount,
          v.category,
          v.category == null ? null : normalizeArabic(v.category!),
          v.description,
          v.transactionDate,
          v.notes,
          v.createdAt,
          v.updatedAt,
        ],
      );
    }
    await db.customStatement('INSERT INTO settings(key,value) VALUES (?,?)', [
      'number_format',
      snapshot.settings.numberFormat,
    ]);
    await db.customStatement('INSERT INTO settings(key,value) VALUES (?,?)', [
      'backup_reminder_enabled',
      snapshot.settings.reminder.toString(),
    ]);
  });
}
