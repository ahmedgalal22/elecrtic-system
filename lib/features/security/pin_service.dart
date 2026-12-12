import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/utils/money.dart';

const pinMinimumLength = 4;
const pinMaximumLength = 6;
const pinIterations = 100000;
const pinAlgorithm = 'pbkdf2-hmac-sha256';
const pinKeyLength = 32;

const _pinKey = 'lock.pin.v1';
const _attemptKey = 'lock.attempts.v1';
const _biometricKey = 'lock.biometric.v1';

/// Escalating lockout after repeated failures (§22.3). The counter only resets
/// after a successful verification, and it is stored outside the settings table.
const lockoutSchedule = <int>[0, 0, 0, 0, 30, 60, 120, 300, 900, 1800];
const lockoutCapSeconds = 1800;

class _DigestSink implements Sink<Digest> {
  final events = <Digest>[];
  @override
  void add(Digest value) => events.add(value);
  @override
  void close() {}
}

/// HMAC-SHA256 with the pads precomputed, so PBKDF2 iterations avoid rebuilding
/// the key schedule on every call.
class _HmacSha256 {
  _HmacSha256(List<int> key) {
    final normalized = Uint8List(64);
    if (key.length > 64) {
      final sink = _DigestSink();
      final hasher = sha256.startChunkedConversion(sink);
      hasher
        ..add(key)
        ..close();
      normalized.setRange(0, 32, sink.events.single.bytes);
    } else {
      normalized.setRange(0, key.length, key);
    }
    _inner = Uint8List(64);
    _outer = Uint8List(64);
    for (var i = 0; i < 64; i++) {
      _inner[i] = 0x36 ^ normalized[i];
      _outer[i] = 0x5c ^ normalized[i];
    }
  }

  late final Uint8List _inner;
  late final Uint8List _outer;

  Uint8List call(List<int> message) {
    final innerSink = _DigestSink();
    final inner = sha256.startChunkedConversion(innerSink);
    inner
      ..add(_inner)
      ..add(message)
      ..close();
    final outerSink = _DigestSink();
    final outer = sha256.startChunkedConversion(outerSink);
    outer
      ..add(_outer)
      ..add(innerSink.events.single.bytes)
      ..close();
    return Uint8List.fromList(outerSink.events.single.bytes);
  }
}

Uint8List pbkdf2Sha256({
  required List<int> password,
  required List<int> salt,
  required int iterations,
  required int length,
}) {
  if (iterations < 1) throw ArgumentError.value(iterations, 'iterations');
  final hmac = _HmacSha256(password);
  final blocks = (length + 31) ~/ 32;
  final output = Uint8List(blocks * 32);
  for (var block = 1; block <= blocks; block++) {
    final seed = Uint8List(salt.length + 4)..setRange(0, salt.length, salt);
    final index = ByteData(4)..setUint32(0, block, Endian.big);
    seed.setRange(salt.length, salt.length + 4, index.buffer.asUint8List());
    var u = hmac(seed);
    final accumulated = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac(u);
      for (var j = 0; j < 32; j++) {
        accumulated[j] ^= u[j];
      }
    }
    output.setRange((block - 1) * 32, block * 32, accumulated);
  }
  return Uint8List.sublistView(output, 0, length);
}

class PinRecord {
  const PinRecord({
    required this.iterations,
    required this.salt,
    required this.hash,
    required this.algorithm,
  });
  final int iterations;
  final Uint8List salt, hash;
  final String algorithm;

  Map<String, Object?> toJson() => {
    'algorithm': algorithm,
    'iterations': iterations,
    'salt': base64Encode(salt),
    'hash': base64Encode(hash),
  };

  static PinRecord fromJson(Object? value) {
    if (value is! Map<String, Object?>) {
      throw const FormatException('Invalid PIN record');
    }
    final algorithm = value['algorithm'];
    final iterations = value['iterations'];
    final salt = value['salt'];
    final hash = value['hash'];
    if (algorithm != pinAlgorithm ||
        iterations is! int ||
        iterations < pinIterations ||
        salt is! String ||
        hash is! String) {
      throw const FormatException('Invalid PIN record');
    }
    return PinRecord(
      algorithm: algorithm as String,
      iterations: iterations,
      salt: base64Decode(salt),
      hash: base64Decode(hash),
    );
  }
}

enum PinFailure { wrong, blocked, notConfigured }

class PinResult {
  const PinResult.success() : failure = null, remaining = Duration.zero;
  const PinResult.failure(this.failure, this.remaining);
  final PinFailure? failure;
  final Duration remaining;
  bool get ok => failure == null;
}

class PinService {
  PinService({FlutterSecureStorage? storage, Random? random})
    : _storage = storage ?? const FlutterSecureStorage(),
      _random = random ?? Random.secure();

  final FlutterSecureStorage _storage;
  final Random _random;

  Future<PinRecord?> record() async {
    final stored = await _storage.read(key: _pinKey);
    if (stored == null) return null;
    return PinRecord.fromJson(jsonDecode(stored));
  }

  Future<bool> hasPin() async => await _storage.read(key: _pinKey) != null;

  Future<void> setPin(String pin) async {
    final digits = latinDigits(pin);
    if (!RegExp(
      '^[0-9]{$pinMinimumLength,$pinMaximumLength}\$',
    ).hasMatch(digits)) {
      throw const FormatException('الرقم السري من 4 إلى 6 أرقام.');
    }
    final salt = Uint8List.fromList([
      for (var i = 0; i < 16; i++) _random.nextInt(256),
    ]);
    final hash = await Isolate.run(
      () => pbkdf2Sha256(
        password: utf8.encode(digits),
        salt: salt,
        iterations: pinIterations,
        length: pinKeyLength,
      ),
    );
    final record = PinRecord(
      iterations: pinIterations,
      salt: salt,
      hash: hash,
      algorithm: pinAlgorithm,
    );
    await _storage.write(key: _pinKey, value: jsonEncode(record.toJson()));
    await clearAttempts();
  }

  Future<void> removePin() async {
    await _storage.delete(key: _pinKey);
    await _storage.delete(key: _biometricKey);
    await clearAttempts();
  }

  Future<bool> biometricEnabled() async =>
      await _storage.read(key: _biometricKey) == 'true';

  Future<void> setBiometricEnabled(bool value) =>
      _storage.write(key: _biometricKey, value: value.toString());

  Future<PinResult> verify(String pin) async {
    final stored = await record();
    if (stored == null) {
      return const PinResult.failure(PinFailure.notConfigured, Duration.zero);
    }
    final remaining = await blockedFor();
    if (remaining > Duration.zero) {
      return PinResult.failure(PinFailure.blocked, remaining);
    }
    final candidate = await Isolate.run(
      () => pbkdf2Sha256(
        password: utf8.encode(latinDigits(pin)),
        salt: stored.salt,
        iterations: stored.iterations,
        length: stored.hash.length,
      ),
    );
    if (_constantTimeEquals(candidate, stored.hash)) {
      await clearAttempts();
      return const PinResult.success();
    }
    final wait = await _registerFailure();
    return PinResult.failure(
      wait > Duration.zero ? PinFailure.blocked : PinFailure.wrong,
      wait,
    );
  }

  Future<Duration> blockedFor() async {
    final state = await _attempts();
    final until = state['blocked_until'];
    if (until is! int) return Duration.zero;
    final remaining = until - DateTime.now().millisecondsSinceEpoch;
    return remaining > 0 ? Duration(milliseconds: remaining) : Duration.zero;
  }

  Future<Duration> _registerFailure() async {
    final state = await _attempts();
    final failures = (state['failures'] as int? ?? 0) + 1;
    final seconds = failures < lockoutSchedule.length
        ? lockoutSchedule[failures]
        : lockoutCapSeconds;
    final blockedUntil = seconds == 0
        ? 0
        : DateTime.now().millisecondsSinceEpoch + seconds * 1000;
    await _storage.write(
      key: _attemptKey,
      value: jsonEncode({'failures': failures, 'blocked_until': blockedUntil}),
    );
    return Duration(seconds: seconds);
  }

  Future<int> failureCount() async =>
      (await _attempts())['failures'] as int? ?? 0;

  Future<void> clearAttempts() async {
    await _storage.delete(key: _attemptKey);
  }

  Future<Map<String, Object?>> _attempts() async {
    final stored = await _storage.read(key: _attemptKey);
    if (stored == null) return const {};
    final decoded = jsonDecode(stored);
    return decoded is Map<String, Object?> ? decoded : const {};
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
