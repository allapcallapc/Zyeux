import 'package:flutter/material.dart';

/// Christmas palette: pine green, cranberry red, gold, snow. Keep [pine] in
/// step with pubspec.yaml's flutter_launcher_icons colors and
/// web/manifest.json.
class AppColors {
  const AppColors._();

  static const pine = Color(0xFF0F3D2E);
  static const pineLight = Color(0xFF1B5E45);
  static const cranberry = Color(0xFFC62828);
  static const gold = Color(0xFFF9A825);
  static const snow = Color(0xFFFAFAF7);

  /// The four answer colors, Kahoot-style - each with its own shape too
  /// (see AnswerTile), so color-blind guests can tell them apart.
  static const answers = [
    Color(0xFFD32F2F), // red, triangle
    Color(0xFF1565C0), // blue, diamond
    Color(0xFFF9A825), // gold, circle
    Color(0xFF2E7D32), // green, square
  ];

  static ThemeData get theme {
    final scheme = ColorScheme.fromSeed(
      seedColor: pine,
      brightness: Brightness.dark,
    ).copyWith(primary: gold, onPrimary: pine, secondary: cranberry, surface: pineLight);
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: pine,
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
