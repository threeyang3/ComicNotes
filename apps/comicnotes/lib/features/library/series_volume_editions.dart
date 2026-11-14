import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import 'edition_tags.dart';
import 'library_macos_chrome.dart';
import 'series_volume_actions.dart';

/// The labels shown on a file are also its searchable version attributes.
class SeriesEditionFilter {
  const SeriesEditionFilter.all() : this._(const <String>{}, isUntagged: false);
  const SeriesEditionFilter.untagged()
    : this._(const <String>{}, isUntagged: true);
  factory SeriesEditionFilter.byTags(Iterable<String> tags) =>
      SeriesEditionFilter._(
        Set.unmodifiable(tags.toSet().toList()..sort()),
        isUntagged: false,
      );
  const SeriesEditionFilter._(this.tags, {required this.isUntagged});

  final Set<String> tags;
  final bool isUntagged;
  bool get isAll => !isUntagged && tags.isEmpty;
  String get label => isUntagged
      ? '未标注'
      : isAll
      ? '全部版本'
      : tags.join(' · ');

  bool matches(LibraryEntry entry) {
    if (isAll) return true;
    final labels = editionLabelsForEntry(entry);
    return isUntagged ? labels.isEmpty : tags.every(labels.contains);
  }

  @override
  bool operator ==(Object other) =>
      other is SeriesEditionFilter &&
      other.isUntagged == isUntagged &&
      setEquals(other.tags, tags);

  @override
  int get hashCode => Object.hash(isUntagged, Object.hashAllUnordered(tags));
}

class SeriesEditionOption {
  const SeriesEditionOption(this.label, this.count);

  /// A null label represents a file with no visible version tags.
  final String? label;
  final int count;
}

List<SeriesEditionOption> seriesEditionOptions(
  Iterable<LibraryEntry> entries, {
  SeriesEditionFilter selected = const SeriesEditionFilter.all(),
}) {
  final seen = <DocumentId>{};
  final counts = <String, int>{for (final tag in selected.tags) tag: 0};
  var untagged = 0;
  for (final entry in entries) {
    if (!seen.add(entry.document.id)) continue;
    final tags = editionLabelsForEntry(entry);
    if (tags.isEmpty) untagged++;
    for (final tag in tags) {
      counts.update(tag, (count) => count + 1, ifAbsent: () => 1);
    }
  }
  return [
    for (final tag in counts.keys.toList()..sort())
      SeriesEditionOption(tag, counts[tag]!),
    if (untagged > 0 || selected.isUntagged)
      SeriesEditionOption(null, untagged),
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

  Future<void> _choose(BuildContext context) async {
    final tags = selected.tags.toSet();
    var untagged = selected.isUntagged;
    final result = await showDialog<SeriesEditionFilter>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, update) => CNDialog(
          title: const Text('按版本标签筛选'),
          maxWidth: 360,
          content: SizedBox(
            width: 320,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('同时勾选多个标签时，只显示符合全部标签的卷册。'),
                const SizedBox(height: 8),
                if (options.isEmpty) const Text('暂无版本标签。'),
                for (final option in options)
                  CheckboxListTile(
                    key: ValueKey(
                      option.label == null
                          ? 'series-edition-untagged'
                          : 'series-edition-tag-${option.label}',
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: option.label == null
                        ? untagged
                        : tags.contains(option.label),
                    title: option.label == null
                        ? const Text('未标注')
                        : Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: EditionTag(label: option.label!),
                          ),
                    secondary: Text('${option.count} 个文件'),
                    onChanged: (checked) => update(() {
                      if (option.label case final tag?) {
                        if (checked == true) {
                          untagged = false;
                          tags.add(tag);
                        } else {
                          tags.remove(tag);
                        }
                      } else {
                        untagged = checked == true;
                        if (untagged) tags.clear();
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: tags.isEmpty && !untagged
                  ? null
                  : () => update(() {
                      tags.clear();
                      untagged = false;
                    }),
              child: const Text('清除筛选'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                untagged
                    ? const SeriesEditionFilter.untagged()
                    : SeriesEditionFilter.byTags(tags),
              ),
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
    if (context.mounted && result != null && result != selected) {
      onChanged(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final active = !selected.isAll;
    return KeyedSubtree(
      key: ValueKey(selected),
      child: Semantics(
        selected: active,
        value: active ? selected.label : null,
        child: IconButton(
          key: const ValueKey('series-edition-filter-menu'),
          tooltip: '版本筛选',
          icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
          style: usesMacLibraryChrome(context)
              ? macLibraryIconStyle(
                  context,
                  size: const Size.square(32),
                  active: active,
                )
              : IconButton.styleFrom(
                  fixedSize: const Size.square(32),
                  minimumSize: const Size.square(32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  backgroundColor: active
                      ? palette.selected
                      : Colors.transparent,
                  foregroundColor: active
                      ? palette.accent
                      : palette.textSecondary,
                  hoverColor: palette.hover,
                ),
          onPressed: () => _choose(context),
        ),
      ),
    );
  }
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
    final mac = usesMacLibraryChrome(context);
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
      position: mac ? PopupMenuPosition.under : null,
      style: mac
          ? macLibraryIconStyle(
              context,
              size: const Size.square(32),
              active: active,
            )
          : IconButton.styleFrom(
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
