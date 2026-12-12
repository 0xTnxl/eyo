import 'dart:async';

import 'package:eyo/core/app_state.dart';
import 'package:eyo/core/nfc/card_reader.dart';
import 'package:eyo/features/common.dart';
import 'package:eyo/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeReader implements CardReader {
  FakeReader({
    this.uid = 'AABBCCDD',
    this.writeOk = true,
    this.label = 'Fake reader',
    this.available = true,
    this.readError,
  });
  String uid;
  final String label;
  bool available;
  Object? readError;
  bool writeOk;
  Completer<void>? hang;
  int writes = 0;
  @override
  ReaderKind get kind => ReaderKind.usb;
  @override
  String get name => label;
  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<CardTap> readCard() async {
    if (readError != null) throw readError!;
    return CardTap(uid, null);
  }
  @override
  Future<bool> writeRecord(String uid, Uint8List data) async {
    writes++;
    if (hang != null) await hang!.future;
    return writeOk;
  }

  @override
  Future<void> cancel() async {}
}

Future<AppState> boot(
  WidgetTester tester,
  FakeReader reader, {
  CardReader? phone,
  Map<String, Object> prefs = const {'reader': 'usb'},
}) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => null,
      );
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final n in [
    'dev.fluttercommunity.plus/connectivity',
    'dev.fluttercommunity.plus/connectivity_status',
  ]) {
    m.setMockMethodCallHandler(MethodChannel(n), (call) async => null);
  }
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  final s = AppState(usbReader: reader, phoneReader: phone ?? reader);
  await tester.runAsync(() async {
    await s.init();
    await s.setPin('1234');
    await s.login('0800', 'x');
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(value: s, child: const EyoApp()),
  );
  await tester.pumpAndSettle();
  return s;
}

Future<void> enterPin(WidgetTester tester, String pin) async {
  for (final d in pin.split('')) {
    await tester.tap(find.byKey(Key('pin-$d')));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> tapDone(WidgetTester tester) async {
  expect(find.byKey(const Key('success-done')), findsOneWidget);
  await tester.tap(find.byKey(const Key('success-done')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('act-send')), findsOneWidget, reason: 'home');
  expect(find.byKey(const Key('success-done')), findsNothing);
}

Future<void> pumpUntil(WidgetTester tester, Finder f) async {
  for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(f, findsOneWidget);
}

Future<void> issueSimulated(WidgetTester tester, {String pin = '4321'}) async {
  await tester.tap(find.byKey(const Key('act-issue')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('scan-btn')));
  await pumpUntil(tester, find.byKey(const Key('issue-btn')));
  await tester.enterText(find.byKey(const Key('issue-pin')), pin);
  await tester.enterText(find.byKey(const Key('issue-pin2')), pin);
  await tester.tap(find.byKey(const Key('issue-btn')));
  await pumpUntil(tester, find.byKey(const Key('success-done')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('send: Done returns home', (tester) async {
    await boot(tester, FakeReader());
    await tester.tap(find.byKey(const Key('act-send')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('send-phone')), '0801');
    await tester.tap(find.byKey(const Key('send-btn')));
    await pumpUntil(tester, find.text('Continue'));
    await tester.enterText(find.byKey(const Key('send-amount')), '10');
    await tester.tap(find.byKey(const Key('send-btn')));
    await tester.pumpAndSettle();
    await enterPin(tester, '1234');
    await pumpUntil(tester, find.byKey(const Key('success-done')));
    await tester.pumpAndSettle();
    await tapDone(tester);
  });

  testWidgets('fund: Done returns home', (tester) async {
    await boot(tester, FakeReader());
    await tester.tap(find.byKey(const Key('act-fund')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fund-btn')));
    await pumpUntil(tester, find.byKey(const Key('success-done')));
    await tester.pumpAndSettle();
    await tapDone(tester);
  });

  testWidgets('issue card with real reader: Done returns home', (tester) async {
    final r = FakeReader();
    await boot(tester, r);
    await issueSimulated(tester);
    expect(r.writes, 1);
    await tapDone(tester);
  });

  Future<void> offlinePay(
    WidgetTester tester,
    FakeReader r, {
    bool simulated = false,
  }) async {
    await tester.tap(find.byKey(const Key('act-pay')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pay-amount')), '5');
    if (simulated) {
      await tester.tap(find.byType(ListTile).first);
    } else {
      await tester.tap(find.byKey(const Key('charge-btn')));
    }
    await pumpUntil(tester, find.byKey(const Key('pin-1')));
    await tester.pumpAndSettle();
    await enterPin(tester, '4321');
    await pumpUntil(tester, find.byKey(const Key('success-done')));
    await tester.pumpAndSettle();
  }

  testWidgets('offline pay with reader: Done returns home', (tester) async {
    final r = FakeReader();
    await boot(tester, r);
    await issueSimulated(tester);
    await tapDone(tester);
    await offlinePay(tester, r);
    await tapDone(tester);
  });

  testWidgets('offline pay with simulated tap: Done returns home', (
    tester,
  ) async {
    final r = FakeReader();
    await boot(tester, r);
    await issueSimulated(tester);
    await tapDone(tester);
    await offlinePay(tester, r, simulated: true);
    await tapDone(tester);
  });

  testWidgets('back is blocked while the payment is processing and Done '
      'still returns home', (tester) async {
    final r = FakeReader();
    await boot(tester, r);
    await issueSimulated(tester);
    await tapDone(tester);
    r.hang = Completer<void>();
    await tester.tap(find.byKey(const Key('act-pay')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pay-amount')), '5');
    await tester.tap(find.byKey(const Key('charge-btn')));
    await pumpUntil(tester, find.byKey(const Key('pin-1')));
    await tester.pumpAndSettle();
    await enterPin(tester, '4321');
    await tester.pumpAndSettle();
    expect(find.text('Processing...'), findsOneWidget);
    // System back must not leave the screen mid payment.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pay-status')), findsOneWidget);
    r.hang!.complete();
    await pumpUntil(tester, find.byKey(const Key('success-done')));
    await tester.pumpAndSettle();
    await tapDone(tester);
  });

  testWidgets('a reader that never answers cannot hang the payment', (
    tester,
  ) async {
    final r = FakeReader();
    await boot(tester, r);
    await issueSimulated(tester);
    await tapDone(tester);
    r.hang = Completer<void>(); // never completes
    await tester.tap(find.byKey(const Key('act-pay')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pay-amount')), '5');
    await tester.tap(find.byKey(const Key('charge-btn')));
    await pumpUntil(tester, find.byKey(const Key('pin-1')));
    await tester.pumpAndSettle();
    await enterPin(tester, '4321');
    await tester.pump();
    await tester.pump(kCardWriteTimeout + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('did not answer in time'), findsOneWidget);
    await tapDone(tester);
  });

  testWidgets('back on the success screen goes home', (tester) async {
    await boot(tester, FakeReader());
    await tester.tap(find.byKey(const Key('act-fund')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fund-btn')));
    await pumpUntil(tester, find.byKey(const Key('success-done')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('act-send')), findsOneWidget);
  });

  testWidgets('Done works even when the success screen is the only route', (
    tester,
  ) async {
    // Regression: a success screen that replaced the home route (screen was
    // closed while a request was in flight) used to make Done a no-op.
    final s = await boot(tester, FakeReader());
    s.navigatorKey.currentState!.pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => const SuccessScreen(title: 'Money sent', message: 'x'),
      ),
      (_) => false,
    );
    await tester.pumpAndSettle();
    await tapDone(tester);
  });

  group('reader auto-selection', () {
    testWidgets('USB dongle attached at start selects the USB reader', (
      tester,
    ) async {
      final usb = FakeReader(label: 'ACR122U (USB)');
      final phone = FakeReader(label: 'Phone NFC');
      // No saved choice: previously this always meant the phone reader.
      final s = await boot(tester, usb, phone: phone, prefs: {});
      expect(s.readerKind, ReaderKind.usb);
      expect(s.reader, same(usb));
    });

    testWidgets('no dongle keeps the phone reader', (tester) async {
      final usb = FakeReader(label: 'ACR122U (USB)', available: false);
      final phone = FakeReader(label: 'Phone NFC');
      final s = await boot(tester, usb, phone: phone, prefs: {});
      expect(s.readerKind, ReaderKind.phone);
      expect(s.reader, same(phone));
    });

    testWidgets('plugging in and removing the dongle switches readers', (
      tester,
    ) async {
      final usb = FakeReader(label: 'ACR122U (USB)', available: false);
      final phone = FakeReader(label: 'Phone NFC');
      final s = await boot(tester, usb, phone: phone, prefs: {});
      expect(s.readerKind, ReaderKind.phone);
      usb.available = true;
      await tester.runAsync(() => s.refreshReader('usbAttached'));
      expect(s.readerKind, ReaderKind.usb);
      usb.available = false;
      await tester.runAsync(() => s.refreshReader('usbDetached'));
      expect(s.readerKind, ReaderKind.phone);
      expect(s.readerLog.any((l) => l.contains('usbAttached')), isTrue);
    });

    testWidgets('a pinned reader is not overridden', (tester) async {
      final usb = FakeReader(label: 'ACR122U (USB)');
      final phone = FakeReader(label: 'Phone NFC');
      final s = await boot(
        tester,
        usb,
        phone: phone,
        prefs: {'reader': 'phone', 'readerAuto': false},
      );
      expect(s.readerKind, ReaderKind.phone);
    });

    testWidgets('offline pay uses the USB reader and shows its name', (
      tester,
    ) async {
      final usb = FakeReader(label: 'ACR122U (USB)', uid: 'AABBCCDD');
      final phone = FakeReader(
        label: 'Phone NFC',
        readError: PlatformException(code: 'not_supported'),
      );
      await boot(tester, usb, phone: phone, prefs: {});
      await issueSimulated(tester);
      await tapDone(tester);
      await tester.tap(find.byKey(const Key('act-pay')));
      await tester.pumpAndSettle();
      expect(find.text('Reader: ACR122U (USB)'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('pay-amount')), '5');
      await tester.tap(find.byKey(const Key('charge-btn')));
      await pumpUntil(tester, find.byKey(const Key('pin-1')));
      // The phone reader would have failed with not_supported.
      expect(find.textContaining('not_supported'), findsNothing);
    });

    testWidgets('reader errors show code and message on the pay screen', (
      tester,
    ) async {
      final usb = FakeReader(label: 'ACR122U (USB)');
      await boot(tester, usb, prefs: {});
      await issueSimulated(tester);
      await tapDone(tester);
      usb.readError = CardReaderException('Cannot claim', code: 'claim_failed');
      await tester.tap(find.byKey(const Key('act-pay')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('pay-amount')), '5');
      await tester.tap(find.byKey(const Key('charge-btn')));
      await tester.pumpAndSettle();
      expect(find.text('Cannot claim [claim_failed]'), findsOneWidget);
    });
  });
}
