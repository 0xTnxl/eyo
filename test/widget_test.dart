import 'package:eyo/widgets/pin_keypad.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PinKeypad reports PIN after 4 digits and supports backspace', (
    tester,
  ) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PinKeypad(onCompleted: (p) => result = p)),
      ),
    );
    await tester.tap(find.byKey(const Key('pin-1')));
    await tester.tap(find.byKey(const Key('pin-9')));
    await tester.tap(find.byKey(const Key('pin-back')));
    await tester.tap(find.byKey(const Key('pin-2')));
    await tester.tap(find.byKey(const Key('pin-3')));
    await tester.tap(find.byKey(const Key('pin-4')));
    await tester.pumpAndSettle();
    expect(result, '1234');
  });
}
