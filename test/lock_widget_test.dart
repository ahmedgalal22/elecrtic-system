import 'package:electrician/features/security/lock_gate.dart';
import 'package:electrician/features/security/lock_screen.dart';
import 'package:electrician/features/security/pin_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the real PBKDF2-backed service so widget tests stay fast. The
/// derivation itself is covered by the published-vector test.
class FakePinService extends PinService {
  FakePinService({
    this.pin,
    this.blocked = Duration.zero,
    this.biometrics = false,
  });
  String? pin;
  Duration blocked;
  bool biometrics;
  int failures = 0;
  int storedFailures = 0;

  @override
  Future<bool> hasPin() async => pin != null;

  @override
  Future<PinResult> verify(String candidate) async {
    if (pin == null) {
      return const PinResult.failure(PinFailure.notConfigured, Duration.zero);
    }
    if (blocked > Duration.zero) {
      return PinResult.failure(PinFailure.blocked, blocked);
    }
    if (candidate == pin) {
      failures = 0;
      return const PinResult.success();
    }
    failures++;
    return const PinResult.failure(PinFailure.wrong, Duration.zero);
  }

  @override
  Future<Duration> blockedFor() async => blocked;

  @override
  Future<bool> biometricEnabled() async => biometrics;

  @override
  Future<void> clearAttempts() async => failures = 0;

  @override
  Future<void> setPin(String value) async => pin = value;
}

Widget host(PinService service, {Widget? child}) => ProviderScope(
  child: LockGate(
    pinService: service,
    child: child ?? const MaterialApp(home: Text('المحتوى')),
  ),
);

Future<void> enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.byKey(Key('pin-key-$digit')));
    await tester.pump();
  }
  await tester.tap(find.byKey(const Key('pin-submit')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('without a PIN the app opens straight away', (tester) async {
    await tester.pumpWidget(host(FakePinService()));
    await tester.pumpAndSettle();
    expect(find.text('المحتوى'), findsOneWidget);
    expect(find.byKey(const Key('lock-screen')), findsNothing);
  });

  testWidgets('a configured PIN gates the app until it is entered', (
    tester,
  ) async {
    final service = FakePinService(pin: '1234');
    await tester.pumpWidget(host(service));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lock-screen')), findsOneWidget);
    expect(find.text('المحتوى'), findsNothing);

    await enterPin(tester, '9999');
    expect(find.text('الرقم السري غير صحيح.'), findsOneWidget);
    expect(find.text('المحتوى'), findsNothing);
    expect(service.failures, 1);

    await enterPin(tester, '1234');
    expect(find.text('المحتوى'), findsOneWidget);
    expect(find.byKey(const Key('lock-screen')), findsNothing);
  });

  testWidgets('a lockout disables the keypad and shows the wait', (
    tester,
  ) async {
    final service = FakePinService(
      pin: '1234',
      blocked: const Duration(seconds: 45),
    );
    await tester.pumpWidget(host(service));
    await tester.pumpAndSettle();
    expect(find.textContaining('محاولات كثيرة'), findsOneWidget);
    final button = tester.widget<OutlinedButton>(
      find.byKey(const Key('pin-key-1')),
    );
    expect(button.onPressed, isNull);
    expect(
      tester.widget<IconButton>(find.byKey(const Key('pin-submit'))).onPressed,
      isNull,
    );
  });

  testWidgets('no biometric button when it is not enabled', (tester) async {
    await tester.pumpWidget(host(FakePinService(pin: '1234')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pin-biometric')), findsNothing);
  });

  testWidgets('the biometric button appears when it is enabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(FakePinService(pin: '1234', biometrics: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pin-biometric')), findsOneWidget);
  });

  testWidgets('the lock screen explains that a forgotten PIN loses data', (
    tester,
  ) async {
    await tester.pumpWidget(host(FakePinService(pin: '1234')));
    await tester.pumpAndSettle();
    expect(find.textContaining('نسيت الرقم السري'), findsOneWidget);
    expect(find.byType(LockScreen), findsOneWidget);
  });
}
