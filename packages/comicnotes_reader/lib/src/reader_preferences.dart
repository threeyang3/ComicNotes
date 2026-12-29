import 'reader_gutter.dart';
import 'reader_line_enhancement.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

export 'reader_line_enhancement.dart' show ReaderLineEnhancement;

String get continueOnLocalVolumeEndTurnLabel => tr('翻过本卷末页自动进入下一卷');

/// Serializable reading defaults; null direction follows the document metadata.
class ReaderPreferences {
  const ReaderPreferences({
    this.fit = 'page',
    this.layout = 'horizontal',
    this.direction,
    this.doublePage = false,
    this.splitWide = false,
    this.swapSplitHalves = false,
    this.coverAlone = true,
    this.brightness = 1,
    this.tone = ReaderTone.original,
    this.lineEnhancement = ReaderLineEnhancement.off,
    this.turnEffect = 'slide',
    this.gutterMode = ReaderGutterMode.off,
    this.annotationDisplay = ReaderAnnotationDisplay.filled,
  });
  final String fit, layout;
  final String? direction;
  final bool doublePage, splitWide, coverAlone, swapSplitHalves;
  final double brightness;
  final ReaderTone tone;
  final ReaderLineEnhancement lineEnhancement;
  final String turnEffect;
  final ReaderGutterMode gutterMode;
  final ReaderAnnotationDisplay annotationDisplay;

  ReaderPreferences withAnnotationDisplay(ReaderAnnotationDisplay display) =>
      display == annotationDisplay
      ? this
      : ReaderPreferences.fromJson({
          ...toJson(),
          'annotationDisplay': display.name,
        });

  Map<String, Object?> toJson() => {
    'fit': fit,
    'layout': layout,
    'direction': direction,
    'doublePage': doublePage,
    'splitWide': splitWide,
    'swapSplitHalves': swapSplitHalves,
    'coverAlone': coverAlone,
    'brightness': brightness,
    'tone': tone.name,
    'lineEnhancement': lineEnhancement.name,
    'turnEffect': turnEffect,
    'gutterMode': gutterMode.name,
    'annotationDisplay': annotationDisplay.name,
  };
  factory ReaderPreferences.fromJson(
    Map<String, dynamic> json,
  ) => ReaderPreferences(
    fit: ['page', 'height', 'width'].contains(json['fit'])
        ? json['fit'] as String
        : 'page',
    layout: ['horizontal', 'vertical', 'continuous'].contains(json['layout'])
        ? json['layout'] as String
        : 'horizontal',
    direction: ['leftToRight', 'rightToLeft'].contains(json['direction'])
        ? json['direction'] as String
        : null,
    doublePage: json['doublePage'] == true,
    splitWide: json['splitWide'] == true,
    swapSplitHalves: json['swapSplitHalves'] == true,
    coverAlone: json['coverAlone'] != false,
    brightness: json['brightness'] is num
        ? (json['brightness'] as num).toDouble().clamp(.2, 1)
        : 1,
    tone:
        ReaderTone.values
            .where((tone) => tone.name == json['tone'])
            .firstOrNull ??
        ReaderTone.original,
    lineEnhancement: switch (json['lineEnhancement']) {
      true || 'light' => ReaderLineEnhancement.light,
      'strong' => ReaderLineEnhancement.strong,
      _ => ReaderLineEnhancement.off,
    },
    turnEffect: ['none', 'slide', 'fade', 'curl'].contains(json['turnEffect'])
        ? json['turnEffect'] as String
        : 'slide',
    gutterMode:
        ReaderGutterMode.values
            .where((mode) => mode.name == json['gutterMode'])
            .firstOrNull ??
        ReaderGutterMode.off,
    annotationDisplay:
        ReaderAnnotationDisplay.fromName(json['annotationDisplay']) ??
        ReaderAnnotationDisplay.filled,
  );
}

enum ReaderAnnotationDisplay {
  hidden('隐藏'),
  outline('仅边框'),
  filled('半透明填色');

  const ReaderAnnotationDisplay(this._label);
  final String _label;
  String get label => tr(_label);

  static ReaderAnnotationDisplay? fromName(Object? value) =>
      values.where((mode) => mode.name == value).firstOrNull;
}

enum ReaderTone {
  original('原色'),
  paper('暖纸'),
  kindle('仿 Kindle');

  const ReaderTone(this._label);
  final String _label;
  String get label => tr(_label);
}

enum ReaderTurnEffect {
  none('无动画', '翻页时直接显示下一页'),
  slide('滑动', '页面沿阅读方向平滑切换'),
  fade('淡入', '新页面轻柔淡入'),
  curl('仿真翻页', '弯曲纸张、透印背面与柔和折痕阴影');

  const ReaderTurnEffect(this._label, this._description);
  final String _label, _description;
  String get label => tr(_label);
  String get description => tr(_description);
}

/// Reading recipes, not assumptions about a book's country or language.
enum ReaderPreset {
  manga('日漫 · 从右往左', '向右滑动或点左侧进入下一页，双页先读右页'),
  leftToRight('页漫 · 从左往右', '从左往右翻页，适合整页'),
  webtoon('条漫 · 纵向连续', '从上往下滚动，适合宽度');

  const ReaderPreset(this._label, this._description);
  final String _label, _description;
  String get label => tr(_label);
  String get description => tr(_description);

  ReaderPreferences apply(ReaderPreferences current) => ReaderPreferences(
    direction: this == manga ? 'rightToLeft' : 'leftToRight',
    layout: this == webtoon ? 'continuous' : 'horizontal',
    fit: this == webtoon ? 'width' : 'page',
    doublePage: current.doublePage,
    coverAlone: current.coverAlone,
    splitWide: current.splitWide,
    swapSplitHalves: current.swapSplitHalves,
    brightness: current.brightness,
    tone: current.tone,
    lineEnhancement: current.lineEnhancement,
    turnEffect: current.turnEffect,
    gutterMode: current.gutterMode,
    annotationDisplay: current.annotationDisplay,
  );

  bool matches(ReaderPreferences current) {
    final expected = apply(current).toJson();
    final actual = current.toJson();
    return expected.keys.every((key) => expected[key] == actual[key]);
  }
}
