import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import 'lock_state.dart';
import 'pin_service.dart';

class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key, this.service});
  final PinService? service;
  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  final entry = StringBuffer();
  String? message;
  bool busy = false;
  bool biometric = false;
  Duration blocked = Duration.zero;
  Timer? ticker;

  PinService get service => widget.service ?? ref.read(pinServiceProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  Future<void> _prepare() async {
    final enabled = await service.biometricEnabled();
    final remaining = await service.blockedFor();
    if (!mounted) return;
    setState(() {
      biometric = enabled;
      blocked = remaining;
    });
    _startTicker();
  }

  void _startTicker() {
    if (blocked <= Duration.zero) {
      ticker?.cancel();
      ticker = null;
      return;
    }
    ticker ??= Timer.periodic(const Duration(seconds: 1), (_) async {
      final remaining = await service.blockedFor();
      if (!mounted) return;
      setState(() => blocked = remaining);
      if (remaining <= Duration.zero) {
        ticker?.cancel();
        ticker = null;
      }
    });
  }

  void _press(String digit) {
    if (busy || blocked > Duration.zero || entry.length >= pinMaximumLength) {
      return;
    }
    setState(() {
      entry.write(digit);
      message = null;
    });
  }

  void _erase() {
    if (busy || entry.isEmpty) return;
    setState(() {
      final text = entry.toString();
      entry
        ..clear()
        ..write(text.substring(0, text.length - 1));
      message = null;
    });
  }

  Future<void> _submit() async {
    if (busy || blocked > Duration.zero) return;
    if (entry.length < pinMinimumLength) {
      setState(() => message = 'أدخل من 4 إلى 6 أرقام.');
      return;
    }
    setState(() => busy = true);
    final result = await service.verify(entry.toString());
    if (!mounted) return;
    setState(() {
      busy = false;
      entry.clear();
      blocked = result.remaining;
      message = switch (result.failure) {
        null => null,
        PinFailure.blocked =>
          'محاولات كثيرة. حاول بعد ${_remainingText(result.remaining)}.',
        PinFailure.wrong => 'الرقم السري غير صحيح.',
        PinFailure.notConfigured => 'لا يوجد رقم سري مضبوط.',
      };
    });
    _startTicker();
    if (result.ok) {
      ref.read(lockStateProvider.notifier).unlock();
    }
  }

  Future<void> _biometric() async {
    if (busy) return;
    setState(() => busy = true);
    var opened = false;
    try {
      final auth = LocalAuthentication();
      if (await auth.canCheckBiometrics || await auth.isDeviceSupported()) {
        opened = await auth.authenticate(
          localizedReason: 'افتح التطبيق بالبصمة',
          options: const AuthenticationOptions(
            biometricOnly: true,
            stickyAuth: true,
          ),
        );
      }
    } on Object {
      opened = false;
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      if (!opened) message = 'تعذّرت البصمة. استخدم الرقم السري.';
    });
    if (opened) {
      await service.clearAttempts();
      if (mounted) ref.read(lockStateProvider.notifier).unlock();
    }
  }

  String _remainingText(Duration value) {
    final seconds = value.inSeconds;
    if (seconds < 60) return '$seconds ثانية';
    return '${(seconds / 60).ceil()} دقيقة';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locked = blocked > Duration.zero;
    return Scaffold(
      key: const Key('lock-screen'),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 48,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text('قفل التطبيق', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text(
                    'أدخل الرقم السري للمتابعة.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    key: const Key('pin-display'),
                    '●' * entry.length +
                        '○' * (pinMinimumLength - entry.length),
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message ??
                        (locked
                            ? 'محاولات كثيرة. حاول بعد ${_remainingText(blocked)}.'
                            : ' '),
                    key: const Key('pin-message'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  const SizedBox(height: 12),
                  for (final row in const [
                    ['1', '2', '3'],
                    ['4', '5', '6'],
                    ['7', '8', '9'],
                  ])
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final digit in row) _key(digit, enabled: !locked),
                      ],
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        key: const Key('pin-erase'),
                        onPressed: locked ? null : _erase,
                        icon: const Icon(Icons.backspace_outlined),
                        tooltip: 'حذف رقم',
                      ),
                      _key('0', enabled: !locked),
                      IconButton(
                        key: const Key('pin-submit'),
                        onPressed: locked || busy ? null : _submit,
                        icon: const Icon(Icons.check_circle_outline),
                        tooltip: 'فتح',
                      ),
                    ],
                  ),
                  if (biometric) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('pin-biometric'),
                      onPressed: busy ? null : _biometric,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('فتح بالبصمة'),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'نسيت الرقم السري؟ لا توجد استعادة بدون فقد البيانات غير المنسوخة. '
                    'استعد آخر نسخة احتياطية بعد مسح بيانات التطبيق.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _key(String digit, {required bool enabled}) => Padding(
    padding: const EdgeInsets.all(6),
    child: SizedBox(
      width: 68,
      height: 56,
      child: OutlinedButton(
        key: Key('pin-key-$digit'),
        onPressed: enabled ? () => _press(digit) : null,
        child: Text(digit, style: const TextStyle(fontSize: 20)),
      ),
    ),
  );
}
