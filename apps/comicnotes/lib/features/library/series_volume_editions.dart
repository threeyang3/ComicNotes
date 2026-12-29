import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'edition_tags.dart';
import 'series_edition_filter.dart';
import 'publication_section.dart';
import 'library_macos_chrome.dart';
import 'series_volume_actions.dart';

export 'series_edition_filter.dart';

extension SeriesEditionEntryMatch on SeriesEditionFilter {
  bool matches(LibraryEntry entry) {
    if (isAll) return true;
    return matchesLabels(editionLabelsForEntry(entry));
  }
}

class SeriesEditionOption {
  const SeriesEditionOption(this.label, this.count);

  /// A null label represents a file with no visible version tags.
  final String? label;
  final int count;
}

/// Groups the same visible tags regardless of their order in the source.
class SeriesEditionCatalog {
  SeriesEditionCatalog(Iterable<LibraryEntry> entries, {DocumentId? lastRead}) {
    for (final entry in entries) {
      final id = entry.document.id;
      if (_files.containsKey(id)) continue;
      final group = SeriesEditionFilter.exact(editionLabelsForEntry(entry));
      _files[id] = group;
      counts.update(group, (count) => count + 1, ifAbsent: () => 1);
      for (final tag in group.tags) {
        _tags.update(tag, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    groups = counts.keys.toList()
      ..sort((a, b) {
        if (a.isUntagged != b.isUntagged) return a.isUntagged ? 1 : -1;
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount == 0 ? a.label.compareTo(b.label) : byCount;
      });
    defaultFilter = groups.length > 1
        ? _files[lastRead] ?? groups.first
        : const SeriesEditionFilter.all();
  }

  final _files = <DocumentId, SeriesEditionFilter>{};
  final _tags = <String, int>{};
  final counts = <SeriesEditionFilter, int>{};
  late final List<SeriesEditionFilter> groups;
  late final SeriesEditionFilter defaultFilter;

  SeriesEditionFilter resolve(SeriesEditionFilter? choice) =>
      choice == null || choice.isExact && !counts.containsKey(choice)
      ? defaultFilter
      : choice;

  bool matches(SeriesEditionFilter filter, LibraryEntry entry) {
    final group = _files[entry.document.id];
    return group != null && filter.matchesLabels(group.tags);
  }

  List<SeriesEditionOption> tagOptions(SeriesEditionFilter selected) {
    final labels = {..._tags.keys, ...selected.tags}.toList()..sort();
    final untagged = counts[SeriesEditionFilter.exact(const [])] ?? 0;
    return [
      for (final tag in labels) SeriesEditionOption(tag, _tags[tag] ?? 0),
      if (untagged > 0 || selected.isUntagged)
        SeriesEditionOption(null, untagged),
    ];
  }
}

/// Resolves a saved whole edition using the same fallback as the resource page.
SeriesSummary resourceReadingScope(
  SeriesSummary summary,
  SeriesEditionFilter choice,
) {
  final catalog = SeriesEditionCatalog(
    summary.documents,
    lastRead: primarySeriesReadingScope(summary).lastRead?.document.id,
  );
  return primarySeriesReadingScope(
    filterSeriesEdition(summary, catalog.resolve(choice), catalog: catalog),
  );
}

List<SeriesEditionOption> seriesEditionOptions(
  Iterable<LibraryEntry> entries, {
  SeriesEditionFilter selected = const SeriesEditionFilter.all(),
}) => SeriesEditionCatalog(entries).tagOptions(selected);

SeriesSummary filterSeriesEdition(
  SeriesSummary summary,
  SeriesEditionFilter filter, {
  SeriesEditionCatalog? catalog,
}) {
  if (filter.isAll) return summary;
  final entries = summary.documents
      .where(
        (entry) => catalog?.matches(filter, entry) ?? filter.matches(entry),
      )
      .toList();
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
    final tags = selected.isExact ? <String>{} : selected.tags.toSet();
    var untagged = !selected.isExact && selected.isUntagged;
    var inverted = !selected.isExact && selected.isInverted;
    final result = await showDialog<SeriesEditionFilter>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, update) => CNDialog(
          title: Text(tr('按版本标签筛选')),
          maxWidth: 360,
          content: SizedBox(
            width: 320,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('多选标签时按全部标签匹配，反选会显示其余卷册。')),
                const SizedBox(height: 8),
                if (options.isEmpty) Text(tr('暂无版本标签。')),
                for (final option in options)
                  CNCheckboxListTile(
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
                        ? Text(tr('未标注'))
                        : Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: EditionTag(label: option.label!),
                          ),
                    secondary: Text(
                      trf('{count} 个文件', {'count': option.count}),
                    ),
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
                      if (tags.isEmpty && !untagged) inverted = false;
                    }),
                  ),
                CNCheckboxListTile(
                  key: const ValueKey('series-edition-draft-invert'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(tr('排除匹配的卷册')),
                  value: inverted,
                  onChanged: tags.isEmpty && !untagged
                      ? null
                      : (checked) => update(() => inverted = checked == true),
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
                      inverted = false;
                    }),
              child: Text(tr('清除筛选')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () {
                final filter = untagged
                    ? const SeriesEditionFilter.untagged()
                    : SeriesEditionFilter.byTags(tags);
                Navigator.pop(context, inverted ? filter.inverted() : filter);
              },
              child: Text(tr('应用')),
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
    final active = !selected.isAll && !selected.isExact;
    final touch = CNTheme.usesTouchLayout(context);
    return KeyedSubtree(
      key: ValueKey(selected),
      child: Semantics(
        selected: active,
        value: active ? selected.label : null,
        child: IconButton(
          key: const ValueKey('series-edition-filter-menu'),
          tooltip: tr('版本筛选'),
          icon: const CNSystemSymbol(
            'tag',
            fallback: CupertinoIcons.tag,
            size: 20,
          ),
          style: usesDesktopLibraryChrome(context)
              ? macLibraryIconStyle(
                  context,
                  size: const Size.square(32),
                  active: active,
                )
              : touch
              ? seriesVolumeTouchStyle(
                  context,
                  foreground: active ? palette.accent : palette.textSecondary,
                ).copyWith(
                  backgroundColor: WidgetStatePropertyAll(
                    active ? palette.selected : Colors.transparent,
                  ),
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
