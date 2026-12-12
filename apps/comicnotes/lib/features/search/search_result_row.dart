import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../library/edition_tags.dart';

/// One reading destination. Align the source and excerpt under the title
/// regardless of whether the leading artwork is a cover or a note glyph.
class SearchResultRow extends StatelessWidget {
  const SearchResultRow({
    super.key,
    required this.tapKey,
    required this.query,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.detail,
    this.editionLabels = const [],
  });

  final Key tapKey;
  final String query, title, subtitle;
  final String? detail;
  final Widget leading;
  final List<String> editionLabels;
  final VoidCallback? onTap;

  // maxLines limits painting but a full note would still reach paragraph
  // layout. Keep the preview bounded without splitting emoji or diacritics.
  static String _preview(String value) {
    if (value.length <= 160) return value;
    final head = value.characters.take(160).toString();
    return head.length == value.length ? value : '$head…';
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final theme = Theme.of(context).textTheme;
    final needle = query.toLowerCase();
    final highlight = TextStyle(
      color: palette.accentTextOn(palette.canvas),
      fontWeight: FontWeight.w700,
    );

    Widget line(String text, TextStyle? style) {
      // Preserve the original casing. Avoid using folded offsets when a
      // Unicode case conversion changed the length of the string.
      final folded = text.toLowerCase();
      final start = needle.isEmpty || folded.length != text.length
          ? -1
          : folded.indexOf(needle);
      if (start < 0) {
        return Text(
          _preview(text),
          style: style,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        );
      }
      final end = start + needle.length;
      // A match in the middle of a long note must survive the two-line limit.
      final before = text.substring(0, start);
      final prefix = text.length > 36 || before.contains('\n')
          ? before.characters.takeLast(12).toString().replaceAll('\n', ' ')
          : before;
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: prefix.length < before.length ? '…$prefix' : prefix),
            TextSpan(
              text: _preview(text.substring(start, end)),
              style: highlight,
            ),
            TextSpan(text: _preview(text.substring(end))),
          ],
        ),
        style: style,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: tapKey,
        borderRadius: CNRadius.item,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            children: [
              SizedBox(width: 44, child: Center(child: leading)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    line(
                      title,
                      theme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    line(subtitle, theme.bodySmall),
                    if (editionLabels.isNotEmpty)
                      EditionTags.labels(editionLabels),
                    if (detail != null && detail!.trim().isNotEmpty)
                      line(detail!, theme.bodyMedium),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                CupertinoIcons.chevron_right,
                size: 13,
                color: palette.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
