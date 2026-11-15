import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'document_edition_editor.dart' show fileEdition;
import 'publication_names.dart' show originalVolumeFilename;

const _aliases = <String, String>{
  '臺版': '台版',
  '台湾版': '台版',
  '臺灣版': '台版',
  '日本版': '日版',
  '日文': '日版',
  '简中': '简体版',
  '簡中': '简体版',
  '簡體版': '简体版',
  '繁中': '繁体版',
  '繁體版': '繁体版',
  '民间版': '民间',
  '民間版': '民间',
  '民間': '民间',
  '全彩版': '彩版',
  '全彩': '彩版',
  '黑白版': '黑白',
  '單頁': '单页',
  '雙頁': '双页',
  '連載版': '连载版',
  '東立': '东立',
  '东立出版社': '东立',
  '東立出版社': '东立',
  '尖端出版': '尖端',
  '尖端出版社': '尖端',
  '4k': '4K',
  '４Ｋ': '4K',
  '４ｋ': '4K',
};

enum _Tone {
  blue(0xFF1C5483, 0xFF9BCFFA),
  rose(0xFF922F5D, 0xFFF4AED0),
  purple(0xFF624394, 0xFFD7BDF6),
  teal(0xFF176653, 0xFF99E0C7),
  orange(0xFF844616, 0xFFEFBC82),
  slate(0xFF4B566A, 0xFFC3CDDB),
  green(0xFF406421, 0xFFBCE093);

  const _Tone(this.light, this.dark);
  final int light, dark;
}

const _tonesByLabel = <String, _Tone>{
  '台版': _Tone.teal,
  '日版': _Tone.blue,
  '港版': _Tone.orange,
  '简体版': _Tone.blue,
  '繁体版': _Tone.teal,
  '民间': _Tone.purple,
  '连载版': _Tone.purple,
  '东立': _Tone.orange,
  '尖端': _Tone.rose,
  '彩版': _Tone.rose,
  '黑白': _Tone.slate,
  '单页': _Tone.blue,
  '双页': _Tone.purple,
  '4K': _Tone.green,
  '2K': _Tone.green,
  '1080P': _Tone.green,
};

const _compactLabels = <String, String>{
  '台版': '台',
  '日版': '日',
  '港版': '港',
  '简体版': '简',
  '繁体版': '繁',
  '连载版': '连载',
  '彩版': '彩',
  '单页': '单',
  '双页': '双',
  '电子版': '电',
  '電子版': '电',
  '扫描': '扫',
  '扫描版': '扫',
  '掃描': '扫',
  '掃描版': '扫',
};

String editionTagDisplayLabel(String label) => _compactLabels[label] ?? label;

String canonicalEditionQualifier(String label) =>
    const {
      '電子版': '电子版',
      '数位版': '电子版',
      '數位版': '电子版',
      '扫描': '扫描版',
      '掃描': '扫描版',
      '掃描版': '扫描版',
      '長鴻': '长鸿',
      '文化傳信': '文化传信',
      '單行本': '单行本',
      '愛藏版': '爱藏版',
      '豪華版': '豪华版',
      '合訂本': '合订本',
      '8k': '8K',
      '８Ｋ': '8K',
      '８ｋ': '8K',
    }[label] ??
    label;

final _fileExtension = RegExp(
  r'\.(cbz|cbr|cb7|cbt|zip|rar|7z|tar|pdf|epub|mobi|azw3)$',
  caseSensitive: false,
);
final _bracketed = RegExp(r'[\[【(（［]([^\]】)）］]+)[\]】)）］]');
final _bracketedSuffix = RegExp(r'\s*[\[【(（［]([^\]】)）］]+)[\]】)）］]$');
final _editionFieldPattern = RegExp(
  r'[\[【(（［][^\]】)）］]+[\]】)）］]|([·・、,，/／|｜;；+＋]+)',
);
final _knownTerms = [
  ...{..._aliases.keys, ..._tonesByLabel.keys},
]..sort((a, b) => b.length.compareTo(a.length));
final _knownAlternation = _knownTerms.map(RegExp.escape).join('|');
final _knownGroup = RegExp('(?:$_knownAlternation)', caseSensitive: false);
final _filenameSuffix = RegExp(
  '[\\s·・、,，_+＋\\-]($_knownAlternation)\$',
  caseSensitive: false,
);

/// Splits the stored value for display or editing while preserving custom names.
List<String> splitEditionValue(String? value) {
  final trimmed = value?.trim() ?? '';
  final parts = <String>[];
  var start = 0;
  for (final match in _editionFieldPattern.allMatches(trimmed)) {
    if (match.group(1) == null) continue;
    parts.add(trimmed.substring(start, match.start));
    start = match.end;
  }
  parts.add(trimmed.substring(start));
  final fields = <String>[];
  for (final part in parts) {
    final text = part.trim();
    if (text.isEmpty) continue;
    final brackets = _bracketed.allMatches(text).toList();
    if (brackets.isNotEmpty && text.replaceAll(_bracketed, '').trim().isEmpty) {
      fields.addAll(
        brackets.expand((match) => splitEditionValue(match.group(1))),
      );
      continue;
    }
    final matches = _knownGroup.allMatches(text).toList();
    var end = 0;
    for (final match in matches) {
      if (text.substring(end, match.start).trim().isNotEmpty) break;
      end = match.end;
    }
    if (matches.isNotEmpty &&
        end == matches.last.end &&
        text.substring(end).trim().isEmpty) {
      fields.addAll(matches.map((match) => match.group(0)!));
    } else {
      fields.add(text);
    }
  }
  return fields;
}

String _displayLabel(String value) {
  final lower = value.toLowerCase();
  return _aliases[lower] ??
      (const {'2k', '1080p'}.contains(lower) ? lower.toUpperCase() : value);
}

({int start, List<String> labels})? _tagSuffix(String stem) {
  final bracket = _bracketedSuffix.firstMatch(stem);
  if (bracket != null) {
    final labels = splitEditionValue(
      bracket.group(1),
    ).map(_displayLabel).toList();
    if (labels.isNotEmpty && labels.every(_tonesByLabel.containsKey)) {
      return (start: bracket.start, labels: labels);
    }
    return null;
  }
  final match = _filenameSuffix.firstMatch(stem);
  return match == null
      ? null
      : (start: match.start, labels: [_displayLabel(match.group(1)!)]);
}

/// Keeps filename annotations out of a generated display subtitle.
String withoutEditionTagSuffix(String title) {
  final suffix = _fileExtension.firstMatch(title);
  var stem = title.substring(0, suffix?.start ?? title.length).trimRight();
  final original = stem;
  while (true) {
    final tag = _tagSuffix(stem);
    if (tag == null || tag.start == 0) break;
    stem = stem.substring(0, tag.start).trimRight();
  }
  return stem == original || stem.isEmpty
      ? title
      : '$stem${suffix?.group(0) ?? ''}';
}

List<String> buildEditionLabels(
  String? edition, {
  String? fileName,
  String? publisher,
}) {
  final labels = <String>{...splitEditionValue(edition).map(_displayLabel)};
  if (fileName != null && fileName.isNotEmpty) {
    var base = fileName.replaceFirst(_fileExtension, '').trimRight();
    for (final match in _bracketed.allMatches(base)) {
      labels.addAll(
        splitEditionValue(
          match.group(1),
        ).map(_displayLabel).where(_tonesByLabel.containsKey),
      );
    }
    while (true) {
      final tag = _tagSuffix(base);
      if (tag == null) break;
      labels.addAll(tag.labels);
      base = base.substring(0, tag.start).trimRight();
    }
  }
  if (publisher?.trim() case final String name when name.isNotEmpty) {
    labels.add(_displayLabel(name));
  }
  return labels.toList(growable: false);
}

List<String> editionLabelsForEntry(
  LibraryEntry entry, {
  String? fallbackEdition,
  String? publisher,
}) => buildEditionLabels(
  entry.editionIsManual ? entry.edition : fileEdition(entry) ?? fallbackEdition,
  fileName: entry.editionIsManual ? null : originalVolumeFilename(entry),
  publisher: entry.editionIsManual ? null : publisher,
);

Map<String, Object> nativeEditionTag(String label) {
  final tone = _tonesByLabel[label] ?? _Tone.slate;
  return {
    'label': label,
    'displayLabel': editionTagDisplayLabel(label),
    'light': tone.light,
    'dark': tone.dark,
  };
}

class EditionTags extends StatelessWidget {
  const EditionTags({
    super.key,
    this.edition,
    this.fileName,
    this.publisher,
    this.compact = false,
  }) : labels = null;

  const EditionTags.labels(this.labels, {super.key, this.compact = false})
    : edition = null,
      fileName = null,
      publisher = null;

  factory EditionTags.fromEntry(
    LibraryEntry entry, {
    Key? key,
    bool compact = false,
  }) => EditionTags.labels(
    editionLabelsForEntry(entry),
    key: key,
    compact: compact,
  );

  final String? edition, fileName, publisher;
  final List<String>? labels;
  final bool compact;
  static const _spacing = 4.0;

  @override
  Widget build(BuildContext context) {
    final tags =
        labels ??
        buildEditionLabels(edition, fileName: fileName, publisher: publisher);
    if (tags.isEmpty) return const SizedBox.shrink();
    Widget wrap(Iterable<String> visible) => Wrap(
      spacing: _spacing,
      runSpacing: _spacing,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [for (final label in visible) EditionTag(label: label)],
    );
    if (!compact) return wrap(tags);
    if (tags.length == 1) {
      final label = tags.single;
      final tag = EditionTag(label: label);
      return editionTagDisplayLabel(label) == label
          ? Tooltip(message: label, child: tag)
          : tag;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        double width(String label) {
          painter.text = TextSpan(
            text: editionTagDisplayLabel(label),
            style: EditionTag.textStyle(context),
          );
          painter.layout();
          return painter.width.ceilToDouble() +
              EditionTag.horizontalPadding * 2;
        }

        final widths = tags.map(width).toList(growable: false);
        var remaining =
            widths.fold<double>(0, (sum, size) => sum + size) +
            (tags.length - 1) * _spacing;
        var shown = tags.length;
        while (shown > 1) {
          final hidden = tags.length - shown;
          final moreWidth = hidden == 0 ? 0 : width('+$hidden') + _spacing;
          if (remaining + moreWidth <= constraints.maxWidth) break;
          shown--;
          remaining -= widths[shown] + _spacing;
        }
        painter.dispose();

        if (shown == tags.length && remaining <= constraints.maxWidth) {
          return wrap(tags);
        }
        final visible = tags.take(shown);
        return Tooltip(
          message: tags.join(' · '),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: EditionTag(label: visible.first)),
              for (final label in visible.skip(1)) ...[
                const SizedBox(width: _spacing),
                EditionTag(label: label),
              ],
              if (shown < tags.length) ...[
                const SizedBox(width: _spacing),
                Flexible(child: EditionTag(label: '+${tags.length - shown}')),
              ],
            ],
          ),
        );
      },
    );
  }
}

class EditionTag extends StatelessWidget {
  const EditionTag({
    super.key,
    required this.label,
    this.selected = true,
    this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  static const horizontalPadding = 6.0;

  static TextStyle textStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall!.copyWith(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
        height: 1.2,
      );

  @override
  Widget build(BuildContext context) {
    final displayLabel = editionTagDisplayLabel(label);
    final palette = CNPalette.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    final tone = _tonesByLabel[label] ?? _Tone.slate;
    final foreground = !selected
        ? palette.textSecondary
        : contrast
        ? palette.textPrimary
        : Color(palette.dark ? tone.dark : tone.light);
    final fill = selected && !contrast
        ? foreground.withValues(alpha: palette.dark ? .17 : .11)
        : palette.hover;
    const radius = BorderRadius.all(Radius.circular(6));
    final shape = RoundedRectangleBorder(
      borderRadius: radius,
      side: BorderSide(
        color: contrast
            ? foreground
            : foreground.withValues(alpha: selected ? .25 : .17),
        width: contrast ? 1 : .6,
      ),
    );
    final text = Text(
      displayLabel,
      semanticsLabel: label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: textStyle(context).copyWith(color: foreground),
    );
    final Widget chip;
    if (onPressed != null) {
      chip = Semantics(
        toggled: selected,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            shape: shape,
            side: shape.side,
            foregroundColor: foreground,
            backgroundColor: fill,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            minimumSize: const Size(0, 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: onPressed,
          child: text,
        ),
      );
    } else {
      chip = DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 2,
          ),
          child: text,
        ),
      );
    }
    return displayLabel == label
        ? chip
        : Tooltip(
            message: label,
            triggerMode: TooltipTriggerMode.manual,
            excludeFromSemantics: true,
            child: chip,
          );
  }
}
