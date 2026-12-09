import 'package:flutter/material.dart';

/// Christmas night palette: night blue (behind ChristmasBackground's
/// garland and snowy forest), cranberry red, gold, snow. Keep [night] in
/// step with pubspec.yaml's flutter_launcher_icons colors and
/// web/manifest.json.
class AppColors {
  const AppColors._();

  static const night = Color(0xFF0B1630);
  static const nightLight = Color(0xFF1A2A52);
  static const cranberry = Color(0xFFC62828);
  static const gold = Color(0xFFF9A825);
  static const snow = Color(0xFFFAFAF7);

  /// The four answer colors, Kahoot-style (see AnswerTile).
  static const answers = [
    Color(0xFFD32F2F), // red
    Color(0xFF1565C0), // blue
    Color(0xFFF9A825), // gold
    Color(0xFF2E7D32), // green
  ];

  static ThemeData get theme {
    final scheme = ColorScheme.fromSeed(
      seedColor: night,
      brightness: Brightness.dark,
    ).copyWith(primary: gold, onPrimary: night, secondary: cranberry, surface: nightLight);
    return ThemeData(
      colorScheme: scheme,
      // ChristmasBackground shows through every screen.
      scaffoldBackgroundColor: Colors.transparent,
      // Night-blue cards, a little see-through over the snowy forest.
      cardTheme: CardThemeData(color: nightLight.withValues(alpha: 0.85)),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      useMaterial3: true,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 56),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}
