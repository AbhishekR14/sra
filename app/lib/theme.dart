import 'package:material_ui/material_ui.dart';

/// Colours taken from the association's logo.
const navy = Color(0xFF1B2F6B);
const signalRed = Color(0xFFD7263D);
const present = Color(0xFF1E7B4B);

ThemeData buildTheme() {
  final colors = ColorScheme.fromSeed(seedColor: navy, primary: navy, error: signalRed);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  // Generous sizes: many members are older and will use this outdoors.
  const button = Size(64, 52);
  const buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: const Color(0xFFF6F7FB),
    appBarTheme: const AppBarTheme(
      backgroundColor: navy,
      foregroundColor: Colors.white,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: shape.copyWith(side: const BorderSide(color: Color(0xFFDFE3EE))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: button, shape: shape, textStyle: buttonText),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: button, shape: shape, textStyle: buttonText),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
