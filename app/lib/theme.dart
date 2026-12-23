import 'package:material_ui/material_ui.dart';

// Colours taken from the association's logo.
const navy = Color(0xFF1B2F6B);
const _red = Color(0xFFD7263D);

/// Colours that are readable on the current light or dark background.
extension AppColors on BuildContext {
  Color _pick(Color light, Color dark) => Theme.of(this).brightness == Brightness.dark ? dark : light;

  Color get accent => _pick(navy, const Color(0xFFB5C4FF));
  Color get danger => _pick(_red, const Color(0xFFFF8F98));
  Color get good => _pick(const Color(0xFF1E7B4B), const Color(0xFF74D6A0));
  Color get caution => _pick(const Color(0xFF9A5B00), const Color(0xFFF3BA6A));
  Color get muted => _pick(Colors.black54, Colors.white70);
  Color get faint => _pick(Colors.black38, Colors.white38);
  Color get tint => _pick(const Color(0xFFE3E8F6), const Color(0xFF2C3658));

  /// Cards, menus and input boxes.
  Color get surface => _pick(Colors.white, _darkSurface);
}

const _darkSurface = Color(0xFF1B2030);

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final surface = dark ? _darkSurface : Colors.white;
  final colors = dark
      ? ColorScheme.fromSeed(seedColor: navy, brightness: brightness, primary: const Color(0xFFB5C4FF), onPrimary: const Color(0xFF14224F))
      : ColorScheme.fromSeed(seedColor: navy, primary: navy, error: _red);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  // Generous sizes: many members are older and will use this outdoors.
  const button = Size(64, 52);
  const buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: dark ? const Color(0xFF11141D) : const Color(0xFFF6F7FB),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF16203F) : navy,
      foregroundColor: Colors.white,
      titleTextStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: shape.copyWith(side: BorderSide(color: dark ? const Color(0xFF30374C) : const Color(0xFFDFE3EE))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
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
