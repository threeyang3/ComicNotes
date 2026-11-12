import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'document_edition_editor.dart';
import 'series_volume_actions.dart';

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
  // Preserve an emptied filter instead of silently broadening to all editions.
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

class SeriesEditionFilterMenu extends StatelessWidget {
  const SeriesEditionFilterMenu({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });
  final List<SeriesEditionOption> options;
  final SeriesEditionFilter selected;
  final ValueChanged<SeriesEditionFilter> onChanged;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: ValueKey(selected),
    child: SeriesVolumeMenuButton<SeriesEditionFilter>(
      key: const ValueKey('series-edition-filter-menu'),
      tooltip: '版本筛选',
      icon: CupertinoIcons.doc_on_doc,
      initialValue: selected,
      active: !selected.isAll,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final option in options)
          CNCheckedMenuItem(
            value: option.filter,
            checked: option.filter == selected,
            child: Text('${option.filter.label} · ${option.count} 个文件'),
          ),
      ],
    ),
  );
}

class SeriesVolumeMenuButton<T> extends StatelessWidget {
  const SeriesVolumeMenuButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.itemBuilder,
    required this.onSelected,
    this.initialValue,
    this.active = false,
    this.enabled = true,
  });
  final String tooltip;
  final IconData icon;
  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T> onSelected;
  final T? initialValue;
  final bool active, enabled;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    Widget menu({
      required String label,
      required PopupMenuItemBuilder<T> builder,
      Key? menuKey,
    }) => CNPopupMenuButton<T>(
      key: menuKey,
      tooltip: label,
      initialValue: initialValue,
      enabled: enabled,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(32),
        minimumSize: const Size.square(32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: active ? palette.selected : Colors.transparent,
        foregroundColor: active ? palette.accent : palette.textSecondary,
        hoverColor: palette.hover,
      ),
      icon: Icon(icon, size: 16),
      onSelected: onSelected,
      itemBuilder: builder,
    );
    if (key == seriesVolumeActionsKey) {
      return SeriesVolumeActionButtons<T>(
        entries: itemBuilder(context),
        enabled: enabled,
        onSelected: onSelected,
        sortButton: (items) => menu(
          label: '卷册排序',
          menuKey: const ValueKey('series-volume-sort-menu'),
          builder: (_) => items,
        ),
      );
    }
    return menu(label: tooltip, builder: itemBuilder);
  }
}
