import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// PIN dots plus a 3x4 numeric keypad. Calls [onCompleted] when [length] digits are entered.
class PinKeypad extends StatefulWidget {
  const PinKeypad({
    super.key,
    required this.onCompleted,
    this.length = 4,
    this.title,
  });

  final int length;
  final String? title;
  final ValueChanged<String> onCompleted;

  @override
  State<PinKeypad> createState() => _PinKeypadState();
}

class _PinKeypadState extends State<PinKeypad> {
  String _pin = '';

  void _tap(String digit) {
    if (_pin.length >= widget.length) return;
    setState(() => _pin += digit);
    if (_pin.length == widget.length) {
      final done = _pin;
      Future.microtask(() {
        if (!mounted) return;
        widget.onCompleted(done);
        setState(() => _pin = '');
      });
    }
  }

  void _back() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Widget _key(String label, {VoidCallback? onTap, Widget? child, Key? key}) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(40),
          onTap: onTap,
          child: SizedBox(
            height: 64,
            child: Center(
              child:
                  child ??
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(List<String> digits) => Row(
    children: [
      for (final d in digits) _key(d, key: Key('pin-$d'), onTap: () => _tap(d)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              widget.title!,
              style: const TextStyle(fontSize: 16, color: EyoColors.grey),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < widget.length; i++)
              Container(
                key: Key('pin-dot-$i'),
                margin: const EdgeInsets.symmetric(horizontal: 8),
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < _pin.length ? EyoColors.black : Colors.transparent,
                  border: Border.all(color: EyoColors.black, width: 1.5),
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        _row(['1', '2', '3']),
        _row(['4', '5', '6']),
        _row(['7', '8', '9']),
        Row(
          children: [
            _key('', child: const SizedBox()),
            _key('0', key: const Key('pin-0'), onTap: () => _tap('0')),
            _key(
              '',
              key: const Key('pin-back'),
              onTap: _back,
              child: const Icon(Icons.backspace_outlined),
            ),
          ],
        ),
      ],
    );
  }
}
