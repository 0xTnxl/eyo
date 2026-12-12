
import 'package:eyo/core/nfc/card_data.dart';
import 'package:eyo/core/nfc/card_reader.dart';
import 'package:eyo/core/nfc/usb_acr122u_reader.dart';
import 'package:eyo/features/reader_test_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('com.mhetlabs.eyo/acr122u');

/// Installs a fake native side. [handler] returns the result or throws
/// PlatformException.
void fakeNative(Future<Object?> Function(MethodCall call) handler) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, handler);
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );
}

UsbAcr122uReader fastReader() => UsbAcr122uReader(
  channel: _channel,
  pollInterval: const Duration(milliseconds: 5),
  readTimeout: const Duration(milliseconds: 300),
  callTimeout: const Duration(milliseconds: 200),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('listReaders and isAvailable', () async {
    fakeNative(
      (c) async => c.method == 'listReaders'
          ? [
              {'name': 'ACR122U', 'hasPermission': true},
            ]
          : null,
    );
    expect(await fastReader().isAvailable(), isTrue);
  });

  test('isAvailable is false when the plugin is missing', () async {
    expect(await fastReader().isAvailable(), isFalse);
  });

  test('readCard polls through no_card then returns UID and block', () async {
    var polls = 0;
    final rec = CardRecord(1234, 2).encode();
    fakeNative((c) async {
      switch (c.method) {
        case 'requestPermission':
          return true;
        case 'readUid':
          if (++polls < 3) {
            throw PlatformException(code: 'no_card', message: 'No card');
          }
          return Uint8List.fromList([0x04, 0xA1, 0xB2, 0xC3]);
        case 'readBlock':
          expect(c.arguments['block'], CardRecord.block);
          return rec;
      }
      return null;
    });
    final tap = await fastReader().readCard();
    expect(polls, 3);
    expect(tap.uid, '04A1B2C3');
    expect(CardRecord.decode(tap.record)!.balanceMinor, 1234);
  });

  test('readCard keeps the UID when the block cannot be read', () async {
    fakeNative((c) async {
      switch (c.method) {
        case 'requestPermission':
          return true;
        case 'readUid':
          return Uint8List.fromList([1, 2, 3, 4]);
        case 'readBlock':
          throw PlatformException(
            code: 'apdu_failed',
            message: 'Card authentication failed (status 6300)',
          );
      }
      return null;
    });
    final tap = await fastReader().readCard();
    expect(tap.uid, '01020304');
    expect(tap.record, isNull);
    expect(tap.recordError, contains('authentication'));
  });

  test('readCard times out with a clear message when no card', () async {
    fakeNative((c) async {
      if (c.method == 'requestPermission') return true;
      throw PlatformException(code: 'no_card', message: 'No card');
    });
    await expectLater(
      fastReader().readCard(),
      throwsA(
        isA<CardReaderException>().having(
          (e) => e.message,
          'message',
          contains('No card detected'),
        ),
      ),
    );
  });

  test('USB errors are surfaced, not reported as no card', () async {
    fakeNative((c) async {
      if (c.method == 'requestPermission') return true;
      throw PlatformException(code: 'usb_io', message: 'USB read failed');
    });
    await expectLater(
      fastReader().readCard(),
      throwsA(
        isA<CardReaderException>().having(
          (e) => e.message,
          'message',
          'USB read failed',
        ),
      ),
    );
  });

  test('permission denied and missing reader are reported', () async {
    fakeNative((c) async => false);
    await expectLater(
      fastReader().readCard(),
      throwsA(isA<CardReaderException>()),
    );
    fakeNative((c) async {
      throw PlatformException(
        code: 'no_reader',
        message: 'ACR122U not connected',
      );
    });
    await expectLater(
      fastReader().readCard(),
      throwsA(
        isA<CardReaderException>().having(
          (e) => e.message,
          'message',
          'ACR122U not connected',
        ),
      ),
    );
  });

  test('cancel stops a pending readCard', () async {
    fakeNative((c) async {
      if (c.method == 'requestPermission') return true;
      throw PlatformException(code: 'no_card', message: 'No card');
    });
    final r = UsbAcr122uReader(
      channel: _channel,
      pollInterval: const Duration(milliseconds: 5),
      readTimeout: const Duration(seconds: 30),
    );
    final f = r.readCard();
    final check = expectLater(
      f,
      throwsA(
        isA<CardReaderException>().having(
          (e) => e.message,
          'message',
          'Cancelled',
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await r.cancel();
    await check;
  });

  test('a native call that never answers times out', () async {
    fakeNative((c) => Future<Object?>.delayed(const Duration(seconds: 5)));
    await expectLater(
      fastReader().requestPermission(),
      throwsA(isA<CardReaderException>()),
    );
  });

  group('writeRecord', () {
    final data = CardRecord(10, 1).encode();

    test('writes when the same card is on the reader', () async {
      MethodCall? write;
      fakeNative((c) async {
        if (c.method == 'readUid') return Uint8List.fromList([1, 2, 3, 4]);
        if (c.method == 'writeBlock') {
          write = c;
          return true;
        }
        return null;
      });
      expect(await fastReader().writeRecord('01020304', data), isTrue);
      expect(write!.arguments['block'], CardRecord.block);
      expect(write!.arguments['data'], data);
    });

    test('refuses to write a different card', () async {
      var wrote = false;
      fakeNative((c) async {
        if (c.method == 'readUid') return Uint8List.fromList([9, 9, 9, 9]);
        if (c.method == 'writeBlock') wrote = true;
        return true;
      });
      await expectLater(
        fastReader().writeRecord('01020304', data),
        throwsA(isA<CardReaderException>()),
      );
      expect(wrote, isFalse);
    });

    test('reports a removed card', () async {
      fakeNative((c) async {
        throw PlatformException(code: 'no_card', message: 'No card');
      });
      await expectLater(
        fastReader().writeRecord('01020304', data),
        throwsA(isA<CardReaderException>()),
      );
    });
  });

  group('ReaderTestScreen', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(home: ReaderTestScreen(reader: fastReader())),
      );
    }

    String output(WidgetTester tester) => tester
        .widget<SelectableText>(find.byKey(const Key('reader-output')))
        .data!;

    testWidgets('detect lists readers', (tester) async {
      fakeNative(
        (c) async => [
          {
            'name': 'ACS ACR122U',
            'deviceName': '/dev/bus/usb/001/002',
            'hasPermission': false,
            'vendorId': 0x072F,
            'productId': 0x2200,
            'interfaces': 1,
          },
        ],
      );
      await open(tester);
      await tester.tap(find.byKey(const Key('reader-detect')));
      await tester.pumpAndSettle();
      expect(output(tester), contains('ACS ACR122U'));
      expect(output(tester), contains('072f:2200'));
      expect(output(tester), contains('not granted'));
    });

    testWidgets('detect explains when nothing is attached', (tester) async {
      fakeNative((c) async => <Object?>[]);
      await open(tester);
      await tester.tap(find.byKey(const Key('reader-detect')));
      await tester.pumpAndSettle();
      expect(output(tester), contains('No ACR122U found'));
    });

    testWidgets('tap test shows UID and raw block', (tester) async {
      final rec = CardRecord(5000, 1).encode();
      fakeNative((c) async {
        switch (c.method) {
          case 'requestPermission':
            return true;
          case 'firmware':
            return 'ACR122U216';
          case 'readUid':
            return Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]);
          case 'readBlock':
            return rec;
        }
        return null;
      });
      await open(tester);
      await tester.tap(find.byKey(const Key('reader-tap')));
      await tester.pumpAndSettle();
      final o = output(tester);
      expect(o, contains('ACR122U216'));
      expect(o, contains('UID: DEADBEEF'));
      expect(o, contains(bytesToHex(rec)));
      expect(o, contains('balance 5000'));
    });

    testWidgets('tap test shows errors verbatim', (tester) async {
      fakeNative((c) async {
        throw PlatformException(
          code: 'no_reader',
          message: 'ACR122U not connected',
        );
      });
      await open(tester);
      await tester.tap(find.byKey(const Key('reader-tap')));
      await tester.pumpAndSettle();
      expect(output(tester), contains('ERROR: ACR122U not connected'));
    });
  });
}
