import 'dart:typed_data';

import 'package:eyo/core/api_client.dart';
import 'package:eyo/core/app_state.dart';
import 'package:eyo/core/ledger.dart';
import 'package:eyo/core/nfc/card_data.dart';
import 'package:eyo/core/pin_security.dart';
import 'package:eyo/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('OfflineLedger', () {
    test('debits purse and queues a transaction', () {
      final l = OfflineLedger()..topUp('AB12', 10000);
      final tx = l.debit('AB12', 2500);
      expect(l.balanceOf('AB12'), 7500);
      expect(l.pending.length, 1);
      expect(tx.signature.length, 8);
    });

    test('rejects overdraft and leaves balance unchanged', () {
      final l = OfflineLedger()..topUp('AB12', 1000);
      expect(
        () => l.debit('AB12', 1001),
        throwsA(isA<InsufficientFundsException>()),
      );
      expect(l.balanceOf('AB12'), 1000);
      expect(l.queue, isEmpty);
    });

    test('rejects non positive amounts and survives json round trip', () {
      final l = OfflineLedger()..topUp('X', 500);
      expect(() => l.debit('X', 0), throwsArgumentError);
      l.debit('X', 200);
      final copy = OfflineLedger.fromJson(l.toJson());
      expect(copy.balanceOf('X'), 300);
      expect(copy.queue.single.amountMinor, 200);
    });
  });

  test('idempotency keys are unique uuids', () {
    final a = newIdempotencyKey();
    final b = newIdempotencyKey();
    expect(a, isNot(b));
    expect(RegExp(r'^[0-9a-f-]{36}$').hasMatch(a), isTrue);
  });

  group('API parsing', () {
    test('parses success envelope', () {
      final r = ApiResponse.parse(
        200,
        '{"success":true,"message":"ok","data":{"balance":12.5}}',
      );
      expect(r.map['balance'], 12.5);
    });

    test('throws friendly error with server message', () {
      expect(
        () => ApiResponse.parse(
          400,
          '{"success":false,"message":"Bad phone","code":"E1"}',
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.message, 'message', 'Bad phone')
              .having((e) => e.code, 'code', 'E1'),
        ),
      );
    });

    test('maps 403 with empty body to permission message', () {
      expect(
        () => ApiResponse.parse(403, ''),
        throwsA(
          isA<ApiException>().having((e) => e.isForbidden, 'forbidden', true),
        ),
      );
    });
  });

  test('money helpers', () {
    expect(parseMinor('1,250.5'), 125050);
    expect(parseMinor('abc'), isNull);
    expect(formatMoney(123456789), 'NGN 1,234,567.89');
  });

  test('card record encodes and decodes, rejects corruption', () {
    final bytes = CardRecord(4200, 3).encode();
    final r = CardRecord.decode(bytes)!;
    expect(r.balanceMinor, 4200);
    expect(r.counter, 3);
    final bad = Uint8List.fromList(bytes)..[5] ^= 1;
    expect(CardRecord.decode(bad), isNull);
  });

  group('rejectedIds', () {
    test('reads rejected lists and failed results', () {
      expect(
        rejectedIds({
          'rejected': [
            'a',
            {'id': 'b'},
          ],
          'results': [
            {'id': 'c', 'status': 'failed'},
            {'id': 'd', 'status': 'ok'},
          ],
        }),
        {'a', 'b', 'c'},
      );
      expect(rejectedIds({}), isEmpty);
    });
  });

  group('PinRecord', () {
    test('pbkdf2 matches RFC 7914 HMAC-SHA256 vector', () {
      final out = PinRecord.pbkdf2('passwd'.codeUnits, 'salt'.codeUnits, 1, 32);
      final hex = out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      expect(
        hex,
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc',
      );
    });

    test('uses a random salt and does not store the raw pin', () {
      final a = PinRecord.create('1234', iterations: 10);
      final b = PinRecord.create('1234', iterations: 10);
      expect(a.salt, isNot(b.salt));
      expect(a.hash, isNot(b.hash));
      expect(a.encode().contains('1234'), isFalse);
    });

    test('accepts correct pin and resets failures', () {
      final r = PinRecord.create('1234', iterations: 10);
      expect(r.verify('0000').ok, isFalse);
      expect(r.failures, 1);
      expect(r.verify('1234').ok, isTrue);
      expect(r.failures, 0);
    });

    test('locks after max attempts, even for the right pin', () {
      final t = DateTime(2025, 1, 1);
      final r = PinRecord.create('1234', iterations: 10);
      PinResult last = const PinResult.ok();
      for (var i = 0; i < kMaxPinAttempts; i++) {
        last = r.verify('9999', now: t);
      }
      expect(last.isLocked, isTrue);
      expect(
        r.verify('1234', now: t.add(const Duration(seconds: 5))).isLocked,
        isTrue,
      );
      expect(
        r.verify('1234', now: t.add(const Duration(seconds: 31))).ok,
        isTrue,
      );
    });

    test('lockout grows and survives a json round trip', () {
      final t = DateTime(2025, 1, 1);
      final r = PinRecord.create('1234', iterations: 10);
      for (var i = 0; i < kMaxPinAttempts; i++) {
        r.verify('9999', now: t);
      }
      final later = t.add(const Duration(minutes: 1));
      PinResult last = const PinResult.ok();
      for (var i = 0; i < kMaxPinAttempts; i++) {
        last = r.verify('9999', now: later);
      }
      expect(last.lockedFor, const Duration(seconds: 60));
      final copy = PinRecord.tryParse(r.encode())!;
      expect(copy.verify('1234', now: later).isLocked, isTrue);
    });

    test('card pins are independent per card', () {
      final a = PinRecord.create('1111', iterations: 10);
      final b = PinRecord.create('2222', iterations: 10);
      expect(a.verify('2222').ok, isFalse);
      expect(b.verify('2222').ok, isTrue);
      expect(b.failures, 0);
    });
  });

  group('ApiClient 401', () {
    test('fires onUnauthorized for an authenticated 401 only', () async {
      final client = MockClient(
        (_) async => http.Response('{"success":false,"message":"x"}', 401),
      );
      var calls = 0;
      final api = ApiClient(client: client)..onUnauthorized = () => calls++;
      await expectLater(api.myWallet(), throwsA(isA<ApiException>()));
      expect(calls, 0);
      api.token = 't';
      await expectLater(api.myWallet(), throwsA(isA<ApiException>()));
      expect(calls, 1);
    });
  });
}
