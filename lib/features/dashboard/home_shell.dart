import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../settings/settings_screen.dart';
import '../statements/statement_screens.dart';
import '../vault/vault_screens.dart';

class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsetsDirectional.fromSTEB(24, 40, 24, 24),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'حساباتي للكهربائي',
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
                    IconButton(
                      key: const Key('open-settings'),
                      tooltip: 'الإعدادات',
                      onPressed: () => context.push('/settings'),
                      icon: const Icon(Icons.settings_outlined),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('نسخة اختبارية', style: theme.textTheme.titleMedium),
                const SizedBox(height: 16),
                const BackupReminderBanner(),
                const BalanceSummaryCard(),
                const SizedBox(height: 28),
                FilledButton.icon(
                  key: const Key('open-customers'),
                  onPressed: () => context.push('/customers'),
                  icon: const Icon(Icons.people_outline),
                  label: const Text('العملاء'),
                ),
                OutlinedButton.icon(
                  key: const Key('open-jobs'),
                  onPressed: () => context.push('/jobs'),
                  icon: const Icon(Icons.work_outline),
                  label: const Text('الأعمال'),
                ),
                OutlinedButton.icon(
                  key: const Key('open-material-report'),
                  onPressed: () => context.push('/material-report'),
                  icon: const Icon(Icons.receipt_long),
                  label: const Text('تقرير الخامات'),
                ),
                OutlinedButton.icon(
                  key: const Key('open-payments'),
                  onPressed: () => context.push('/payments'),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('التحصيلات'),
                ),
                const SizedBox(height: 16),
                const VaultBalanceCard(),
                OutlinedButton.icon(
                  key: const Key('open-vault'),
                  onPressed: () => context.push('/vault'),
                  icon: const Icon(Icons.savings_outlined),
                  label: const Text('الخزنة الشخصية'),
                ),
                OutlinedButton.icon(
                  key: const Key('open-work-reports'),
                  onPressed: () => context.push('/reports'),
                  icon: const Icon(Icons.analytics_outlined),
                  label: const Text('التقارير'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
