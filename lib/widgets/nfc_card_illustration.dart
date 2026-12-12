import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Black NFC card drawn with CustomPaint: chip, contactless waves, name line.
class NfcCardIllustration extends StatelessWidget {
  const NfcCardIllustration({super.key, this.label = 'EYO', this.subtitle});
  final String label;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1.586,
      child: CustomPaint(
        painter: _CardPainter(label, subtitle),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _CardPainter extends CustomPainter {
  _CardPainter(this.label, this.subtitle);
  final String label;
  final String? subtitle;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height * 0.08),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1C1C1C), Color(0xFF000000)],
        ).createShader(Offset.zero & size),
    );
    // chip
    final chip = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        size.width * 0.08,
        size.height * 0.34,
        size.width * 0.14,
        size.height * 0.2,
      ),
      Radius.circular(size.height * 0.03),
    );
    canvas.drawRRect(chip, Paint()..color = const Color(0xFFD9D9D9));
    final line = Paint()
      ..color = Colors.black26
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(chip.left, chip.center.dy),
      Offset(chip.right, chip.center.dy),
      line,
    );
    canvas.drawLine(
      Offset(chip.center.dx, chip.top),
      Offset(chip.center.dx, chip.bottom),
      line,
    );
    // contactless waves
    final wave = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.height * 0.018
      ..strokeCap = StrokeCap.round;
    final c = Offset(size.width * 0.78, size.height * 0.22);
    for (var i = 1; i <= 3; i++) {
      final r = size.height * 0.05 * i;
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        -math.pi / 4,
        math.pi / 2,
        false,
        wave,
      );
    }
    _text(
      canvas,
      label,
      Offset(size.width * 0.08, size.height * 0.08),
      size.height * 0.11,
      FontWeight.w800,
      Colors.white,
    );
    _text(
      canvas,
      subtitle ?? '•••• •••• ••••',
      Offset(size.width * 0.08, size.height * 0.74),
      size.height * 0.085,
      FontWeight.w500,
      Colors.white70,
    );
  }

  void _text(
    Canvas canvas,
    String text,
    Offset at,
    double fontSize,
    FontWeight weight,
    Color color,
  ) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: weight,
          color: color,
          letterSpacing: 1.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_CardPainter old) =>
      old.label != label || old.subtitle != subtitle;
}
