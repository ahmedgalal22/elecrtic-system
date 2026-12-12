import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../pdf/pdf_actions.dart';
import 'report_service.dart';

class WorkReportsScreen extends ConsumerStatefulWidget {
  const WorkReportsScreen({super.key});
  @override
  ConsumerState<WorkReportsScreen> createState() => _WorkReportsState();
}

class _WorkReportsState extends ConsumerState<WorkReportsScreen> {
  final start = TextEditingController(), end = TextEditingController();
  ReportFilter filter = (kind: WorkReport.work, start: null, end: null);
  String? problem;
  @override
  void dispose() {
    start.dispose();
    end.dispose();
    super.dispose();
  }

  void apply() {
    try {
      final a = optionalText(start.text), b = optionalText(end.text);
      if (a != null) validateAccountingDate(a);
      if (b != null) validateAccountingDate(b);
      if (a != null && b != null && a.compareTo(b) > 0) {
        throw const FormatException('تاريخ البداية بعد تاريخ النهاية');
      }
      setState(() {
        filter = (kind: filter.kind, start: a, end: b);
        problem = null;
      });
    } catch (e) {
      setState(() => problem = errorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(reportsProvider(filter));
    return Scaffold(
      appBar: AppBar(title: const Text('التقارير')),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<WorkReport>(
                    initialValue: filter.kind,
                    items: [
                      for (final report in WorkReport.values)
                        DropdownMenuItem(
                          value: report,
                          child: Text(report.label),
                        ),
                    ],
                    onChanged: (kind) {
                      if (kind != null) {
                        setState(() {
                          filter = (
                            kind: kind,
                            start: filter.start,
                            end: filter.end,
                          );
                          problem = null;
                        });
                      }
                    },
                    decoration: const InputDecoration(labelText: 'نوع التقرير'),
                  ),
                  if (filter.kind.hasPeriod) ...[
                    TextField(
                      controller: start,
                      keyboardType: TextInputType.datetime,
                      decoration: const InputDecoration(
                        labelText: 'تاريخ البداية',
                        hintText: 'YYYY-MM-DD',
                      ),
                    ),
                    TextField(
                      controller: end,
                      keyboardType: TextInputType.datetime,
                      decoration: const InputDecoration(
                        labelText: 'تاريخ النهاية',
                        hintText: 'YYYY-MM-DD',
                      ),
                    ),
                    TextButton(
                      onPressed: apply,
                      child: const Text('تطبيق الفترة'),
                    ),
                  ],
                  if (problem case final error?)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          ...state.when(
            loading: () => [
              const SliverToBoxAdapter(
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
            error: (e, _) => [
              SliverToBoxAdapter(
                child: ProblemNotice(
                  e,
                  retry: () => ref.invalidate(reportsProvider(filter)),
                ),
              ),
            ],
            data: (report) => [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        report.period,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      for (final note in report.notes) Text(note),
                      for (final (label, value) in report.totals)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(label),
                          subtitle: Text(value),
                        ),
                      PdfActions(report),
                      if (report.rows.isEmpty)
                        const Text('لا توجد سجلات مطابقة.'),
                    ],
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: report.rows.length,
                itemBuilder: (context, i) {
                  final row = report.rows[i];
                  return ListTile(
                    title: Text(
                      row.length > 1 ? '${row[0]} • ${row[1]}' : row[0],
                    ),
                    subtitle: row.length > 2
                        ? Text(
                            List.generate(
                              row.length - 2,
                              (j) => '${report.columns[j + 2]}: ${row[j + 2]}',
                            ).join('  •  '),
                          )
                        : null,
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
