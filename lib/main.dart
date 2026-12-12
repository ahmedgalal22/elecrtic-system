import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/theme/app_theme.dart';
import 'features/dashboard/home_shell.dart';

const appName = 'حساباتي للكهربائي';

void main() => runApp(const ProviderScope(child: ElectricianApp()));

final _routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (_, _) => const HomeShell())],
  );
  ref.onDispose(router.dispose);
  return router;
});

class ElectricianApp extends ConsumerWidget {
  const ElectricianApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: appName,
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar', 'EG'),
    supportedLocales: const [Locale('ar', 'EG')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: appTheme(),
    routerConfig: ref.watch(_routerProvider),
  );
}
