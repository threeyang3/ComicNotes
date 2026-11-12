import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

abstract final class CNColors {
  static const canvas = Color(0xFF1E1E1E);
  static const sidebar = Color(0xFF282828);
  static const surface = Color(0xFF292929);
  static const surfaceElevated = Color(0xFF343434);
  static const readerCanvas = Color(0xFF0D1011);
  static const readerChrome = Color(0xFF171C1D);

  static const separator = Color(0xFF373737);
  static const separatorStrong = Color(0xFF484848);
  static const hover = Color(0xFF343434);
  static const selected = Color(0xFF20364F);
  static const selectedStrong = Color(0xFF285784);

  static const textPrimary = Color(0xFFF2F2F7);
  static const textSecondary = Color(0xFFB5B5BC);
  static const textTertiary = Color(0xFF929299);
  static const textDisabled = Color(0xFF626D6A);

  static const accent = Color(0xFF63B6FF);
  static const accentMuted = Color(0xFF315A80);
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

/// Semantic surfaces adapt to system brightness; artwork retains its colors.
class CNPalette {
  CNPalette._(this.dark);
  final bool dark;
  static CNPalette of(BuildContext context) =>
      CNPalette._(Theme.of(context).brightness == Brightness.dark);
  Color get sidebar => dark ? CNColors.sidebar : const Color(0xFFF1F1F3);
  Color get surfaceElevated => dark ? CNColors.surfaceElevated : Colors.white;
  Color get separator => dark ? CNColors.separator : const Color(0xFFE2E2E7);
  Color get textPrimary =>
      dark ? CNColors.textPrimary : const Color(0xFF202024);
  Color get textSecondary =>
      dark ? CNColors.textSecondary : const Color(0xFF64646B);
  Color get textTertiary =>
      dark ? CNColors.textTertiary : const Color(0xFF74747C);
  Color get accent => dark ? CNColors.accent : const Color(0xFF007AFF);
  Color get selected =>
      dark ? const Color(0xFF3C3C3F) : const Color(0xFFE0E0E5);
  Color get hover => dark ? CNColors.hover : const Color(0xFFE9E9ED);
  Color get progressTrack =>
      dark ? CNColors.progressTrack : const Color(0xFFE3E3E8);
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
  static const control = BorderRadius.all(Radius.circular(10));
  static const item = BorderRadius.all(Radius.circular(9));
  static const card = BorderRadius.all(Radius.circular(7));
  static const surface = BorderRadius.all(Radius.circular(8));
  static const pill = BorderRadius.all(Radius.circular(999));
}

abstract final class CNLayout {
  static const sidebarWidth = 208.0;
  static const collapsedSidebarWidth = 64.0;
  static const toolbarHeight = 80.0;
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
    fontFamily: '.AppleSystemUIFont',
    fontSize: 28,
    height: 1.15,
    fontWeight: FontWeight.w700,
    color: CNColors.textPrimary,
  );
  static const titleLarge = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 23,
    height: 1.2,
    fontWeight: FontWeight.w700,
    color: CNColors.textPrimary,
  );
  static const title = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 18,
    height: 1.25,
    fontWeight: FontWeight.w600,
    color: CNColors.textPrimary,
  );
  static const headline = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 15,
    height: 1.3,
    fontWeight: FontWeight.w600,
    color: CNColors.textPrimary,
  );
  static const body = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 14,
    height: 1.4,
    color: CNColors.textPrimary,
  );
  static const bodySecondary = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 13,
    height: 1.35,
    color: CNColors.textSecondary,
  );
  static const label = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 12,
    height: 1.3,
    fontWeight: FontWeight.w500,
    color: CNColors.textSecondary,
  );
  static const caption = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 11,
    height: 1.3,
    color: CNColors.textTertiary,
  );
  static const micro = TextStyle(
    fontFamily: '.AppleSystemUIFont',
    fontSize: 10,
    height: 1.25,
    color: CNColors.textTertiary,
  );
}

abstract final class CNTheme {
  static InputDecorationTheme _inputs(bool dark) => InputDecorationTheme(
    isDense: true,
    filled: true,
    fillColor: dark ? const Color(0xFF232326) : const Color(0xFFF1F1F3),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    labelStyle: TextStyle(
      fontFamily: '.AppleSystemUIFont',
      fontSize: 13,
      color: dark ? CNColors.textSecondary : const Color(0xFF64646B),
    ),
    floatingLabelStyle: TextStyle(
      fontFamily: '.AppleSystemUIFont',
      fontSize: 12,
      color: dark ? CNColors.accent : const Color(0xFF007AFF),
    ),
    hintStyle: TextStyle(
      fontFamily: '.AppleSystemUIFont',
      fontSize: 13,
      color: dark ? CNColors.textTertiary : const Color(0xFF74747C),
    ),
    border: const OutlineInputBorder(
      borderRadius: CNRadius.control,
      borderSide: BorderSide.none,
    ),
    enabledBorder: const OutlineInputBorder(
      borderRadius: CNRadius.control,
      borderSide: BorderSide.none,
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: CNRadius.control,
      borderSide: BorderSide(
        color: dark ? CNColors.accent : const Color(0xFF007AFF),
        width: 1.5,
      ),
    ),
    errorBorder: const OutlineInputBorder(
      borderRadius: CNRadius.control,
      borderSide: BorderSide(color: Color(0xFFDB554D)),
    ),
    focusedErrorBorder: const OutlineInputBorder(
      borderRadius: CNRadius.control,
      borderSide: BorderSide(color: Color(0xFFDB554D), width: 1.5),
    ),
  );
  static DialogThemeData _dialogs(bool dark) => DialogThemeData(
    backgroundColor: dark ? const Color(0xFF303033) : const Color(0xFFFAFAFC),
    surfaceTintColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: dark ? .42 : .22),
    elevation: 16,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(
        color: dark ? const Color(0xFF48484B) : const Color(0xFFE1E1E6),
        width: .5,
      ),
    ),
    titleTextStyle: TextStyle(
      fontFamily: '.AppleSystemUIFont',
      fontSize: 18,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: dark ? CNColors.textPrimary : const Color(0xFF202024),
    ),
    contentTextStyle: TextStyle(
      fontFamily: '.AppleSystemUIFont',
      fontSize: 13,
      height: 1.5,
      color: dark ? CNColors.textSecondary : const Color(0xFF64646B),
    ),
  );

  static ThemeData light() {
    final base = dark();
    const ink = Color(0xFF202024);
    const secondary = Color(0xFF64646B);
    return base.copyWith(
      brightness: Brightness.light,
      colorScheme: const ColorScheme.light(
        primary: Color(0xFF007AFF),
        onPrimary: Colors.white,
        secondary: Color(0xFF007AFF),
        surface: Colors.white,
        onSurface: ink,
        onSurfaceVariant: secondary,
        surfaceContainerLow: Color(0xFFF5F5F7),
        surfaceContainerHighest: Color(0xFFEDEDF0),
        outline: Color(0xFFB8B8C0),
        outlineVariant: Color(0xFFE2E2E7),
      ),
      scaffoldBackgroundColor: const Color(0xFFFCFCFC),
      dividerColor: const Color(0xFFE2E2E7),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFE2E2E7),
        thickness: .5,
      ),
      hoverColor: const Color(0xFFE9E9ED),
      iconTheme: const IconThemeData(color: secondary),
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFFCFCFC),
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: _inputs(false),
      dialogTheme: _dialogs(false),
      popupMenuTheme: const PopupMenuThemeData(
        color: Color(0xF5F8F8FA),
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
        textStyle: TextStyle(
          fontFamily: '.AppleSystemUIFont',
          fontSize: 13,
          color: ink,
        ),
        surfaceTintColor: Colors.transparent,
      ),
    );
  }

  static ThemeData dark() {
    final scheme = ColorScheme.dark(
      primary: CNColors.accent,
      onPrimary: CNColors.canvas,
      secondary: CNColors.accent,
      onSecondary: CNColors.canvas,
      error: CNColors.destructive,
      surface: CNColors.surface,
      onSurface: CNColors.textPrimary,
      onSurfaceVariant: CNColors.textSecondary,
      surfaceContainerLow: Color(0xFF242426),
      surfaceContainerHighest: Color(0xFF343437),
      outline: Color(0xFF777780),
      outlineVariant: Color(0xFF454549),
    );
    return ThemeData(
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: CNColors.canvas,
      dividerColor: CNColors.separator,
      dividerTheme: const DividerThemeData(
        color: CNColors.separator,
        thickness: .5,
      ),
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
        backgroundColor: CNColors.canvas,
        foregroundColor: CNColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: CNTypography.headline,
      ),
      inputDecorationTheme: _inputs(true),
      dialogTheme: _dialogs(true),
      popupMenuTheme: const PopupMenuThemeData(
        color: Color(0xF536373B),
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
        textStyle: TextStyle(
          fontFamily: '.AppleSystemUIFont',
          fontSize: 13,
          color: CNColors.textPrimary,
        ),
        surfaceTintColor: Colors.transparent,
      ),
      fontFamily: '.AppleSystemUIFont',
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => const Icon(CupertinoIcons.chevron_left),
      ),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashFactory: NoSplash.splashFactory,
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          iconSize: const WidgetStatePropertyAll(19),
          minimumSize: const WidgetStatePropertyAll(Size(34, 34)),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: const TextStyle(
            fontFamily: '.AppleSystemUIFont',
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          textStyle: const TextStyle(
            fontFamily: '.AppleSystemUIFont',
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          textStyle: const TextStyle(
            fontFamily: '.AppleSystemUIFont',
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: '.AppleSystemUIFont',
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFF45454A),
          borderRadius: BorderRadius.circular(7),
        ),
        textStyle: const TextStyle(
          fontFamily: '.AppleSystemUIFont',
          fontSize: 12,
          color: Colors.white,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      sliderTheme: const SliderThemeData(
        trackHeight: 3,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
      ),
      useMaterial3: true,
    );
  }
}
