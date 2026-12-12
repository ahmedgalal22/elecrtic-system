import 'dart:convert';
import 'dart:typed_data';

import 'package:electrician/features/security/pin_service.dart';
import 'package:flutter_test/flutter_test.dart';

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('PBKDF2-HMAC-SHA256 matches published vectors', () {
    expect(
      hex(
        pbkdf2Sha256(
          password: utf8.encode('password'),
          salt: utf8.encode('salt'),
          iterations: 1,
          length: 32,
        ),
      ),
      '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    );
    expect(
      hex(
        pbkdf2Sha256(
          password: utf8.encode('password'),
          salt: utf8.encode('salt'),
          iterations: 2,
          length: 32,
        ),
      ),
      'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
    );
    expect(
      hex(
        pbkdf2Sha256(
          password: utf8.encode('password'),
          salt: utf8.encode('salt'),
          iterations: 4096,
          length: 32,
        ),
      ),
      'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    );
  });

  test('100,000 iterations stay usable on the host', () {
    final watch = Stopwatch()..start();
    final derived = pbkdf2Sha256(
      password: utf8.encode('1234'),
      salt: Uint8List(16),
      iterations: pinIterations,
      length: 32,
    );
    watch.stop();
    expect(derived.length, 32);
    // Recorded for the device comparison; the hard floor is the iteration count.
    // ignore: avoid_print
    print('PBKDF2 100k host: ${watch.elapsedMilliseconds} ms');
  });
}
