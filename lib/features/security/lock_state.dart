import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pin_service.dart';

enum AppLockState { checking, locked, unlocked }

final pinServiceProvider = Provider<PinService>((ref) => PinService());

final lockStateProvider = NotifierProvider<LockNotifier, AppLockState>(
  LockNotifier.new,
);

class LockNotifier extends Notifier<AppLockState> {
  @override
  AppLockState build() => AppLockState.checking;

  /// Called once at start-up: a configured PIN always means a locked app, so a
  /// restart cannot skip the lock.
  void setRequired({required bool locked}) =>
      state = locked ? AppLockState.locked : AppLockState.unlocked;

  void lock() => state = AppLockState.locked;
  void unlock() => state = AppLockState.unlocked;
}
