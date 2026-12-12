import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/money.dart';
import 'app_database.dart';
import 'database_handle.dart';
import 'ledger_store.dart';
import 'settings_store.dart';

final databaseHandleProvider = FutureProvider<DatabaseHandle>((ref) async {
  final directory = await getApplicationSupportDirectory();
  final handle = DatabaseHandle(File('${directory.path}/electrician.sqlite'));
  await handle.open();
  ref.onDispose(() => unawaited(handle.close()));
  return handle;
});

final databaseProvider = FutureProvider<AppDatabase>((ref) async {
  return (await ref.watch(databaseHandleProvider.future)).current;
});
final numberFormatProvider = FutureProvider<NumberFormat>((ref) async {
  final db = await ref.watch(databaseProvider.future);
  return SettingsStore(db).numberFormat();
});

final repositoryProvider = FutureProvider<AppRepository>((ref) async {
  return AppRepository(await ref.watch(databaseProvider.future));
});

class CustomerRecord {
  const CustomerRecord(
    this.id,
    this.name,
    this.phone,
    this.address,
    this.notes,
  );
  final int id;
  final String name;
  final String? phone, address, notes;
  factory CustomerRecord.read(QueryRow row) => CustomerRecord(
    row.read<int>('id'),
    row.read<String>('name'),
    row.readNullable<String>('phone'),
    row.readNullable<String>('address'),
    row.readNullable<String>('notes'),
  );
}

class JobRecord {
  const JobRecord({
    required this.id,
    required this.customerId,
    required this.title,
    required this.date,
    required this.fixed,
    required this.cancelled,
    required this.amount,
    required this.total,
    this.description,
    this.notes,
  });
  final int id, customerId, amount, total;
  final String title, date;
  final bool fixed, cancelled;
  final String? description, notes;
  factory JobRecord.read(QueryRow row) {
    final fixed = row.read<String>('calculation_type') == 'fixed';
    final total = row.readNullable<int>('total');
    if (total == null || total <= 0) throw StateError('Invalid job total');
    return JobRecord(
      id: row.read<int>('id'),
      customerId: row.read<int>('customer_id'),
      title: row.read<String>('title'),
      date: row.read<String>('job_date'),
      fixed: fixed,
      cancelled: row.read<String>('status') == 'cancelled',
      amount: row.read<int>(fixed ? 'fixed_amount' : 'labor_amount'),
      total: total,
      description: row.readNullable<String>('description'),
      notes: row.readNullable<String>('notes'),
    );
  }
}

class AppRepository {
  AppRepository(this.db) : ledger = LedgerStore(db);
  final AppDatabase db;
  final LedgerStore ledger;

  String _contains(String term) =>
      '%${term.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_')}%';
  Future<List<CustomerRecord>> customers(String search) async {
    if (search.trim().isEmpty) {
      return (await db
              .customSelect(
                'SELECT * FROM customers ORDER BY name_normalized,id',
              )
              .get())
          .map(CustomerRecord.read)
          .toList();
    }
    final normalized = normalizeArabic(search);
    final phone = latinDigits(search).replaceAll(RegExp(r'[ ,\-]'), '');
    final hasPhone = RegExp(r'^\+?[0-9]+$').hasMatch(phone);
    final rows = await db
        .customSelect(
          "SELECT * FROM customers WHERE (name_normalized LIKE ?1 ESCAPE '!' AND ?2=1) OR (phone_normalized LIKE ?3 ESCAPE '!' AND ?4=1) ORDER BY name_normalized,id",
          variables: [
            Variable(_contains(normalized)),
            Variable(normalized.isNotEmpty ? 1 : 0),
            Variable(_contains(phone)),
            Variable(hasPhone ? 1 : 0),
          ],
        )
        .get();
    return rows.map(CustomerRecord.read).toList();
  }

  Future<CustomerRecord> customer(int id) async => CustomerRecord.read(
    await db
        .customSelect(
          'SELECT * FROM customers WHERE id=?',
          variables: [Variable(id)],
        )
        .getSingle(),
  );
  Future<List<JobRecord>> jobs({
    int? customerId,
    String search = '',
  }) => db.financial(() async {
    final pattern = _contains(normalizeArabic(search));
    final rows = await db
        .customSelect(
          "SELECT j.*,t.total FROM jobs j JOIN job_totals t ON t.id=j.id WHERE (?1 IS NULL OR j.customer_id=?1) AND j.title_normalized LIKE ?2 ESCAPE '!' ORDER BY j.job_date DESC,j.created_at DESC,j.id DESC",
          variables: [Variable(customerId), Variable(pattern)],
        )
        .get();
    return rows.map(JobRecord.read).toList();
  });
  Future<JobRecord> job(int id) => db.financial(
    () async => JobRecord.read(
      await db
          .customSelect(
            'SELECT j.*,t.total FROM jobs j JOIN job_totals t ON t.id=j.id WHERE j.id=?',
            variables: [Variable(id)],
          )
          .getSingle(),
    ),
  );
}
