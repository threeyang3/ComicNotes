import 'package:flutter/cupertino.dart'
    show
        CupertinoIcons,
        CupertinoTextThemeData,
        CupertinoThemeData,
        NoDefaultCupertinoThemeData;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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
  persimmon,
  indigo,
  matcha,
  amber,
  sakura,
  ocean;

  _SkinTones? _tones(bool dark) => switch ((this, dark)) {
    (classic, _) => null,
    // 暖纸：宣纸书卷 × 焦糖赭石
    (paper, false) => _skin(
      0xFFFBF6EC,
      0xFFF0E6D3,
      0xFFFFFCF5,
      0xFFB85D19,
      ink: 0xFF2B2118,
      mutedInk: 0xFF6B5B4B,
      selected: 0xFFE9D4B8,
    ),
    (paper, true) => _skin(
      0xFF1E1915,
      0xFF28211B,
      0xFF332A22,
      0xFFF0B469,
      ink: 0xFFF5ECE0,
      mutedInk: 0xFFBBA996,
      selected: 0xFF473726,
    ),
    // 雾海：北欧峡湾 × 钴蓝
    (fjord, false) => _skin(
      0xFFF2F6FA,
      0xFFE2EBF4,
      0xFFFAFDFE,
      0xFF1D63B8,
      ink: 0xFF182433,
      mutedInk: 0xFF51647A,
      selected: 0xFFCFE0F4,
    ),
    (fjord, true) => _skin(
      0xFF151D28,
      0xFF1D2837,
      0xFF273549,
      0xFF6CB6FF,
      ink: 0xFFEBF2FA,
      mutedInk: 0xFF9BB0C9,
      selected: 0xFF263E5B,
    ),
    // 苔绿：森林苔藓 × 翡翠松绿
    (moss, false) => _skin(
      0xFFF2F7F2,
      0xFFE1ECE2,
      0xFFFAFDF9,
      0xFF227452,
      ink: 0xFF1A2920,
      mutedInk: 0xFF4F6657,
      selected: 0xFFCDE3D3,
    ),
    (moss, true) => _skin(
      0xFF141E19,
      0xFF1D2B24,
      0xFF26382F,
      0xFF6CD9A3,
      ink: 0xFFEAF4EE,
      mutedInk: 0xFF9AB4A5,
      selected: 0xFF234235,
    ),
    // 藤紫：轻雾丁香 × 鸢尾紫
    (lavender, false) => _skin(
      0xFFF6F3FB,
      0xFFEAE2F6,
      0xFFFCF9FF,
      0xFF6E47C2,
      ink: 0xFF241B35,
      mutedInk: 0xFF605378,
      selected: 0xFFDCD0F4,
    ),
    (lavender, true) => _skin(
      0xFF1B1726,
      0xFF251F35,
      0xFF312945,
      0xFFB89BF7,
      ink: 0xFFF1ECFA,
      mutedInk: 0xFFAFA4C8,
      selected: 0xFF3A2F56,
    ),
    // 晚霞：柔云霞粉 × 玫瑰莓红
    (rose, false) => _skin(
      0xFFFBF2F5,
      0xFFF2E0E7,
      0xFFFFF9FB,
      0xFFB83363,
      ink: 0xFF2E1B23,
      mutedInk: 0xFF705360,
      selected: 0xFFECCCD8,
    ),
    (rose, true) => _skin(
      0xFF22171D,
      0xFF2E1F27,
      0xFF3B2933,
      0xFFF48FB1,
      ink: 0xFFFAEDF2,
      mutedInk: 0xFFC4A3B0,
      selected: 0xFF4C2E3D,
    ),
    // 石墨：极简工业风 × 炭黑与铂银
    (graphite, false) => _skin(
      0xFFF5F5F7,
      0xFFE8E8ED,
      0xFFFFFFFF,
      0xFF2C2E33,
      ink: 0xFF1C1D20,
      mutedInk: 0xFF5D6068,
      selected: 0xFFDADCE2,
    ),
    (graphite, true) => _skin(
      0xFF161719,
      0xFF202226,
      0xFF2B2E33,
      0xFFD8DCE3,
      ink: 0xFFF2F3F5,
      mutedInk: 0xFFA4A8B2,
      selected: 0xFF363940,
    ),
    // 青瓷：宋瓷天青 × 孔雀青
    (lagoon, false) => _skin(
      0xFFEEF7F6,
      0xFFDBECEA,
      0xFFF8FDFC,
      0xFF0A7B83,
      ink: 0xFF15292B,
      mutedInk: 0xFF4B696C,
      selected: 0xFFC5E3E0,
    ),
    (lagoon, true) => _skin(
      0xFF122124,
      0xFF1A2E32,
      0xFF233D42,
      0xFF5CD6CE,
      ink: 0xFFE8F6F5,
      mutedInk: 0xFF93B6B8,
      selected: 0xFF1E4449,
    ),
    // 柿红：暖杏陶土 × 朱柿红橙
    (persimmon, false) => _skin(
      0xFFFDF3EC,
      0xFFF4E2D5,
      0xFFFFFAF6,
      0xFFC74624,
      ink: 0xFF2F1D16,
      mutedInk: 0xFF74584D,
      selected: 0xFFF0CFBE,
    ),
    (persimmon, true) => _skin(
      0xFF231915,
      0xFF30221C,
      0xFF3E2D25,
      0xFFFF9671,
      ink: 0xFFFAEEE8,
      mutedInk: 0xFFC6A99C,
      selected: 0xFF4E3328,
    ),
    // 群青：日式蓝染 × 琉璃绀蓝
    (indigo, false) => _skin(
      0xFFF3F5FA,
      0xFFE3E8F5,
      0xFFFAFBFD,
      0xFF2E49A6,
      ink: 0xFF181F36,
      mutedInk: 0xFF535E80,
      selected: 0xFFD0DAF3,
    ),
    (indigo, true) => _skin(
      0xFF141829,
      0xFF1C223A,
      0xFF262E4D,
      0xFF7FA2FF,
      ink: 0xFFECEFFA,
      mutedInk: 0xFF9DA7C9,
      selected: 0xFF2A3660,
    ),
    // 抹茶：暖米纸 × 宇治抹茶绿
    (matcha, false) => _skin(
      0xFFF7F6EE,
      0xFFEAEAD9,
      0xFFFDFDF8,
      0xFF4F7A28,
      ink: 0xFF242A1B,
      mutedInk: 0xFF606852,
      selected: 0xFFD9E2C4,
    ),
    (matcha, true) => _skin(
      0xFF191D15,
      0xFF23291D,
      0xFF2E3626,
      0xFFA9D66B,
      ink: 0xFFF1F4E8,
      mutedInk: 0xFFA7B398,
      selected: 0xFF344226,
    ),
    // 琥珀：柔奶油 × 琥珀蜂蜜金
    (amber, false) => _skin(
      0xFFFCF7EB,
      0xFFF3E8CE,
      0xFFFFFCF3,
      0xFFC47A0A,
      ink: 0xFF2C2214,
      mutedInk: 0xFF6F5F46,
      selected: 0xFFEEDBB3,
    ),
    (amber, true) => _skin(
      0xFF1E1912,
      0xFF292218,
      0xFF362D20,
      0xFFF5BF4F,
      ink: 0xFFF7F0E2,
      mutedInk: 0xFFC2B298,
      selected: 0xFF4A3B22,
    ),
    // 樱雪：初樱轻雾 × 绯樱红
    (sakura, false) => _skin(
      0xFFFDF5F7,
      0xFFF7E6EC,
      0xFFFFFBFD,
      0xFFD94A7B,
      ink: 0xFF2E1E24,
      mutedInk: 0xFF755A64,
      selected: 0xFFF3D2DE,
    ),
    (sakura, true) => _skin(
      0xFF20181D,
      0xFF2B2027,
      0xFF382A33,
      0xFFFF9EB8,
      ink: 0xFFFBF0F3,
      mutedInk: 0xFFC7A8B3,
      selected: 0xFF4A2E3C,
    ),
    // 星海：深海午夜 × 极光天青
    (ocean, false) => _skin(
      0xFFF1F6FA,
      0xFFDFEAF4,
      0xFFFAFDFF,
      0xFF0077B6,
      ink: 0xFF132433,
      mutedInk: 0xFF4B6478,
      selected: 0xFFC8E1F2,
    ),
    (ocean, true) => _skin(
      0xFF0F1724,
      0xFF162235,
      0xFF1F2F48,
      0xFF38BDF8,
      ink: 0xFFEBF4FC,
      mutedInk: 0xFF94ADC7,
      selected: 0xFF1A3A57,
    ),
  };
}

typedef _SkinTones = ({
  Color canvas,
  Color sidebar,
  Color panel,
  Color accent,
  Color ink,
  Color mutedInk,
  Color selected,
});

_SkinTones _skin(
  int canvas,
  int sidebar,
  int panel,
  int accent, {
  required int ink,
  required int mutedInk,
  required int selected,
}) => (
  canvas: Color(canvas),
  sidebar: Color(sidebar),
  panel: Color(panel),
  accent: Color(accent),
  ink: Color(ink),
  mutedInk: Color(mutedInk),
  selected: Color(selected),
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
  CNPalette._(this.dark, this.skin) : _colors = skin._tones(dark) {
    final c = _colors;
    canvas = c?.canvas ?? (dark ? CNColors.canvas : const Color(0xFFFCFCFC));
    sidebar = c?.sidebar ?? (dark ? CNColors.sidebar : const Color(0xFFF1F1F3));
    surfaceElevated =
        c?.panel ?? (dark ? CNColors.surfaceElevated : Colors.white);
    textPrimary =
        c?.ink ?? (dark ? CNColors.textPrimary : const Color(0xFF202024));
    textSecondary =
        c?.mutedInk ??
        (dark ? CNColors.textSecondary : const Color(0xFF64646B));
    separator = c == null
        ? (dark ? CNColors.separator : const Color(0xFFE2E2E7))
        : Color.lerp(sidebar, textPrimary, dark ? .14 : .13)!;
    final rawTertiary = c == null
        ? (dark ? CNColors.textTertiary : const Color(0xFF74747C))
        : Color.lerp(textSecondary, canvas, dark ? .26 : .22)!;
    textTertiary = _ensureReadableOnBoth(
      rawTertiary,
      canvas,
      sidebar,
      textPrimary,
      minRatio: 4.5,
    );
    selected =
        c?.selected ??
        (dark ? const Color(0xFF3C3C3F) : const Color(0xFFE0E0E5));
    // Links and actions also appear on selected rows and chips.
    accent = _ensureReadableOnBoth(
      c?.accent ?? (dark ? CNColors.accent : const Color(0xFF007AFF)),
      canvas,
      selected,
      textPrimary,
    );
    final preferred = dark ? canvas : Colors.white;
    if (_contrastRatio(accent, preferred) >= 4.5) {
      onAccent = preferred;
    } else {
      onAccent = _contrastRatio(accent, Colors.black) >= 4.5
          ? Colors.black
          : Colors.white;
    }
    hover = c == null
        ? (dark ? CNColors.hover : const Color(0xFFE9E9ED))
        : Color.lerp(sidebar, textPrimary, dark ? .08 : .07)!;
    progressTrack = c == null
        ? (dark ? CNColors.progressTrack : const Color(0xFFE3E3E8))
        : Color.lerp(sidebar, textPrimary, dark ? .18 : .15)!;
    success = dark ? const Color(0xFF71DB90) : const Color(0xFF1F7A45);
    warning = dark ? const Color(0xFFFFC978) : const Color(0xFF9C5B0C);
    destructive = dark ? const Color(0xFFFF968F) : const Color(0xFFC53030);
  }

  static final Map<(CNSkin, bool), CNPalette> _cache = {};

  factory CNPalette.forSkin(CNSkin skin, {required bool dark}) =>
      _cache.putIfAbsent((skin, dark), () => CNPalette._(dark, skin));

  final bool dark;
  final CNSkin skin;
  final _SkinTones? _colors;
  late final Color canvas;
  late final Color sidebar;
  late final Color surfaceElevated;
  late final Color separator;
  late final Color textPrimary;
  late final Color textSecondary;
  late final Color textTertiary;
  late final Color accent;
  late final Color onAccent;
  late final Color selected;
  late final Color hover;
  late final Color progressTrack;
  late final Color success;
  late final Color warning;
  late final Color destructive;

  static CNPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return CNPalette.forSkin(
      theme.extension<_CNWorkspaceTheme>()?.skin ?? CNSkin.classic,
      dark: theme.brightness == Brightness.dark,
    );
  }

  Color accentTextOn(Color background) => readableTextOn(accent, background);

  /// Shifts [foreground] toward [textPrimary] just enough to achieve WCAG AA
  /// contrast (>= 4.5:1) against [background] while preserving hue.
  Color readableTextOn(
    Color foreground,
    Color background, {
    double minRatio = 4.5,
  }) {
    if (_contrastRatio(foreground, background) >= minRatio) return foreground;
    for (final step in const [.2, .35, .5, .65, .8, .92]) {
      final candidate = Color(
        Color.lerp(foreground, textPrimary, step)!.toARGB32(),
      );
      if (_contrastRatio(candidate, background) >= minRatio) return candidate;
    }
    return textPrimary;
  }
}

Color _ensureReadableOnBoth(
  Color foreground,
  Color bgA,
  Color bgB,
  Color ink, {
  double minRatio = 4.5,
}) {
  if (_contrastRatio(foreground, bgA) >= minRatio &&
      _contrastRatio(foreground, bgB) >= minRatio) {
    return foreground;
  }
  for (final step in const [.15, .3, .45, .6, .75, .88, 1.0]) {
    final candidate = Color(Color.lerp(foreground, ink, step)!.toARGB32());
    if (_contrastRatio(candidate, bgA) >= minRatio &&
        _contrastRatio(candidate, bgB) >= minRatio) {
      return candidate;
    }
  }
  return ink;
}

double _contrastRatio(Color a, Color b) {
  final first = a.computeLuminance() + .05;
  final second = b.computeLuminance() + .05;
  return first >= second ? first / second : second / first;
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
  static const item = BorderRadius.all(Radius.circular(10));
  static const card = BorderRadius.all(Radius.circular(8));
  static const surface = BorderRadius.all(Radius.circular(14));
  static const pill = BorderRadius.all(Radius.circular(999));
}

abstract final class CNBreakpoints {
  /// Minimum available width for an unstacked layout, in logical pixels.
  static const compact = 600.0;
  static const twoColumn = 760.0;
  static const filtersPane = 800.0;
  static const detailPane = 1050.0;

  /// Touch device class stays stable on rotation. Individual panes use their
  /// own width constraints when deciding whether their contents fit.
  static bool isCompactViewport(Size size) => size.shortestSide < compact;
}

abstract final class CNLayout {
  static const minTouchTarget = 44.0;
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
  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static String get _fontFamily => switch ((_windows, _android)) {
    (true, _) => 'Segoe UI',
    (_, true) => 'sans-serif',
    _ => '.AppleSystemUIFont',
  };
  // Han characters share code points across Chinese and Japanese; the first
  // CJK face decides glyph shapes, so Japanese puts a Japanese face first.
  static List<String> get _fontFallback =>
      switch ((_windows, _android, AppLocale.isJapanese)) {
        (true, _, false) => const [
          'Microsoft YaHei UI',
          'Microsoft YaHei',
          'Yu Gothic UI',
        ],
        (true, _, true) => const [
          'Yu Gothic UI',
          'Meiryo UI',
          'Microsoft YaHei UI',
        ],
        (_, true, false) => const [],
        (_, true, true) => const ['Noto Sans CJK JP', 'Droid Sans Japanese'],
        (_, _, false) => const ['PingFang SC'],
        (_, _, true) => const ['Hiragino Sans', 'PingFang SC'],
      };

  /// Use the workspace font when a control replaces the inherited style.
  static TextStyle withSystemFont(TextStyle style) => style.copyWith(
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
  );

  /// Use the Windows UI face for Chinese labels in the desktop workspace.
  static TextStyle withWindowsWorkspaceFont(TextStyle style) => !_windows
      ? style
      : AppLocale.isJapanese
      ? style.copyWith(
          fontFamily: 'Yu Gothic UI',
          fontFamilyFallback: const [
            'Meiryo UI',
            'Segoe UI',
            'Microsoft YaHei UI',
          ],
        )
      : style.copyWith(
          fontFamily: 'Microsoft YaHei UI',
          fontFamilyFallback: const [
            'Microsoft YaHei',
            'Segoe UI',
            'Yu Gothic UI',
          ],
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

  static InputDecorationTheme _inputs(bool dark, CNPalette palette) =>
      InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: dark ? const Color(0xFF232326) : const Color(0xFFF1F1F3),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 13,
        ),
        labelStyle: withSystemFont(
          TextStyle(fontSize: 13, color: palette.textSecondary),
        ),
        floatingLabelStyle: withSystemFont(
          TextStyle(
            fontSize: 12,
            color: palette.accentTextOn(
              dark ? const Color(0xFF232326) : const Color(0xFFF1F1F3),
            ),
          ),
        ),
        hintStyle: withSystemFont(
          TextStyle(fontSize: 13, color: palette.textTertiary),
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
          borderSide: BorderSide(color: palette.accent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: CNRadius.control,
          borderSide: BorderSide(color: palette.destructive),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: CNRadius.control,
          borderSide: BorderSide(color: palette.destructive, width: 1.5),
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
    final base = dark(androidTablet: androidTablet);
    final palette = CNPalette.forSkin(CNSkin.classic, dark: false);
    const ink = Color(0xFF202024);
    const secondary = Color(0xFF64646B);
    const surface = Colors.white;
    final theme = base.copyWith(
      brightness: Brightness.light,
      colorScheme: ColorScheme.light(
        primary: palette.accent,
        onPrimary: palette.onAccent,
        secondary: palette.accent,
        onSecondary: palette.onAccent,
        error: palette.destructive,
        onError: Colors.white,
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: secondary,
        surfaceContainerLow: const Color(0xFFF5F5F7),
        surfaceContainerHighest: const Color(0xFFEDEDF0),
        outline: const Color(0xFFB8B8C0),
        outlineVariant: const Color(0xFFE2E2E7),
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
      textTheme: _textTheme(base.textTheme, palette),
      appBarTheme: AppBarTheme(
        backgroundColor: const Color(0xFFFCFCFC),
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: withSystemFont(
          CNTypography.headline.copyWith(color: ink),
        ),
      ),
      inputDecorationTheme: _inputs(false, palette),
      dialogTheme: _dialogs(false),
      tooltipTheme: _tooltipTheme(palette),
      progressIndicatorTheme: _progressIndicatorTheme(palette),
      checkboxTheme: _checkboxTheme(palette),
      scrollbarTheme: _scrollbarTheme(palette),
      snackBarTheme: _snackBars(palette),
      chipTheme: _chips(palette),
      expansionTileTheme: _expansionTiles(palette),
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

  static SnackBarThemeData _snackBars(CNPalette palette) => SnackBarThemeData(
    behavior: SnackBarBehavior.floating,
    backgroundColor: palette.surfaceElevated,
    contentTextStyle: withSystemFont(
      TextStyle(color: palette.textPrimary, fontSize: 13, height: 1.35),
    ),
    actionTextColor: palette.accentTextOn(palette.surfaceElevated),
    closeIconColor: palette.textSecondary,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: palette.separator, width: .6),
    ),
  );

  static TextTheme _textTheme(TextTheme base, CNPalette palette) =>
      base.copyWith(
        displayLarge: base.displayLarge?.copyWith(color: palette.textPrimary),
        displayMedium: base.displayMedium?.copyWith(color: palette.textPrimary),
        displaySmall: base.displaySmall?.copyWith(color: palette.textPrimary),
        headlineLarge: base.headlineLarge?.copyWith(color: palette.textPrimary),
        headlineMedium: base.headlineMedium?.copyWith(
          color: palette.textPrimary,
        ),
        headlineSmall: base.headlineSmall?.copyWith(color: palette.textPrimary),
        titleLarge: base.titleLarge?.copyWith(color: palette.textPrimary),
        titleMedium: base.titleMedium?.copyWith(color: palette.textPrimary),
        titleSmall: base.titleSmall?.copyWith(color: palette.textPrimary),
        bodyLarge: base.bodyLarge?.copyWith(color: palette.textPrimary),
        bodyMedium: base.bodyMedium?.copyWith(color: palette.textPrimary),
        bodySmall: base.bodySmall?.copyWith(color: palette.textSecondary),
        labelLarge: base.labelLarge?.copyWith(color: palette.textSecondary),
        labelMedium: base.labelMedium?.copyWith(color: palette.textTertiary),
        labelSmall: base.labelSmall?.copyWith(color: palette.textTertiary),
      );

  static TooltipThemeData _tooltipTheme(CNPalette palette) => TooltipThemeData(
    waitDuration: const Duration(milliseconds: 450),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: palette.surfaceElevated,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: palette.separator, width: .6),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: palette.dark ? .32 : .10),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    textStyle: withSystemFont(
      TextStyle(fontSize: 12, color: palette.textPrimary),
    ),
  );

  static ProgressIndicatorThemeData _progressIndicatorTheme(
    CNPalette palette,
  ) => ProgressIndicatorThemeData(
    color: palette.accent,
    linearTrackColor: palette.progressTrack,
    circularTrackColor: palette.progressTrack,
    borderRadius: CNRadius.pill,
  );

  static CheckboxThemeData _checkboxTheme(CNPalette palette) =>
      CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? BorderSide.none
              : BorderSide(
                  color: states.contains(WidgetState.disabled)
                      ? palette.separator
                      : palette.textSecondary,
                  width: 1.2,
                ),
        ),
        fillColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) &&
                  !states.contains(WidgetState.disabled)
              ? palette.accent
              : null,
        ),
        checkColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? null : palette.onAccent,
        ),
      );

  static ScrollbarThemeData _scrollbarTheme(CNPalette palette) =>
      ScrollbarThemeData(
        radius: const Radius.circular(999),
        thickness: const WidgetStatePropertyAll(6),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => palette.textTertiary.withValues(
            alpha:
                states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.dragged)
                ? .65
                : .38,
          ),
        ),
      );

  static ChipThemeData _chips(CNPalette palette) => ChipThemeData(
    backgroundColor: palette.surfaceElevated,
    selectedColor: palette.selected,
    disabledColor: palette.sidebar.withValues(alpha: .5),
    side: BorderSide(color: palette.separator, width: .6),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    labelStyle: withSystemFont(
      TextStyle(fontSize: 12, color: palette.textPrimary),
    ),
    secondaryLabelStyle: withSystemFont(
      TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: palette.textPrimary,
      ),
    ),
    checkmarkColor: palette.accent,
    deleteIconColor: palette.textSecondary,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    elevation: 0,
    pressElevation: 0,
  );

  static ExpansionTileThemeData _expansionTiles(CNPalette palette) =>
      ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: palette.textSecondary,
        collapsedIconColor: palette.textSecondary,
        textColor: palette.textPrimary,
        collapsedTextColor: palette.textPrimary,
        backgroundColor: Colors.transparent,
        collapsedBackgroundColor: Colors.transparent,
      );

  static ThemeData dark({
    CNSkin skin = CNSkin.classic,
    bool androidTablet = false,
  }) {
    final palette = CNPalette.forSkin(CNSkin.classic, dark: true);
    final touch =
        androidTablet ||
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
    final buttonMinSize = touch
        ? const Size.square(CNLayout.minTouchTarget)
        : const Size(0, 34);
    final scheme = ColorScheme.dark(
      primary: palette.accent,
      onPrimary: palette.onAccent,
      secondary: palette.accent,
      onSecondary: palette.onAccent,
      error: palette.destructive,
      onError: CNColors.canvas,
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
      cupertinoOverrideTheme: _windows || _android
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
      textTheme: TextTheme(
        displaySmall: CNTypography.display,
        headlineSmall: CNTypography.titleLarge,
        titleLarge: CNTypography.title,
        titleMedium: CNTypography.headline,
        bodyLarge: CNTypography.body,
        bodyMedium: CNTypography.bodySecondary.copyWith(
          color: CNColors.textPrimary,
        ),
        bodySmall: CNTypography.bodySecondary.copyWith(fontSize: 12),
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
      inputDecorationTheme: _inputs(true, palette),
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
      visualDensity: touch ? VisualDensity.standard : VisualDensity.compact,
      materialTapTargetSize: touch
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
      splashFactory: NoSplash.splashFactory,
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          iconSize: const WidgetStatePropertyAll(19),
          minimumSize: WidgetStatePropertyAll(
            Size.square(buttonMinSize.height),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: buttonMinSize,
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
          minimumSize: buttonMinSize,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          textStyle: withSystemFont(
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: buttonMinSize,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          textStyle: withSystemFont(
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: touch ? VisualDensity.standard : VisualDensity.compact,
          minimumSize: WidgetStatePropertyAll(buttonMinSize),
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
      tooltipTheme: _tooltipTheme(palette),
      progressIndicatorTheme: _progressIndicatorTheme(palette),
      checkboxTheme: _checkboxTheme(palette),
      scrollbarTheme: _scrollbarTheme(palette),
      snackBarTheme: _snackBars(palette),
      sliderTheme: const SliderThemeData(
        trackHeight: 3,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
      ),
      chipTheme: _chips(palette),
      expansionTileTheme: _expansionTiles(palette),
      useMaterial3: true,
    );
    return _applySkin(theme, skin, androidTablet);
  }

  static ThemeData _applySkin(ThemeData base, CNSkin skin, bool androidTablet) {
    final workspace = _CNWorkspaceTheme(skin, androidTablet);
    final dark = base.brightness == Brightness.dark;
    final tones = skin._tones(dark);
    final palette = CNPalette.forSkin(skin, dark: dark);
    final actionText = palette.accentTextOn(palette.selected);
    final foreground = WidgetStateProperty.resolveWith<Color?>(
      (states) => states.contains(WidgetState.disabled) ? null : actionText,
    );
    final actions = base.copyWith(
      extensions: [workspace],
      textButtonTheme: TextButtonThemeData(
        style: base.textButtonTheme.style?.copyWith(
          foregroundColor: foreground,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: base.outlinedButtonTheme.style?.copyWith(
          foregroundColor: foreground,
        ),
      ),
    );
    if (tones == null) return actions;
    final scheme = base.colorScheme.copyWith(
      primary: palette.accent,
      onPrimary: palette.onAccent,
      secondary: palette.accent,
      onSecondary: palette.onAccent,
      primaryContainer: palette.selected,
      onPrimaryContainer: palette.textPrimary,
      secondaryContainer: palette.selected,
      onSecondaryContainer: palette.textPrimary,
      surface: tones.panel,
      onSurface: palette.textPrimary,
      onSurfaceVariant: palette.textSecondary,
      surfaceContainer: tones.sidebar,
      surfaceContainerLow: tones.sidebar,
      surfaceContainerHigh: palette.hover,
      surfaceContainerHighest: palette.selected,
      outline: Color.lerp(tones.sidebar, palette.textSecondary, .55),
      outlineVariant: palette.separator,
    );
    final inputs = base.inputDecorationTheme;
    return actions.copyWith(
      colorScheme: scheme,
      canvasColor: tones.canvas,
      scaffoldBackgroundColor: tones.canvas,
      cardColor: tones.panel,
      dividerColor: palette.separator,
      dividerTheme: base.dividerTheme.copyWith(color: palette.separator),
      focusColor: palette.accent.withValues(alpha: .22),
      hoverColor: palette.hover,
      iconTheme: base.iconTheme.copyWith(color: palette.textSecondary),
      textTheme: _textTheme(base.textTheme, palette),
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: tones.canvas,
        foregroundColor: palette.textPrimary,
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
          color: palette.textPrimary,
        ),
      ),
      inputDecorationTheme: inputs.copyWith(
        fillColor: tones.sidebar,
        labelStyle: inputs.labelStyle?.copyWith(color: palette.textSecondary),
        hintStyle: inputs.hintStyle?.copyWith(color: palette.textTertiary),
        floatingLabelStyle: inputs.floatingLabelStyle?.copyWith(
          color: palette.accentTextOn(tones.sidebar),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: CNRadius.control,
          borderSide: BorderSide(color: palette.accent, width: 1.5),
        ),
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        color: tones.panel,
        textStyle: base.popupMenuTheme.textStyle?.copyWith(
          color: palette.textPrimary,
        ),
      ),
      dialogTheme: base.dialogTheme.copyWith(
        backgroundColor: tones.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: palette.separator, width: .5),
        ),
        titleTextStyle: base.dialogTheme.titleTextStyle?.copyWith(
          color: palette.textPrimary,
        ),
        contentTextStyle: base.dialogTheme.contentTextStyle?.copyWith(
          color: palette.textSecondary,
        ),
      ),
      tooltipTheme: _tooltipTheme(palette),
      progressIndicatorTheme: _progressIndicatorTheme(palette),
      checkboxTheme: _checkboxTheme(palette),
      scrollbarTheme: _scrollbarTheme(palette),
      snackBarTheme: _snackBars(palette),
      chipTheme: _chips(palette),
      expansionTileTheme: _expansionTiles(palette),
      cupertinoOverrideTheme: CupertinoThemeData(
        textTheme: base.cupertinoOverrideTheme?.textTheme,
        brightness: base.brightness,
        primaryColor: palette.accent,
        scaffoldBackgroundColor: tones.canvas,
        barBackgroundColor: tones.panel,
      ),
    );
  }
}
