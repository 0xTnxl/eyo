import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// Green circle with an animated check mark.
class SuccessCheck extends StatelessWidget {
  const SuccessCheck({super.key, this.size = 96});
  final double size;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 600),
      curve: Curves.elasticOut,
      builder: (context, t, _) => Transform.scale(
        scale: t.clamp(0.0, 1.2),
        child: Container(
          width: size,
          height: size,
          decoration: const BoxDecoration(
            color: EyoColors.green,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.check, color: Colors.white, size: size * 0.55),
        ),
      ),
    );
  }
}
