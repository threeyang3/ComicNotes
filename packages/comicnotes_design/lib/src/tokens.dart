import 'package:flutter/material.dart';

abstract final class CNColors {
  static const canvas = Color(0xFF111516);
  static const sidebar = Color(0xFF181D1E);
  static const surface = Color(0xFF202627);
  static const surfaceElevated = Color(0xFF293132);
  static const readerCanvas = Color(0xFF0D1011);
  static const readerChrome = Color(0xFF171C1D);

  static const separator = Color(0xFF2B3334);
  static const separatorStrong = Color(0xFF3C4748);
  static const hover = Color(0xFF242D2E);
  static const selected = Color(0xFF253632);
  static const selectedStrong = Color(0xFF315447);

  static const textPrimary = Color(0xFFE5EAE7);
  static const textSecondary = Color(0xFFABB5B2);
  static const textTertiary = Color(0xFF84908D);
  static const textDisabled = Color(0xFF626D6A);

  static const accent = Color(0xFF63B69D);
  static const accentMuted = Color(0xFF36574D);
  static const destructive = Color(0xFFD4867D);
  static const warning = Color(0xFFC6A16A);
  static const success = Color(0xFF7FB39C);
  static const progressTrack = Color(0xFF374141);

  static const posterPalette = <Color>[
    Color(0xFF354D4B),
    Color(0xFF4A4842),
    Color(0xFF3E4A55),
    Color(0xFF554846),
    Color(0xFF3F5045),
    Color(0xFF4B4B58),
  ];
}

abstract final class CNSpace {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const xxxl = 40.0;
}

abstract final class CNRadius {
  static const control = BorderRadius.all(Radius.circular(4));
  static const item = BorderRadius.all(Radius.circular(5));
  static const card = BorderRadius.all(Radius.circular(7));
  static const surface = BorderRadius.all(Radius.circular(8));
  static const pill = BorderRadius.all(Radius.circular(999));
}

abstract final class CNLayout {
  static const sidebarWidth = 232.0;
  static const toolbarHeight = 76.0;
  static const posterAspectRatio = 2 / 3;
  static const posterMinWidth = 156.0;
  static const posterMaxWidth = 224.0;
  static const contentPadding = 28.0;
  static const detailMaxWidth = 1120.0;
  static const inspectorWidth = 320.0;
}

abstract final class CNMotion {
  static const fast = Duration(milliseconds: 120);
  static const normal = Duration(milliseconds: 190);
  static const slow = Duration(milliseconds: 220);
  static const standard = Curves.easeOut;
}

abstract final class CNTypography {
  static const display = TextStyle(
    fontSize: 28,
    height: 1.15,
    fontWeight: FontWeight.w700,
    color: CNColors.textPrimary,
  );
  static const titleLarge = TextStyle(
    fontSize: 23,
    height: 1.2,
    fontWeight: FontWeight.w700,
    color: CNColors.textPrimary,
  );
  static const title = TextStyle(
    fontSize: 18,
    height: 1.25,
    fontWeight: FontWeight.w600,
    color: CNColors.textPrimary,
  );
  static const headline = TextStyle(
    fontSize: 15,
    height: 1.3,
    fontWeight: FontWeight.w600,
    color: CNColors.textPrimary,
  );
  static const body = TextStyle(
    fontSize: 14,
    height: 1.4,
    color: CNColors.textPrimary,
  );
  static const bodySecondary = TextStyle(
    fontSize: 13,
    height: 1.35,
    color: CNColors.textSecondary,
  );
  static const label = TextStyle(
    fontSize: 12,
    height: 1.3,
    fontWeight: FontWeight.w500,
    color: CNColors.textSecondary,
  );
  static const caption = TextStyle(
    fontSize: 11,
    height: 1.3,
    color: CNColors.textTertiary,
  );
  static const micro = TextStyle(
    fontSize: 10,
    height: 1.25,
    color: CNColors.textTertiary,
  );
}

abstract final class CNTheme {
  static ThemeData dark() {
    final scheme = ColorScheme.dark(
      primary: CNColors.accent,
      onPrimary: CNColors.canvas,
      secondary: CNColors.accent,
      onSecondary: CNColors.canvas,
      error: CNColors.destructive,
      surface: CNColors.surface,
      onSurface: CNColors.textPrimary,
    );
    return ThemeData(
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: CNColors.canvas,
      dividerColor: CNColors.separator,
      focusColor: CNColors.accent.withValues(alpha: .22),
      hoverColor: CNColors.hover,
      iconTheme: const IconThemeData(color: CNColors.textSecondary),
      textTheme: const TextTheme(
        displaySmall: CNTypography.display,
        headlineSmall: CNTypography.titleLarge,
        titleLarge: CNTypography.title,
        titleMedium: CNTypography.headline,
        bodyLarge: CNTypography.body,
        bodyMedium: CNTypography.bodySecondary,
        labelLarge: CNTypography.label,
        labelMedium: CNTypography.caption,
        labelSmall: CNTypography.micro,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: CNColors.readerChrome,
        foregroundColor: CNColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: CNTypography.headline,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: CNColors.canvas,
        border: OutlineInputBorder(borderRadius: CNRadius.control),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: CNColors.surfaceElevated,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: CNColors.surfaceElevated,
        surfaceTintColor: Colors.transparent,
      ),
      useMaterial3: true,
    );
  }
}
