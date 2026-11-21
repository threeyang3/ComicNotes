import 'package:flutter/cupertino.dart'
    show
        CupertinoIcons,
        CupertinoTextThemeData,
        CupertinoThemeData,
        NoDefaultCupertinoThemeData;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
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

enum CNSkin {
  classic,
  paper,
  fjord,
  moss,
  lavender,
  rose,
  graphite,
  lagoon,
  persimmon;

  _SkinTones? _tones(bool dark) => switch ((this, dark)) {
    (classic, _) => null,
    (paper, false) => _skin(0xFFF7F0E2, 0xFFECE1CE, 0xFFFFF9ED, 0xFF855017),
    (paper, true) => _skin(0xFF252019, 0xFF30281F, 0xFF3C3125, 0xFFE7BB80),
    (fjord, false) => _skin(0xFFEFF4F9, 0xFFE0EAF4, 0xFFF8FBFF, 0xFF225A8C),
    (fjord, true) => _skin(0xFF1D2530, 0xFF263344, 0xFF324257, 0xFF91C4F6),
    (moss, false) => _skin(0xFFEDF4EE, 0xFFDFEBE1, 0xFFF7FBF6, 0xFF2D674E),
    (moss, true) => _skin(0xFF1C2722, 0xFF25342C, 0xFF2F4137, 0xFF8BD5AC),
    (lavender, false) => _skin(0xFFF3EFF8, 0xFFE8E0F2, 0xFFFCF8FF, 0xFF65488D),
    (lavender, true) => _skin(0xFF24202D, 0xFF30283D, 0xFF3B334B, 0xFFC5B1EF),
    (rose, false) => _skin(0xFFF8EFF2, 0xFFF0DFE6, 0xFFFFF8FA, 0xFF8B3D58),
    (rose, true) => _skin(0xFF2B2026, 0xFF382932, 0xFF45333D, 0xFFF3ADC3),
    (graphite, false) => _skin(0xFFF3F3F3, 0xFFE6E6E6, 0xFFFCFCFC, 0xFF444444),
    (graphite, true) => _skin(0xFF1D1D1D, 0xFF292929, 0xFF373737, 0xFFD0D0D0),
    (lagoon, false) => _skin(0xFFEAF5F3, 0xFFD9EDE9, 0xFFF5FCFA, 0xFF07696F),
    (lagoon, true) => _skin(0xFF172729, 0xFF213538, 0xFF2A4547, 0xFF82D9D4),
    (persimmon, false) => _skin(0xFFF9EEE7, 0xFFF1DED1, 0xFFFFF7F0, 0xFF963C28),
    (persimmon, true) => _skin(0xFF2B211D, 0xFF382923, 0xFF49352C, 0xFFF7B398),
  };
}

typedef _SkinTones = ({Color canvas, Color sidebar, Color panel, Color accent});

_SkinTones _skin(int canvas, int sidebar, int panel, int accent) => (
  canvas: Color(canvas),
  sidebar: Color(sidebar),
  panel: Color(panel),
  accent: Color(accent),
);

class _CNWorkspaceTheme extends ThemeExtension<_CNWorkspaceTheme> {
  const _CNWorkspaceTheme(this.skin, this.androidTablet);
  final CNSkin skin;
  final bool androidTablet;

  @override
  _CNWorkspaceTheme copyWith({CNSkin? skin, bool? androidTablet}) =>
      _CNWorkspaceTheme(skin ?? this.skin, androidTablet ?? this.androidTablet);

  @override
  _CNWorkspaceTheme lerp(_CNWorkspaceTheme? other, double t) =>
      t < .5 ? this : other ?? this;
}

/// Semantic surfaces adapt to brightness; artwork retains its colors.
class CNPalette {
  CNPalette._(this.dark, this.skin) : _colors = skin._tones(dark);
  factory CNPalette.forSkin(CNSkin skin, {required bool dark}) =>
      CNPalette._(dark, skin);
  final bool dark;
  final CNSkin skin;
  final _SkinTones? _colors;
  static CNPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return CNPalette._(
      theme.brightness == Brightness.dark,
      theme.extension<_CNWorkspaceTheme>()?.skin ?? CNSkin.classic,
    );
  }

  Color get canvas =>
      _colors?.canvas ?? (dark ? CNColors.canvas : const Color(0xFFFCFCFC));
  Color get sidebar =>
      _colors?.sidebar ?? (dark ? CNColors.sidebar : const Color(0xFFF1F1F3));
  Color get surfaceElevated =>
      _colors?.panel ?? (dark ? CNColors.surfaceElevated : Colors.white);
  Color get separator => _colors == null
      ? (dark ? CNColors.separator : const Color(0xFFE2E2E7))
      : Color.lerp(sidebar, textPrimary, .15)!;
  Color get textPrimary =>
      dark ? CNColors.textPrimary : const Color(0xFF202024);
  Color get textSecondary => dark
      ? CNColors.textSecondary
      : _colors == null
      ? const Color(0xFF64646B)
      : const Color(0xFF54545D);
  Color get textTertiary => dark
      ? CNColors.textTertiary
      : _colors == null
      ? const Color(0xFF74747C)
      : const Color(0xFF62626B);
  Color get accent =>
      _colors?.accent ?? (dark ? CNColors.accent : const Color(0xFF007AFF));
  Color get selected => _colors == null
      ? (dark ? const Color(0xFF3C3C3F) : const Color(0xFFE0E0E5))
      : Color.lerp(sidebar, accent, .19)!;
  Color get hover => _colors == null
      ? (dark ? CNColors.hover : const Color(0xFFE9E9ED))
      : Color.lerp(sidebar, textPrimary, .09)!;
  Color get progressTrack => _colors == null
      ? (dark ? CNColors.progressTrack : const Color(0xFFE3E3E8))
      : Color.lerp(sidebar, textPrimary, .18)!;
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
  static bool get _windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  static String get _fontFamily => _windows ? 'Segoe UI' : '.AppleSystemUIFont';
  static List<String> get _fontFallback => _windows
      ? const ['Microsoft YaHei UI', 'Microsoft YaHei', 'Yu Gothic UI']
      : const ['PingFang SC'];

  /// Use the workspace font when a control replaces the inherited style.
  static TextStyle withSystemFont(TextStyle style) => style.copyWith(
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
  );

  /// Shared desktop controls, independent of AppKit or Liquid Glass.
  static bool usesDesktopControls(BuildContext context) =>
      !kIsWeb &&
      const {
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }.contains(Theme.of(context).platform);

  /// Presentation for the shared touch workspace. Native capabilities still
  /// check the real platform.
  static bool usesTouchLayout(BuildContext context) {
    final theme = Theme.of(context);
    return theme.platform == TargetPlatform.iOS ||
        (theme.platform == TargetPlatform.android &&
            theme.extension<_CNWorkspaceTheme>()?.androidTablet == true);
  }

  static InputDecorationTheme _inputs(bool dark) => InputDecorationTheme(
    isDense: true,
    filled: true,
    fillColor: dark ? const Color(0xFF232326) : const Color(0xFFF1F1F3),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    labelStyle: withSystemFont(
      TextStyle(
        fontSize: 13,
        color: dark ? CNColors.textSecondary : const Color(0xFF64646B),
      ),
    ),
    floatingLabelStyle: withSystemFont(
      TextStyle(
        fontSize: 12,
        color: dark ? CNColors.accent : const Color(0xFF007AFF),
      ),
    ),
    hintStyle: withSystemFont(
      TextStyle(
        fontSize: 13,
        color: dark ? CNColors.textTertiary : const Color(0xFF74747C),
      ),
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
    titleTextStyle: withSystemFont(
      TextStyle(
        fontSize: 18,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: dark ? CNColors.textPrimary : const Color(0xFF202024),
      ),
    ),
    contentTextStyle: withSystemFont(
      TextStyle(
        fontSize: 13,
        height: 1.5,
        color: dark ? CNColors.textSecondary : const Color(0xFF64646B),
      ),
    ),
  );

  static ThemeData light({
    CNSkin skin = CNSkin.classic,
    bool androidTablet = false,
  }) {
    final base = dark();
    const ink = Color(0xFF202024);
    const secondary = Color(0xFF64646B);
    const surface = Colors.white;
    final theme = base.copyWith(
      brightness: Brightness.light,
      colorScheme: const ColorScheme.light(
        primary: Color(0xFF007AFF),
        onPrimary: Colors.white,
        secondary: Color(0xFF007AFF),
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: secondary,
        surfaceContainerLow: Color(0xFFF5F5F7),
        surfaceContainerHighest: Color(0xFFEDEDF0),
        outline: Color(0xFFB8B8C0),
        outlineVariant: Color(0xFFE2E2E7),
      ),
      canvasColor: surface, // Uncolored Material still uses this fallback.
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
      popupMenuTheme: PopupMenuThemeData(
        color: Color(0xF5F8F8FA),
        elevation: 12,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
        textStyle: withSystemFont(const TextStyle(fontSize: 13, color: ink)),
        surfaceTintColor: Colors.transparent,
      ),
    );
    return _applySkin(theme, skin, androidTablet);
  }

  static ThemeData dark({
    CNSkin skin = CNSkin.classic,
    bool androidTablet = false,
  }) {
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
    final theme = ThemeData(
      brightness: Brightness.dark,
      fontFamily: _fontFamily,
      fontFamilyFallback: _fontFallback,
      cupertinoOverrideTheme: _windows
          ? NoDefaultCupertinoThemeData(
              textTheme: CupertinoTextThemeData(
                textStyle: withSystemFont(
                  const CupertinoTextThemeData().textStyle,
                ),
              ),
            )
          : null,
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
      appBarTheme: AppBarTheme(
        backgroundColor: CNColors.canvas,
        foregroundColor: CNColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: withSystemFont(CNTypography.headline),
      ),
      inputDecorationTheme: _inputs(true),
      dialogTheme: _dialogs(true),
      popupMenuTheme: PopupMenuThemeData(
        color: Color(0xF536373B),
        elevation: 12,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
        textStyle: withSystemFont(
          const TextStyle(fontSize: 13, color: CNColors.textPrimary),
        ),
        surfaceTintColor: Colors.transparent,
      ),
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
          textStyle: withSystemFont(
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
          textStyle: withSystemFont(
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          textStyle: withSystemFont(
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
          textStyle: WidgetStatePropertyAll(
            withSystemFont(
              const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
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
        textStyle: withSystemFont(
          const TextStyle(fontSize: 12, color: Colors.white),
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
    return _applySkin(theme, skin, androidTablet);
  }

  static ThemeData _applySkin(ThemeData base, CNSkin skin, bool androidTablet) {
    final workspace = _CNWorkspaceTheme(skin, androidTablet);
    if (androidTablet) {
      base = base.copyWith(
        textTheme: base.textTheme.apply(fontFamily: 'sans-serif'),
      );
    }
    final dark = base.brightness == Brightness.dark;
    final tones = skin._tones(dark);
    if (tones == null) {
      return androidTablet ? base.copyWith(extensions: [workspace]) : base;
    }
    final palette = CNPalette._(dark, skin);
    final onAccent = dark ? tones.canvas : Colors.white;
    final scheme = base.colorScheme.copyWith(
      primary: tones.accent,
      onPrimary: onAccent,
      secondary: tones.accent,
      onSecondary: onAccent,
      primaryContainer: palette.selected,
      onPrimaryContainer: palette.textPrimary,
      secondaryContainer: palette.selected,
      onSecondaryContainer: palette.textPrimary,
      surface: tones.panel,
      surfaceContainer: tones.sidebar,
      surfaceContainerLow: tones.sidebar,
      surfaceContainerHigh: palette.hover,
      surfaceContainerHighest: palette.selected,
      outline: Color.lerp(tones.sidebar, palette.textSecondary, .55),
      outlineVariant: palette.separator,
    );
    final inputs = base.inputDecorationTheme;
    return base.copyWith(
      extensions: [workspace],
      colorScheme: scheme,
      canvasColor: tones.canvas,
      scaffoldBackgroundColor: tones.canvas,
      cardColor: tones.panel,
      dividerColor: palette.separator,
      dividerTheme: base.dividerTheme.copyWith(color: palette.separator),
      focusColor: tones.accent.withValues(alpha: .22),
      hoverColor: palette.hover,
      appBarTheme: base.appBarTheme.copyWith(backgroundColor: tones.canvas),
      inputDecorationTheme: inputs.copyWith(
        fillColor: tones.sidebar,
        floatingLabelStyle: inputs.floatingLabelStyle?.copyWith(
          color: tones.accent,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: CNRadius.control,
          borderSide: BorderSide(color: tones.accent, width: 1.5),
        ),
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(color: tones.panel),
      dialogTheme: base.dialogTheme.copyWith(backgroundColor: tones.panel),
      cupertinoOverrideTheme: CupertinoThemeData(
        textTheme: base.cupertinoOverrideTheme?.textTheme,
        brightness: base.brightness,
        primaryColor: tones.accent,
        scaffoldBackgroundColor: tones.canvas,
        barBackgroundColor: tones.panel,
      ),
    );
  }
}
