import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'edition_tags.dart';

/// A reading scope, not a new identity or a replacement for any source file.
/// Every registered file and special publication in this edition is retained.
final class SeriesReadingEdition {
  SeriesReadingEdition._(this.key, this.label, this.isTaiwan, this.documents);

  final String key, label;
  final bool isTaiwan;
  final List<LibraryEntry> documents;
  bool get isUnlabelled => key == '[]';
  SeriesSummary get summary => summarizeSeries(documents).single;
}

List<SeriesReadingEdition> seriesReadingEditions(
  Iterable<LibraryEntry> entries,
) {
  final byEdition = <String, List<LibraryEntry>>{};
  final labelsByEdition = <String, List<String>>{};
  final taiwan = <String>{};
  final seen = <DocumentId>{};
  for (final entry in entries) {
    if (!seen.add(entry.document.id)) continue;
    final metadata = storedEditionMetadata(entry);
    final markets = metadata.labels.where(editionMarkets.contains).toSet();
    // Keep explicit markets/languages when a publisher normally replaces the
    // generic identity label. A mixed/uncertain market is never Taiwan-default.
    final labels = {
      ...metadata.identity.labels,
      ...markets,
      ...metadata.labels.where(const {'简体版', '繁体版'}.contains),
    }.toList()..sort();
    final key = jsonEncode(labels);
    labelsByEdition[key] = labels;
    byEdition.putIfAbsent(key, () => []).add(entry);
    if (markets.length == 1 && markets.single == '台版') taiwan.add(key);
  }
  final groups = [
    for (final group in byEdition.entries)
      SeriesReadingEdition._(
        group.key,
        labelsByEdition[group.key]!.isEmpty
            ? '未标注版本'
            : labelsByEdition[group.key]!.join(' · '),
        taiwan.contains(group.key),
        List.unmodifiable(
          group.value..sort(
            (a, b) => a.document.id.value.compareTo(b.document.id.value),
          ),
        ),
      ),
  ];
  groups.sort((a, b) {
    if (a.isTaiwan != b.isTaiwan) return a.isTaiwan ? -1 : 1;
    if (a.isUnlabelled != b.isUnlabelled) return a.isUnlabelled ? 1 : -1;
    final label = a.label.compareTo(b.label);
    return label == 0 ? a.key.compareTo(b.key) : label;
  });
  return List.unmodifiable(groups);
}

SeriesReadingEdition? selectSeriesReadingEdition(
  List<SeriesReadingEdition> editions, {
  String? preferredKey,
}) =>
    editions.where((edition) => edition.key == preferredKey).firstOrNull ??
    editions.firstOrNull;

class SeriesReadingEditionMenu extends StatelessWidget {
  const SeriesReadingEditionMenu({
    super.key,
    required this.editions,
    required this.selected,
    required this.preferredKey,
    required this.onChanged,
  });

  final List<SeriesReadingEdition> editions;
  final SeriesReadingEdition? selected;
  final String? preferredKey;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => CNPopupMenuButton<String>(
    key: const ValueKey('series-reading-edition-menu'),
    tooltip: '切换阅读版本',
    enabled: editions.isNotEmpty,
    position: PopupMenuPosition.under,
    onSelected: (value) => onChanged(value == 'automatic' ? null : value),
    itemBuilder: (_) => [
      CNCheckedMenuItem(
        value: 'automatic',
        checked: preferredKey == null,
        child: const Text('自动选择（优先台版）'),
      ),
      const PopupMenuDivider(),
      for (final edition in editions)
        CNCheckedMenuItem(
          key: ValueKey('series-reading-edition-${edition.key}'),
          value: edition.key,
          checked: preferredKey == edition.key,
          child: Text('${edition.label} · ${edition.documents.length} 个文件'),
        ),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(CupertinoIcons.doc_on_doc, size: 16),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              selected?.label ?? '暂无阅读版本',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          const Icon(CupertinoIcons.chevron_down, size: 11),
        ],
      ),
    ),
  );
}
