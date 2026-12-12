import 'package:material_ui/material_ui.dart';

class EyoColors {
  static const black = Color(0xFF0A0A0A);
  static const white = Color(0xFFFFFFFF);
  static const grey = Color(0xFF6B6B6B);
  static const line = Color(0xFFE6E6E6);
  static const surface = Color(0xFFF5F5F5);
  static const green = Color(0xFF16A34A);
  static const red = Color(0xFFDC2626);
}

ThemeData buildEyoTheme() {
  const radius = BorderRadius.all(Radius.circular(14));
  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: EyoColors.white,
    colorScheme: const ColorScheme.light(
      primary: EyoColors.black,
      onPrimary: EyoColors.white,
      surface: EyoColors.white,
      onSurface: EyoColors.black,
      error: EyoColors.red,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: EyoColors.white,
      foregroundColor: EyoColors.black,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: EyoColors.black,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: EyoColors.black,
        foregroundColor: EyoColors.white,
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: EyoColors.black,
        minimumSize: const Size.fromHeight(54),
        side: const BorderSide(color: EyoColors.black),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: EyoColors.surface,
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(EyoColors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? EyoColors.black : EyoColors.line,
      ),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: EyoColors.black,
      contentTextStyle: TextStyle(color: EyoColors.white),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

String formatMoney(int minor, [String currency = 'NGN']) {
  final sign = minor < 0 ? '-' : '';
  final abs = minor.abs();
  final whole = (abs ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  final cents = (abs % 100).toString().padLeft(2, '0');
  return '$sign$currency $whole.$cents';
}

/// Parses user text such as "1,250.5" into minor units. Returns null if invalid.
int? parseMinor(String input) {
  final cleaned = input.replaceAll(',', '').trim();
  if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(cleaned)) return null;
  final parts = cleaned.split('.');
  final whole = int.parse(parts[0]);
  final frac = parts.length > 1 ? int.parse(parts[1].padRight(2, '0')) : 0;
  return whole * 100 + frac;
}
