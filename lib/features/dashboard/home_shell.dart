import 'package:flutter/material.dart';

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
                Text(
                  'حساباتي للكهربائي',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                Text('نسخة اختبارية', style: theme.textTheme.titleMedium),
                const SizedBox(height: 28),
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('هذه النسخة لا تسجّل العملاء أو الحسابات بعد.'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
