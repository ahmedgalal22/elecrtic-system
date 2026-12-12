import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/theme/app_theme.dart';
import 'features/dashboard/home_shell.dart';
import 'features/customers/customer_screens.dart';
import 'features/jobs/job_screens.dart';

const appName = 'حساباتي للكهربائي';

void main() => runApp(const ProviderScope(child: ElectricianApp()));

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const HomeShell()),
      GoRoute(
        path: '/customers',
        builder: (_, _) => const CustomerListScreen(),
        routes: [
          GoRoute(path: 'new', builder: (_, _) => const CustomerEditScreen()),
          GoRoute(
            path: ':id',
            builder: (_, state) =>
                CustomerDetailScreen(int.parse(state.pathParameters['id']!)),
            routes: [
              GoRoute(
                path: 'edit',
                builder: (_, state) => CustomerEditScreen(
                  id: int.parse(state.pathParameters['id']!),
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/jobs',
        builder: (_, state) => JobListScreen(
          customer: int.tryParse(state.uri.queryParameters['customer'] ?? ''),
        ),
        routes: [
          GoRoute(
            path: 'new',
            builder: (_, state) => JobEditScreen(
              customer: int.tryParse(
                state.uri.queryParameters['customer'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: ':id',
            builder: (_, state) =>
                JobDetailScreen(int.parse(state.pathParameters['id']!)),
            routes: [
              GoRoute(
                path: 'edit',
                builder: (_, state) =>
                    JobEditScreen(id: int.parse(state.pathParameters['id']!)),
              ),
              GoRoute(
                path: 'convert',
                builder: (_, state) => JobEditScreen(
                  id: int.parse(state.pathParameters['id']!),
                  convert: true,
                ),
              ),
            ],
          ),
        ],
      ),
    ],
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
    routerConfig: ref.watch(routerProvider),
  );
}
