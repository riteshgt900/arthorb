import 'package:flutter/material.dart';

class AppTheme {
  static const Color background = Color(0xFF080C14);
  static const Color surface = Color(0xFF0F1624);
  static const Color surfaceElevated = Color(0xFF162033);
  static const Color surfaceBorder = Color(0xFF24324A);

  static const Color primaryNeon = Color(0xFF00E676);    // Emerald Mint
  static const Color secondaryCyber = Color(0xFF00D4FF); // Laser Cyan
  static const Color warningGold = Color(0xFFFFB800);    // Amber Gold
  static const Color dangerCoral = Color(0xFFFF5252);    // Crimson Stop-Loss
  static const Color purpleGlow = Color(0xFF9D6CFF);     // NFO Options Violet

  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);

  static ThemeData get darkTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      primaryColor: primaryNeon,
      colorScheme: const ColorScheme.dark(
        primary: primaryNeon,
        secondary: secondaryCyber,
        surface: surface,
        error: dangerCoral,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 19,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: primaryNeon.withValues(alpha: 0.16),
        height: 66,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: primaryNeon,
            );
          }
          return const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: primaryNeon, size: 22);
          }
          return const IconThemeData(color: textSecondary, size: 22);
        }),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: surfaceBorder, width: 1),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryNeon,
          foregroundColor: Colors.black,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
          ),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: surfaceBorder,
        thickness: 1,
      ),
    );
  }
}

class AppColors {
  static const Color background = AppTheme.background;
  static const Color cardBackground = AppTheme.surface;
  static const Color surfaceElevated = AppTheme.surfaceElevated;
  static const Color surfaceBorder = AppTheme.surfaceBorder;
  static const Color accentGreen = AppTheme.primaryNeon;
  static const Color primaryNeon = AppTheme.primaryNeon;
  static const Color accentBlue = AppTheme.secondaryCyber;
  static const Color secondaryCyber = AppTheme.secondaryCyber;
  static const Color accentRed = AppTheme.dangerCoral;
  static const Color dangerCoral = AppTheme.dangerCoral;
  static const Color accentYellow = AppTheme.warningGold;
  static const Color warningGold = AppTheme.warningGold;
}
