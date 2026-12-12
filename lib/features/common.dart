import 'package:material_ui/material_ui.dart';

import '../core/api_client.dart';
import '../core/pin_security.dart';
import '../theme/theme.dart';
import '../widgets/pin_keypad.dart';
import '../widgets/success_check.dart';
import 'home_screen.dart';

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String errorText(Object e) => e is ApiException
    ? e.message
    : e.toString().replaceFirst('Exception: ', '');

/// Bottom sheet asking for the local PIN. Returns true when [verify] accepts it.
Future<bool> confirmPin(
  BuildContext context, {
  required PinResult Function(String) verify,
  String title = 'Enter your PIN',
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: EyoColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _PinSheet(title: title, verify: verify),
  );
  return ok ?? false;
}

class _PinSheet extends StatefulWidget {
  const _PinSheet({required this.title, required this.verify});
  final String title;
  final PinResult Function(String) verify;

  @override
  State<_PinSheet> createState() => _PinSheetState();
}

class _PinSheetState extends State<_PinSheet> {
  String? _error;

  /// Set once the PIN was accepted. The sheet stays on screen while it
  /// animates out, and further key presses must not pop a second route.
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              _error ?? 'Confirm with your 4 digit PIN',
              style: TextStyle(
                color: _error == null ? EyoColors.grey : EyoColors.red,
              ),
            ),
            const SizedBox(height: 20),
            PinKeypad(
              onCompleted: (pin) {
                if (_accepted) return;
                final r = widget.verify(pin);
                if (r.ok) {
                  _accepted = true;
                  Navigator.pop(context, true);
                } else {
                  setState(() => _error = r.message);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Leaves a finished flow and shows the home screen.
///
/// Normally this pops back to the root route. If the success screen somehow
/// is the only route (for example the originating screen was closed while a
/// request was in flight), it replaces itself with the home screen instead of
/// doing nothing.
void goHome(BuildContext context) {
  final nav = Navigator.of(context);
  if (nav.canPop()) {
    nav.popUntil((r) => r.isFirst);
  } else {
    nav.pushReplacement(MaterialPageRoute(builder: (_) => const HomeScreen()));
  }
}

class SuccessScreen extends StatelessWidget {
  const SuccessScreen({
    super.key,
    required this.title,
    required this.message,
    this.details = const [],
  });
  final String title;
  final String message;
  final List<String> details;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) goHome(context);
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Spacer(),
                const SuccessCheck(),
                const SizedBox(height: 28),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: EyoColors.grey, fontSize: 16),
                ),
                for (final d in details)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      d,
                      style: const TextStyle(color: EyoColors.grey),
                    ),
                  ),
                const Spacer(),
                FilledButton(
                  key: const Key('success-done'),
                  onPressed: () => goHome(context),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Text(
      text,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
    ),
  );
}
