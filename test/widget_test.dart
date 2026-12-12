import 'package:electrician/core/database/app_database.dart';
import 'package:electrician/core/database/app_repository.dart';
import 'package:electrician/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shell uses Arabic Egypt, RTL and light theme', (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWith((_) async => db)],
        child: const ElectricianApp(),
      ),
    );
    await tester.pumpAndSettle();
    final heading = find.text(appName);
    expect(heading, findsOneWidget);
    final context = tester.element(heading);
    expect(Localizations.localeOf(context), const Locale('ar', 'EG'));
    expect(Directionality.of(context), TextDirection.rtl);
    expect(Theme.of(context).brightness, Brightness.light);
    expect(tester.takeException(), isNull);
  });
}
