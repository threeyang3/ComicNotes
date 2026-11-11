import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'document_edition_editor.dart';

/// Matches the existing file-version label, including an explicitly cleared
/// manual label. A compound edition stays distinct from any one of its parts.
class SeriesEditionFilter {
  const SeriesEditionFilter.all() : isAll = true, edition = null;

  factory SeriesEditionFilter.only(String? edition) =>
      SeriesEditionFilter._(normalizeDocumentEdition(edition));

  const SeriesEditionFilter._(this.edition) : isAll = false;

  final bool isAll;
  final String? edition;

  String get label => isAll ? '全部版本' : edition ?? '未标注';

  bool matches(LibraryEntry entry) =>
      isAll || normalizeDocumentEdition(fileEdition(entry)) == edition;

  @override
  bool operator ==(Object other) =>
      other is SeriesEditionFilter &&
      other.isAll == isAll &&
      other.edition == edition;

  @override
  int get hashCode => Object.hash(isAll, edition);
}

class SeriesEditionOption {
  const SeriesEditionOption(this.filter, this.count);

  final SeriesEditionFilter filter;
  final int count;
}

List<SeriesEditionOption> seriesEditionOptions(
  Iterable<LibraryEntry> entries, {
  SeriesEditionFilter selected = const SeriesEditionFilter.all(),
}) {
  final ids = <DocumentId>{};
  final counts = <String?, int>{};
  for (final entry in entries) {
    if (!ids.add(entry.document.id)) continue;
    final edition = normalizeDocumentEdition(fileEdition(entry));
    counts.update(edition, (count) => count + 1, ifAbsent: () => 1);
  }
  // Keep an emptied selection visible after files are removed or relabelled,
  // so that it never silently broadens back to all versions.
  if (!selected.isAll) counts.putIfAbsent(selected.edition, () => 0);
  final known = counts.keys.nonNulls.toList()..sort();
  return [
    SeriesEditionOption(const SeriesEditionFilter.all(), ids.length),
    for (final edition in [...known, if (counts.containsKey(null)) null])
      SeriesEditionOption(SeriesEditionFilter.only(edition), counts[edition]!),
  ];
}

SeriesSummary filterSeriesEdition(
  SeriesSummary summary,
  SeriesEditionFilter filter,
) {
  if (filter.isAll) return summary;
  final entries = summary.documents.where(filter.matches).toList();
  return entries.isEmpty
      ? SeriesSummary(
          series: summary.series,
          publications: const [],
          documents: const [],
        )
      : summarizeSeries(entries).single;
}

class SeriesEditionFilterBar extends StatelessWidget {
  const SeriesEditionFilterBar({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final List<SeriesEditionOption> options;
  final SeriesEditionFilter selected;
  final ValueChanged<SeriesEditionFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final selectedOption = options.firstWhere(
          (option) => option.filter == selected,
          orElse: () => options.first,
        );
        if (constraints.maxWidth < 520) {
          final menuWidth = constraints.maxWidth > 280
              ? 280.0
              : constraints.maxWidth;
          return Align(
            alignment: Alignment.centerLeft,
            child: CNPopupMenuButton<SeriesEditionFilter>(
              key: const ValueKey('series-edition-filter-menu'),
              tooltip: '版本筛选',
              onSelected: onChanged,
              itemBuilder: (_) => [
                for (final option in options)
                  CNCheckedMenuItem(
                    value: option.filter,
                    checked: option.filter == selected,
                    child: Text('${option.filter.label} · ${option.count} 个文件'),
                  ),
              ],
              child: SizedBox(
                width: menuWidth,
                child: Container(
                  key: ValueKey(selected),
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    border: Border.all(
                      color: palette.accent.withValues(alpha: .3),
                    ),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.line_horizontal_3,
                        size: 14,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${selectedOption.filter.label} ${selectedOption.count}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: palette.accent),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        CupertinoIcons.chevron_down,
                        size: 10,
                        color: palette.accent,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        return Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final option in options)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                child: Tooltip(
                  message: '${option.filter.label} · ${option.count} 个文件',
                  child: ChoiceChip(
                    key: ValueKey(option.filter),
                    selected: option.filter == selected,
                    showCheckmark: false,
                    onSelected: (_) => onChanged(option.filter),
                    label: Text(
                      '${option.filter.label} ${option.count}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: option.filter == selected
                          ? palette.accent
                          : palette.textSecondary,
                    ),
                    backgroundColor: palette.surfaceElevated,
                    selectedColor: Color.alphaBlend(
                      palette.accent.withValues(alpha: .1),
                      palette.surfaceElevated,
                    ),
                    surfaceTintColor: Colors.transparent,
                    side: BorderSide(
                      color: option.filter == selected
                          ? palette.accent.withValues(alpha: .3)
                          : palette.separator,
                    ),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
