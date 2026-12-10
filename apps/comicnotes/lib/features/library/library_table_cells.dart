import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'edition_tags.dart';
import 'library_columns.dart';

enum _Tone {
  green(0xFF28674F, 0xFF9CD9BA),
  blue(0xFF245D9A, 0xFFA3CBFC),
  violet(0xFF65499A, 0xFFD2BAFC),
  amber(0xFF805118, 0xFFF4CB8B),
  rose(0xFF8A4169, 0xFFF3ADD2),
  slate(0xFF515D6C, 0xFFB5C0CC);

  const _Tone(this.light, this.dark);
  final int light, dark;

  Color ink(CNPalette palette) => Color(palette.dark ? dark : light);
  Color fill(CNPalette palette) => Color.alphaBlend(
    ink(palette).withValues(alpha: palette.dark ? .18 : .11),
    palette.surfaceElevated,
  );
}

const _tagTones = [
  _Tone.violet,
  _Tone.rose,
  _Tone.blue,
  _Tone.green,
  _Tone.amber,
];

_Tone _tagTone(String tag) =>
    _tagTones[tag.runes.fold(
      0,
      (hash, rune) => (hash * 31 + rune) % _tagTones.length,
    )];

Widget libraryTableCell(
  LibraryListColumn column,
  String value,
  CNPalette palette, {
  required TextStyle textStyle,
  bool customTemplate = false,
  bool wrapText = false,
}) {
  Widget plain() => Text(
    value,
    maxLines: wrapText ? null : 1,
    overflow: wrapText ? null : TextOverflow.ellipsis,
    style: textStyle,
  );

  if (value == '—' || value.trim().isEmpty) return plain();
  if (customTemplate) {
    return Tooltip(message: value, excludeFromSemantics: true, child: plain());
  }
  if (column == LibraryListColumn.edition) {
    return EditionTags(edition: value, compact: !wrapText);
  }
  if (column == LibraryListColumn.tags) {
    final tags = value.split('、');
    if (wrapText) {
      return Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [for (final tag in tags) _pill(tag, _tagTone(tag), palette)],
      );
    }
    return Tooltip(
      message: value,
      excludeFromSemantics: true,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final showTwo = bounds.maxWidth >= 150 && tags.length >= 2;
          return Row(
            children: [
              Flexible(child: _pill(tags.first, _tagTone(tags.first), palette)),
              if (showTwo) ...[
                const SizedBox(width: 4),
                Flexible(child: _pill(tags[1], _tagTone(tags[1]), palette)),
              ],
              if (tags.length > (showTwo ? 2 : 1))
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    '+${tags.length - (showTwo ? 2 : 1)}',
                    style: textStyle.copyWith(fontSize: 10),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
  if (column == LibraryListColumn.progress && value.endsWith('%')) {
    final progress = double.tryParse(value.substring(0, value.length - 1));
    if (progress != null && progress.isFinite) {
      final tone = progress >= 100 ? _Tone.green : _Tone.blue;
      final percentage = Text(
        value,
        style: textStyle.copyWith(fontSize: 11, color: tone.ink(palette)),
      );
      return LayoutBuilder(
        builder: (context, bounds) {
          if (bounds.maxWidth < 50) {
            return Align(alignment: Alignment.centerLeft, child: percentage);
          }
          return Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: CNRadius.pill,
                  child: ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: (progress / 100).clamp(0.0, 1.0),
                      minHeight: 4,
                      color: tone.ink(palette),
                      backgroundColor: tone.fill(palette),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              percentage,
            ],
          );
        },
      );
    }
  }
  bool isLabel(String key) => value == tr(key) || value == key;
  final tone = switch (column) {
    LibraryListColumn.publicationStatus =>
      isLabel('已完结')
          ? _Tone.green
          : isLabel('连载中')
          ? _Tone.blue
          : isLabel('暂停') || isLabel('休刊') || isLabel('停更')
          ? _Tone.amber
          : _Tone.slate,
    LibraryListColumn.format => _Tone.violet,
    LibraryListColumn.file =>
      isLabel('已下载') || isLabel('本机') || isLabel('本地导入')
          ? _Tone.green
          : isLabel('网盘')
          ? _Tone.blue
          : _Tone.amber,
    LibraryListColumn.progress => isLabel('已读完') ? _Tone.green : _Tone.slate,
    _ => null,
  };
  return tone == null
      ? plain()
      : Align(
          alignment: Alignment.centerLeft,
          child: _pill(value, tone, palette),
        );
}

Widget _pill(String value, _Tone tone, CNPalette palette) => DecoratedBox(
  decoration: BoxDecoration(
    color: tone.fill(palette),
    borderRadius: CNRadius.pill,
  ),
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    child: Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: tone.ink(palette),
      ),
    ),
  ),
);
