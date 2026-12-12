import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../theme/theme.dart';
import '../widgets/nfc_card_illustration.dart';
import '../widgets/pin_keypad.dart';

/// Welcome page, then local PIN creation on first launch.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _settingPin = false;
  String? _first;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _settingPin ? _pinStep(context) : _welcome(),
        ),
      ),
    );
  }

  Widget _welcome() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 24),
      const Text(
        'Eyo',
        style: TextStyle(fontSize: 40, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 8),
      const Text(
        'Pay with a tap. Even when you are offline.',
        style: TextStyle(fontSize: 18, color: EyoColors.grey),
      ),
      const Spacer(),
      const NfcCardIllustration(subtitle: 'TAP TO PAY'),
      const Spacer(),
      FilledButton(
        key: const Key('get-started'),
        onPressed: () => setState(() => _settingPin = true),
        child: const Text('Get started'),
      ),
    ],
  );

  Widget _pinStep(BuildContext context) => Column(
    children: [
      const SizedBox(height: 24),
      Text(
        _first == null ? 'Create a PIN' : 'Confirm your PIN',
        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      Text(
        _error ?? 'You will use it to confirm payments on this device.',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: _error == null ? EyoColors.grey : EyoColors.red,
        ),
      ),
      const Spacer(),
      PinKeypad(
        onCompleted: (pin) {
          if (_first == null) {
            setState(() {
              _first = pin;
              _error = null;
            });
          } else if (_first == pin) {
            context.read<AppState>().setPin(pin);
          } else {
            setState(() {
              _first = null;
              _error = 'PINs did not match. Start again.';
            });
          }
        },
      ),
      const Spacer(),
    ],
  );
}
