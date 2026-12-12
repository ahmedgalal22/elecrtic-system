import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lock_screen.dart';
import 'pin_service.dart';
import 'lock_state.dart';
import 'secure_screen.dart';

/// Keeps the whole app behind the lock. While the app is locked the router is
/// never built, so no screen can read the database before the PIN is accepted.
class LockGate extends ConsumerStatefulWidget {
  const LockGate({required this.child, super.key, this.pinService});
  final Widget child;
  final PinService? pinService;
  @override
  ConsumerState<LockGate> createState() => _LockGateState();
}

class _LockGateState extends ConsumerState<LockGate> {
  @override
  void initState() {
    super.initState();
    _decide();
  }

  Future<void> _decide() async {
    final PinService service =
        widget.pinService ?? ref.read(pinServiceProvider);
    final configured = await service.hasPin();
    if (!mounted) return;
    ref.read(lockStateProvider.notifier).setRequired(locked: configured);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(lockStateProvider);
    ref.listen(lockStateProvider, (_, next) {
      setSecureScreen(next == AppLockState.locked);
    });
    return switch (state) {
      AppLockState.checking => const MaterialApp(
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      AppLockState.locked => MaterialApp(
        locale: const Locale('ar', 'EG'),
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true),
        home: LockScreen(service: widget.pinService),
      ),
      AppLockState.unlocked => widget.child,
    };
  }
}
