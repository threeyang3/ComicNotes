import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum KindleSize {
  compact('轻量', 758, 1024),
  kindle('Paperwhite 3 / 4', 1072, 1448),
  paperwhite('Paperwhite 5', 1236, 1648),
  colorsoft('Paperwhite 6 / Colorsoft', 1272, 1696),
  scribe('Scribe', 1860, 2480),
  scribeColorsoft('Scribe Colorsoft', 1986, 2648);

  const KindleSize(this._label, this.width, this.height);
  final String _label;
  String get label => tr(_label);
  final int width, height;
  String get display => '$label  ·  $width × $height';
}

enum KindleSpread {
  automatic('普通双页拆分，超宽图旋转'),
  split('横向双页都拆分'),
  rotate('横向双页都旋转'),
  both('拆页并保留识别到的跨页');

  const KindleSpread(this._label);
  final String _label;
  String get label => tr(_label);
}

enum KindleCover {
  smart('智能裁出正封'),
  fill('智能裁切并填满屏幕'),
  left('取左侧封面'),
  right('取右侧封面'),
  fit('完整保留封面');

  const KindleCover(this._label);
  final String _label;
  String get label => tr(_label);
}

class KindleOptions {
  const KindleOptions({
    this.size = KindleSize.kindle,
    this.spread = KindleSpread.automatic,
    this.cover = KindleCover.smart,
    this.background = false,
  });

  final KindleSize size;
  final KindleSpread spread;
  final KindleCover cover;
  final bool background;

  factory KindleOptions.fromFields(
    Map<dynamic, dynamic> fields, {
    KindleOptions defaults = const KindleOptions(),
  }) => KindleOptions(
    size:
        KindleSize.values.where((v) => v.name == fields['size']).firstOrNull ??
        defaults.size,
    spread:
        KindleSpread.values
            .where((v) => v.name == fields['spread'])
            .firstOrNull ??
        defaults.spread,
    cover:
        KindleCover.values
            .where((v) => v.name == fields['cover'])
            .firstOrNull ??
        defaults.cover,
    background: switch (fields['delivery']) {
      'background' => true,
      'dialog' => false,
      _ => defaults.background,
    },
  );

  Map<String, String> toFields() => {
    'size': size.name,
    'spread': spread.name,
    'cover': cover.name,
    'delivery': background ? 'background' : 'dialog',
  };
}
