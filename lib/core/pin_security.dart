import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Wrong attempts allowed before a lockout starts.
const kMaxPinAttempts = 5;
const kBaseLockout = Duration(seconds: 30);
const kMaxLockout = Duration(minutes: 15);
const kPinIterations = 10000;

/// Outcome of a PIN check.
class PinResult {
  const PinResult.ok() : ok = true, lockedFor = null, attemptsLeft = null;
  const PinResult.wrong(int this.attemptsLeft) : ok = false, lockedFor = null;
  const PinResult.locked(Duration this.lockedFor)
    : ok = false,
      attemptsLeft = null;

  final bool ok;
  final Duration? lockedFor;
  final int? attemptsLeft;
  bool get isLocked => lockedFor != null;

  String get message {
    if (ok) return '';
    final l = lockedFor;
    if (l != null) {
      final s = l.inSeconds + 1;
      return 'Too many wrong PINs. Try again in '
          '${s >= 60 ? '${(s / 60).ceil()} min' : '$s s'}.';
    }
    return attemptsLeft == 1
        ? 'Wrong PIN. 1 attempt left before lockout.'
        : 'Wrong PIN, try again';
  }
}

/// A salted PBKDF2-HMAC-SHA256 PIN hash plus a persisted failure counter
/// and lockout deadline. Used for the app PIN and for each card PIN.
class PinRecord {
  PinRecord({
    required this.salt,
    required this.hash,
    this.iterations = kPinIterations,
    this.failures = 0,
    this.lockedUntilMs = 0,
  });

  final String salt; // base64
  final String hash; // hex
  final int iterations;
  int failures;
  int lockedUntilMs;

  /// Creates a record with a fresh random salt.
  factory PinRecord.create(
    String pin, {
    Random? random,
    int iterations = kPinIterations,
  }) {
    final rnd = random ?? Random.secure();
    final saltBytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return PinRecord(
      salt: base64Encode(saltBytes),
      hash: derive(pin, saltBytes, iterations),
      iterations: iterations,
    );
  }

  static String derive(String pin, List<int> salt, int iterations) {
    final key = pbkdf2(utf8.encode(pin), salt, iterations, 32);
    return key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// PBKDF2 with HMAC-SHA256 (RFC 8018).
  static List<int> pbkdf2(
    List<int> password,
    List<int> salt,
    int iterations,
    int length,
  ) {
    final hmac = Hmac(sha256, password);
    final out = <int>[];
    var block = 1;
    while (out.length < length) {
      final idx = [
        (block >> 24) & 0xff,
        (block >> 16) & 0xff,
        (block >> 8) & 0xff,
        block & 0xff,
      ];
      var u = hmac.convert([...salt, ...idx]).bytes;
      final t = List<int>.from(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      out.addAll(t);
      block++;
    }
    return out.sublist(0, length);
  }

  Duration? lockRemaining(DateTime now) {
    final left = lockedUntilMs - now.millisecondsSinceEpoch;
    return left > 0 ? Duration(milliseconds: left) : null;
  }

  /// Checks [pin]. Mutates the failure counter and lockout; callers must
  /// persist the record afterwards. While locked the PIN is not evaluated.
  PinResult verify(String pin, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final locked = lockRemaining(t);
    if (locked != null) return PinResult.locked(locked);
    final candidate = derive(pin, base64Decode(salt), iterations);
    if (_constEq(candidate, hash)) {
      failures = 0;
      lockedUntilMs = 0;
      return const PinResult.ok();
    }
    failures++;
    if (failures % kMaxPinAttempts == 0) {
      final step = failures ~/ kMaxPinAttempts - 1;
      var d = kBaseLockout * (1 << (step > 10 ? 10 : step));
      if (d > kMaxLockout) d = kMaxLockout;
      lockedUntilMs = t.millisecondsSinceEpoch + d.inMilliseconds;
      return PinResult.locked(d);
    }
    return PinResult.wrong(kMaxPinAttempts - failures % kMaxPinAttempts);
  }

  static bool _constEq(String a, String b) {
    if (a.length != b.length) return false;
    var r = 0;
    for (var i = 0; i < a.length; i++) {
      r |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return r == 0;
  }

  Map<String, dynamic> toJson() => {
    'salt': salt,
    'hash': hash,
    'iterations': iterations,
    'failures': failures,
    'lockedUntilMs': lockedUntilMs,
  };

  static PinRecord? tryParse(String? s) {
    if (s == null) return null;
    try {
      final j = jsonDecode(s) as Map;
      return PinRecord(
        salt: j['salt'] as String,
        hash: j['hash'] as String,
        iterations: j['iterations'] as int,
        failures: j['failures'] as int? ?? 0,
        lockedUntilMs: j['lockedUntilMs'] as int? ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode(toJson());
}
