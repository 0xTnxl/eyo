import 'dart:typed_data';

import 'package:eyo/core/api_client.dart';
import 'package:eyo/core/app_state.dart';
import 'package:eyo/core/ledger.dart';
import 'package:eyo/core/nfc/card_data.dart';
import 'package:eyo/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';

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
          'rejected': ['a', {'id': 'b'}],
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
}
