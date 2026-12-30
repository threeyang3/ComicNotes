import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'edition_tags.dart';
import 'series_volume_actions.dart' show seriesReadingMenuStyle;

/// A reading scope, not a new identity or a replacement for any source file.
/// Every registered file and special publication in this edition is retained.
final class SeriesReadingEdition {
  SeriesReadingEdition._(this.key, this._labels, this.isTaiwan, this.documents);

  final String key;
  final List<String> _labels;
  String get label => isUnlabelled
      ? tr('未标注版本')
      : _labels.map(editionTagAccessibleLabel).join(' · ');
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
    final (:labels, :markets) = _readingEditionLabels(entry);
    final key = jsonEncode(labels);
    labelsByEdition[key] = labels;
    byEdition.putIfAbsent(key, () => []).add(entry);
    // l10n-ignore
    if (markets.length == 1 && markets.single == '台版') {
      // l10n-ignore
      taiwan.add(key); // l10n-ignore
    }
  }
  final groups = [
    for (final group in byEdition.entries)
      SeriesReadingEdition._(
        group.key,
        labelsByEdition[group.key]!,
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
    final label = a._labels.join(' · ').compareTo(b._labels.join(' · '));
    return label == 0 ? a.key.compareTo(b.key) : label;
  });
  return List.unmodifiable(groups);
}

String seriesReadingEditionKey(LibraryEntry entry) =>
    jsonEncode(_readingEditionLabels(entry).labels);

({List<String> labels, Set<String> markets}) _readingEditionLabels(
  LibraryEntry entry,
) {
  final metadata = storedEditionMetadata(entry);
  final markets = metadata.labels.where(editionMarkets.contains).toSet();
  // Keep market and language even when the publisher supplies the identity.
  final labels = {
    ...metadata.identity.labels,
    ...markets,
    ...metadata.labels.where(const {'简体版', '繁体版'}.contains), // l10n-ignore
  }.toList()..sort();
  return (labels: labels, markets: markets);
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
  Widget build(BuildContext context) {
    if (editions.isEmpty) return const SizedBox.shrink();

    return Semantics(
      value: selected?.label,
      child: CNPopupMenuButton<String>(
        key: const ValueKey('series-reading-edition-menu'),
        tooltip: tr('切换阅读版本'),
        position: PopupMenuPosition.under,
        style: seriesReadingMenuStyle(context),
        icon: const CNSystemSymbol(
          'doc.on.doc',
          fallback: CupertinoIcons.doc_on_doc,
          size: 20,
        ),
        onSelected: (value) => onChanged(value == 'automatic' ? null : value),
        itemBuilder: (_) => [
          CNCheckedMenuItem(
            value: 'automatic',
            checked: preferredKey == null,
            child: Text(tr('自动选择（优先台版）')),
          ),
          const PopupMenuDivider(),
          for (final edition in editions)
            CNCheckedMenuItem(
              key: ValueKey('series-reading-edition-${edition.key}'),
              value: edition.key,
              checked: preferredKey == edition.key,
              child: Text(
                trf('{label} · {count} 个文件', {
                  'label': edition.label,
                  'count': edition.documents.length,
                }),
              ),
            ),
        ],
      ),
    );
  }
}
