import 'package:flutter/services.dart';

const secureScreenChannel = MethodChannel('electrician/secure');

/// FLAG_SECURE while the lock screen is visible (§22.6). Failures are ignored:
/// the lock still gates the app on devices that cannot honour the flag.
Future<void> setSecureScreen(bool enabled) async {
  try {
    await secureScreenChannel.invokeMethod<void>('setSecure', enabled);
  } on MissingPluginException {
    // Not running on Android; nothing to protect.
  } on PlatformException {
    // The platform refused the flag; the lock itself is unaffected.
  }
}
