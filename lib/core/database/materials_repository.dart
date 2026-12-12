import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/money.dart';
import 'app_repository.dart';

final materialsRepositoryProvider = FutureProvider<MaterialsRepository>(
  (ref) async =>
      MaterialsRepository(await ref.watch(repositoryProvider.future)),
);

typedef MaterialRecord = ({
  int id,
  int jobId,
  String name,
  String unit,
  int quantityMilli,
  int unitPrice,
  int cost,
});
typedef MaterialGroup = ({
  String name,
  String unit,
  int quantityMilli,
  int cost,
  int count,
});

class MaterialsRepository {
  MaterialsRepository(this.repository);
  final AppRepository repository;

  Future<List<MaterialRecord>> forJob(
    int jobId,
  ) => repository.db.financial(() async {
    final rows = await repository.db
        .customSelect(
          '''SELECT m.id,m.job_id,m.name,m.unit,m.quantity_milli,m.unit_price,c.cost
    FROM materials m JOIN material_costs c ON c.id=m.id WHERE m.job_id=? ORDER BY m.id''',
          variables: [Variable(jobId)],
        )
        .get();
    return rows.map(_read).toList();
  });

  Future<MaterialRecord> material(
    int jobId,
    int id,
  ) => repository.db.financial(() async {
    final row = await repository.db
        .customSelect(
          '''SELECT m.id,m.job_id,m.name,m.unit,m.quantity_milli,m.unit_price,c.cost
    FROM materials m JOIN material_costs c ON c.id=m.id WHERE m.job_id=? AND m.id=?''',
          variables: [Variable(jobId), Variable(id)],
        )
        .getSingle();
    return _read(row);
  });

  MaterialRecord _read(QueryRow row) => (
    id: row.read<int>('id'),
    jobId: row.read<int>('job_id'),
    name: row.read<String>('name'),
    unit: row.read<String>('unit'),
    quantityMilli: row.read<int>('quantity_milli'),
    unitPrice: row.read<int>('unit_price'),
    cost: row.read<int>('cost'),
  );

  Future<List<MaterialGroup>> report({String? start, String? end}) =>
      repository.db.financial(() async {
        if (start != null) validateAccountingDate(start);
        if (end != null) validateAccountingDate(end);
        if (start != null && end != null && start.compareTo(end) > 0) {
          throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
        }
        final rows = await repository.db
            .customSelect(
              '''WITH eligible AS (
      SELECT m.id,m.name,m.name_normalized,m.unit,m.quantity_milli,m.cost
      FROM material_costs m JOIN jobs j ON j.id=m.job_id
      WHERE j.status='active' AND (?1 IS NULL OR j.job_date>=?1) AND (?2 IS NULL OR j.job_date<=?2)
    ), groups AS (
      SELECT name_normalized,unit,MIN(id) display_id,SUM(quantity_milli) quantity_milli,SUM(cost) cost,COUNT(*) n
      FROM eligible GROUP BY name_normalized,unit
    ) SELECT e.name,g.unit,g.quantity_milli,g.cost,g.n FROM groups g
      JOIN eligible e ON e.id=g.display_id ORDER BY g.name_normalized,g.unit''',
              variables: [Variable(start), Variable(end)],
            )
            .get();
        return [
          for (final row in rows)
            (
              name: row.read<String>('name'),
              unit: row.read<String>('unit'),
              quantityMilli: row.read<int>('quantity_milli'),
              cost: row.read<int>('cost'),
              count: row.read<int>('n'),
            ),
        ];
      });
}
