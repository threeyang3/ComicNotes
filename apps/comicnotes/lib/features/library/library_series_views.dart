import 'publication_status.dart';
import 'publication_section.dart';
import 'library_context_menu.dart';
import 'library_resource_link_menu.dart';
import 'edition_tags.dart';
import 'series_volume_count.dart';
import 'shelf_grid.dart';
import 'series_cover.dart';
import 'series_resume_resolver.dart';
import 'library_columns.dart';
import 'library_table.dart';
import 'library_table_filters.dart';
import '../settings/app_preferences.dart';
import 'volume_display_name.dart';
import 'dart:async';
import '../covers/cover_cache.dart';
import '../covers/comic_cover.dart';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'series_volume_layout.dart';

({String volume, String position, LibraryEntry? editionEntry})?
_latestSeriesReading(SeriesSummary summary, [SeriesSummary? selected]) {
  final reading = selected ?? primarySeriesReadingScope(summary);
  final entry = reading.lastRead;
  final progress = entry?.progress;
  if (entry == null || progress == null) return null;
  final volume = volumeDisplayName(entry, includeVolumeTitle: true);
  final hasOtherEdition = (selected == null ? reading : summary).documents.any(
    (candidate) =>
        candidate.publication.id == entry.publication.id &&
        candidate.document.id != entry.document.id,
  );
  return (
    volume: volume != summary.series.title
        ? volume
        : reading.publicationCount == 1
        ? tr('单本')
        : tr('未分卷'),
    position: entry.document.pageCount > 0
        ? '${(entry.progressFraction * 100).round()}%'
        : trf('第 {page} 页', {'page': progress.pageIndex + 1}),
    editionEntry: hasOtherEdition ? entry : null,
  );
}

class LibrarySeriesGrid extends StatelessWidget {
  const LibrarySeriesGrid({
    super.key,
    required this.showPublicationStatusOnCovers,
    required this.wantToRead,
    required this.onToggleWantToRead,
    required this.series,
    required this.volumeCountMode,
    required this.coverWidth,
    required this.onRead,
    required this.onOpen,
    this.artbooks = false,
    this.selectedReadingScope,
    this.batchSelection,
    this.onToggleBatchItem,
    this.covers,
  });
  final CoverCache? covers;
  final bool showPublicationStatusOnCovers;
  final bool artbooks;
  final double coverWidth;
  final ValueChanged<SeriesSummary> onRead;

  final Set<SeriesId> wantToRead;
  final ValueChanged<SeriesSummary> onToggleWantToRead;
  final List<SeriesSummary> series;
  final SeriesSummary? Function(SeriesSummary)? selectedReadingScope;
  final SeriesVolumeCountMode volumeCountMode;
  final ValueChanged<SeriesSummary> onOpen;
  final Set<Object>? batchSelection;
  final ValueChanged<Object>? onToggleBatchItem;

  @override
  Widget build(BuildContext context) {
    final revealTitleOnCover = switch (Theme.of(context).platform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
    final indices = {
      for (final (index, summary) in series.indexed)
        summary.series.id.value: index,
    };
    final hasEditionTags = series.any(
      (summary) =>
          _latestSeriesReading(
            summary,
            selectedReadingScope?.call(summary),
          )?.editionEntry !=
          null,
    );
    return ShelfGrid(
      coverWidth: coverWidth,
      reserveTitle: !revealTitleOnCover,
      metadataMinHeight:
          MediaQuery.textScalerOf(context).scale(12) * 3 +
          CNSpace.xs +
          CNSpace.xxs +
          3 +
          (hasEditionTags ? volumeGalleryTagHeight(context) : 0),
      itemCount: series.length,
      findChildIndexCallback: (key) =>
          key is ValueKey<String> ? indices[key.value] : null,
      itemBuilder: (context, index) => _PublicationTile(
        showPublicationStatusOnCovers: showPublicationStatusOnCovers,
        key: ValueKey(series[index].series.id.value),
        summary: series[index],
        selectedReading: selectedReadingScope?.call(series[index]),
        artbooks: artbooks,
        volumeCountMode: volumeCountMode,
        revealTitleOnCover: revealTitleOnCover,
        wantToRead: wantToRead.contains(series[index].series.id),
        onToggleWantToRead: () => onToggleWantToRead(series[index]),
        covers: covers,
        onOpen: () => onOpen(series[index]),
        onRead: () => onRead(series[index]),
        batchSelected: batchSelection?.contains(series[index].series.id),
        onToggleBatch: () => onToggleBatchItem?.call(series[index].series.id),
      ),
    );
  }
}

class _PublicationTile extends StatelessWidget {
  const _PublicationTile({
    super.key,
    required this.showPublicationStatusOnCovers,
    required this.wantToRead,
    required this.onToggleWantToRead,
    required this.summary,
    this.selectedReading,
    required this.volumeCountMode,
    required this.revealTitleOnCover,
    required this.onOpen,
    required this.onRead,
    required this.artbooks,
    this.batchSelected,
    this.onToggleBatch,
    this.covers,
  });
  final CoverCache? covers;
  final bool showPublicationStatusOnCovers;
  final bool artbooks;

  final bool wantToRead;
  final VoidCallback onToggleWantToRead;
  final SeriesSummary summary;
  final SeriesSummary? selectedReading;
  final SeriesVolumeCountMode volumeCountMode;
  final bool revealTitleOnCover;
  final VoidCallback onOpen;
  final VoidCallback onRead;
  final bool? batchSelected;
  final VoidCallback? onToggleBatch;

  @override
  Widget build(BuildContext context) {
    final primary = seriesCoverEntry(summary);
    final title = artbooks && summary.publicationCount == 1
        ? primary.publication.title
        : summary.series.title;
    final recent = _latestSeriesReading(summary, selectedReading);
    final recentEdition = recent?.editionEntry;
    final seriesProgress =
        (selectedReading ?? primarySeriesReadingScope(summary)).progress;
    final seriesPercent = '${(seriesProgress * 100).round()}%';
    final count = seriesVolumeCount(summary, volumeCountMode);
    final countLabel = seriesCollectionCountLabel(summary, volumeCountMode);
    final volumeCount = trf('共 {count}', {'count': countLabel});
    final progressLabel = recent == null
        ? (seriesProgress == 0
              ? tr('系列未读')
              : trf('系列 {percent}', {'percent': seriesPercent}))
        : count == 1 && recent.position == seriesPercent
        ? trf('系列 · {count}', {'count': countLabel})
        : trf('系列 {percent} · {count}', {
            'percent': seriesPercent,
            'count': countLabel,
          });
    void showMenuAt(Offset point) => _showSeriesMenu(
      context,
      point,
      selectedReading ?? summary,
      onOpen,
      onRead,
      wantToRead,
      onToggleWantToRead,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: batchSelected == null
          ? (details) => showMenuAt(details.globalPosition)
          : null,
      onLongPressStart: batchSelected == null
          ? (details) => showMenuAt(details.globalPosition)
          : null,
      child: Semantics(
        checked: batchSelected,
        child: CNPosterCard(
          alignMetadata: true,
          revealTitleOnCover: revealTitleOnCover,
          cover: shelfSelectionCover(
            publicationStatusCover(
              ComicCover(
                document: primary.document,
                title: title,
                seriesCover: artbooks
                    ? primary.publication.coverUri
                    : seriesArtworkUri(summary),
                applyFolderCover: summary.series.coverUri == null,
                cache: covers,
                centerLandscapeInFrame: true,
              ),
              summary.series.publicationStatus,
              coverEntry: primary,
              showStatus: showPublicationStatusOnCovers && !artbooks,
            ),
            batchSelected,
          ),
          title: title,
          subtitle: artbooks && title != summary.series.title
              ? summary.series.title
              : recent?.volume ?? volumeCount,
          metadata: recentEdition == null
              ? null
              : EditionTags.fromEntry(recentEdition, compact: true),
          trailing: recent == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: CNSpace.xxs),
                  child: Text(
                    recent.position,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: CNPalette.of(context).textSecondary,
                    ),
                  ),
                ),
          progress: seriesProgress,
          progressLabel: progressLabel,
          progressSemanticLabel: tr('系列进度'),
          placeholderSeed: summary.series.id.value,
          semanticLabel: [
            summary.series.title,
            if (title != summary.series.title) title,
            volumeCount,
            if (recent != null)
              trf('最近读到 {detail}', {
                'detail': [
                  recent.volume,
                  recent.position,
                  if (recent.editionEntry case final entry?)
                    ...editionLabelsForEntry(
                      entry,
                    ).map(editionTagAccessibleLabel),
                ].join(tr('，')),
              }),
          ].join(tr('，')),
          onTap: batchSelected == null ? onOpen : onToggleBatch,
        ),
      ),
    );
  }
}

Future<void> _showSeriesMenu(
  BuildContext context,
  Offset point,
  SeriesSummary summary,
  VoidCallback onOpen,
  VoidCallback onRead,
  bool wantToRead,
  VoidCallback onToggleWantToRead,
) async {
  final command = await showLibraryContextMenu(
    context,
    point,
    seriesOverviewMenuItems(
      context,
      series: summary.series,
      resume:
          resolveSeriesResume(
            primarySeriesReadingScope(summary),
          )?.canContinue ==
          true,
      wantToRead: wantToRead,
      onRead: onRead,
      onDetails: onOpen,
      onToggleWantToRead: onToggleWantToRead,
    ),
  );
  if (context.mounted) command?.run?.call();
}

class LibrarySeriesList extends StatelessWidget {
  const LibrarySeriesList({
    super.key,
    required this.wantToRead,
    required this.onToggleWantToRead,
    required this.series,
    required this.volumeCountMode,
    required this.availableLocal,
    required this.tagsBySeries,
    required this.visibleColumns,
    required this.columnStyles,
    required this.columnWidths,
    required this.onColumnWidthsChanged,
    required this.sortResetKey,
    required this.columnOrder,
    required this.previewWidth,
    required this.onPreviewWidthChanged,
    required this.tableKey,
    required this.tableFilters,
    required this.onFilterColumn,
    this.buildRelatedLinks,
    this.buildLinkCell,
    required this.onOpen,
    required this.onEditMetadata,
    required this.onRead,
    this.artbooks = false,
    this.selectedReadingScope,
    this.batchSelection,
    this.onToggleBatchItem,
    this.covers,
  });
  final Set<SeriesId> wantToRead;
  final ValueChanged<SeriesSummary> onToggleWantToRead;
  final List<SeriesSummary> series;
  final SeriesSummary? Function(SeriesSummary)? selectedReadingScope;
  final SeriesVolumeCountMode volumeCountMode;
  final Set<DocumentId> availableLocal;
  final Map<String, Set<String>> tagsBySeries;
  final Set<String>? visibleColumns;
  final Map<String, LibraryColumnStyle> columnStyles;
  final Map<String, double> columnWidths;
  final ValueChanged<Map<String, double>> onColumnWidthsChanged;
  final Object sortResetKey;
  final List<String> columnOrder;
  final double previewWidth;
  final ValueChanged<double> onPreviewWidthChanged;
  final GlobalKey<LibraryTableState<SeriesSummary>> tableKey;
  final List<LibraryTableFilter> tableFilters;
  final ValueChanged<LibraryListColumn> onFilterColumn;
  final Widget? Function(SeriesId)? buildRelatedLinks, buildLinkCell;
  final CoverCache? covers;
  final ValueChanged<SeriesSummary> onOpen;
  final ValueChanged<SeriesSummary> onEditMetadata;
  final ValueChanged<SeriesSummary> onRead;
  final bool artbooks;
  final Set<Object>? batchSelection;
  final ValueChanged<Object>? onToggleBatchItem;
  SeriesSummary _reading(SeriesSummary summary) =>
      selectedReadingScope?.call(summary) ?? primarySeriesReadingScope(summary);

  String _progress(SeriesSummary summary) {
    final reading = _reading(summary);
    if (reading.publications.isEmpty ||
        reading.unreadCount == reading.publicationCount) {
      return tr('未读');
    }
    if (reading.publications.every((entry) => entry.isRead)) {
      return tr('已读完');
    }
    return '${(reading.progress * 100).round()}%';
  }

  String? _recentPosition(SeriesSummary summary) {
    final recent = _latestSeriesReading(
      summary,
      selectedReadingScope?.call(summary),
    );
    return recent == null
        ? null
        : [
            recent.volume,
            recent.position,
            if (recent.editionEntry case final entry?)
              ?editionDisplayLabel(entry),
          ].join(' · ');
  }

  String _local(SeriesSummary summary) =>
      '${_localCount(summary)} / ${summary.documentCount}';

  int _localCount(SeriesSummary summary) => summary.documents
      .where((entry) => availableLocal.contains(entry.document.id))
      .length;

  String _tags(SeriesSummary summary) =>
      (tagsBySeries[summary.series.id.value] ?? const <String>{}).join('、');

  int _volumeCount(SeriesSummary summary) => artbooks
      ? summary.publicationCount
      : seriesVolumeCount(summary, volumeCountMode);

  @override
  Widget build(BuildContext context) => LibraryTable<SeriesSummary>(
    key: tableKey,
    items: series,
    itemId: (summary) => summary.series.id,
    batchSelection: batchSelection,
    onToggleBatchItem: onToggleBatchItem,
    titleLabel: tr('作品'),
    title: (summary) => summary.series.title,
    visibleColumns: visibleColumns,
    columnStyles: columnStyles,
    columnWidths: columnWidths,
    onColumnWidthsChanged: onColumnWidthsChanged,
    sortResetKey: sortResetKey,
    columnOrder: columnOrder,
    previewWidth: previewWidth,
    onPreviewWidthChanged: onPreviewWidthChanged,
    filters: tableFilters,
    onFilterColumn: onFilterColumn,
    columns: [
      if (!artbooks && series.any((summary) => summary.hasPublicationStatus))
        LibraryTableColumn(
          column: LibraryListColumn.publicationStatus,
          width: 82,
          value: (summary) => summary.hasPublicationStatus
              ? summary.series.publicationStatus.label
              : '—',
        ),
      LibraryTableColumn<SeriesSummary>.links(
        (summary) =>
            buildLinkCell?.call(summary.series.id) ?? const SizedBox.shrink(),
      ),
      LibraryTableColumn(
        column: LibraryListColumn.author,
        width: 108,
        minTableWidth: 530,
        value: (summary) => summary.series.author ?? '—',
      ),
      LibraryTableColumn(
        column: LibraryListColumn.volumes,
        label: artbooks ? tr('册数') : null,
        width: 64,
        minTableWidth: 366,
        value: (summary) => '${_volumeCount(summary)}',
        sortValue: _volumeCount,
      ),
      LibraryTableColumn(
        column: LibraryListColumn.recentPosition,
        width: 108,
        minTableWidth: 278,
        value: (summary) => _recentPosition(summary) ?? '—',
        sortValue: _recentPosition,
        buildValue: (summary) {
          final recent = _latestSeriesReading(
            summary,
            selectedReadingScope?.call(summary),
          );
          final entry = recent?.editionEntry;
          if (entry == null) return null;
          final tags = editionLabelsForEntry(entry);
          if (tags.isEmpty) return null;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Tooltip(
                  message: '${recent!.volume} · ${recent.position}',
                  child: Text(
                    '${recent.volume} · ${recent.position}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ),
              const SizedBox(width: 3),
              Flexible(child: EditionTags.labels(tags, compact: true)),
            ],
          );
        },
      ),
      LibraryTableColumn(
        column: LibraryListColumn.progress,
        label: LibraryListColumn.progress.seriesLabel,
        width: 76,
        minTableWidth: 346,
        value: _progress,
        sortValue: (summary) => _reading(summary).progress,
        fields: (summary) => {
          '百分比': '${(_reading(summary).progress * 100).round()}', // l10n-ignore
        },
      ),
      LibraryTableColumn(
        column: LibraryListColumn.localFiles,
        width: 76,
        minTableWidth: 604,
        value: _local,
        sortValue: _localCount,
        fields: (summary) => {
          '本机数': '${_localCount(summary)}', // l10n-ignore
          '总数': '${summary.documentCount}', // l10n-ignore
        },
      ),
      LibraryTableColumn(
        column: LibraryListColumn.tags,
        width: 120,
        minTableWidth: 724,
        value: (summary) => _tags(summary).isEmpty ? '—' : _tags(summary),
      ),
    ],
    onOpen: onOpen,
    onEditMetadata: onEditMetadata,
    onContextMenu: (context, summary, point) => _showSeriesMenu(
      context,
      point,
      _reading(summary),
      () => onOpen(summary),
      () => onRead(summary),
      wantToRead.contains(summary.series.id),
      () => onToggleWantToRead(summary),
    ),
    menu: (context, summary) => CNPopupMenuButton<LibraryMenuCommand>(
      tooltip: tr('更多操作'),
      padding: EdgeInsets.zero,
      icon: const Icon(CupertinoIcons.ellipsis, size: 16),
      itemBuilder: (_) => seriesOverviewMenuItems(
        context,
        series: summary.series,
        resume: resolveSeriesResume(_reading(summary))?.canContinue == true,
        wantToRead: wantToRead.contains(summary.series.id),
        onRead: () => onRead(summary),
        onDetails: () => onOpen(summary),
        onToggleWantToRead: () => onToggleWantToRead(summary),
      ),
      onSelected: (command) => command.run?.call(),
    ),
    preview: (summary) {
      final info = summary.series;
      final original = info.originalTitle?.trim() ?? '';
      final tags = _tags(summary);
      return LibraryTablePreviewData(
        cover: ComicCover(
          document: seriesCoverEntry(summary).document,
          title: info.title,
          seriesCover: seriesArtworkUri(summary),
          applyFolderCover: summary.series.coverUri == null,
          cache: covers,
          centerInFrame: true,
        ),
        title: info.title,
        originalTitle: original.isNotEmpty && original != info.title.trim()
            ? original
            : null,
        description: info.description,
        relatedLinks: buildRelatedLinks?.call(info.id),
        facts: [
          if (info.author case final author? when author.isNotEmpty)
            (tr('作者'), author),
          (
            artbooks ? tr('册数') : tr('馆藏'),
            seriesCollectionCountLabel(summary, volumeCountMode),
          ),
          if (!artbooks && summary.hasPublicationStatus)
            (tr('连载状态'), info.publicationStatus.label),
          if (_latestSeriesReading(summary, selectedReadingScope?.call(summary))
              case final recent?) ...[
            (tr('最近读到'), '${recent.volume} · ${recent.position}'),
            if (recent.editionEntry case final entry?)
              if (editionLabelsForEntry(entry) case final tags
                  when tags.isNotEmpty)
                (tr('版本'), tags.join(' · ')),
          ],
          (LibraryListColumn.progress.seriesLabel, _progress(summary)),
          (tr('本机文件'), _local(summary)),
          if (tags.isNotEmpty) (tr('题材'), tags),
        ],
        actions: [
          TextButton(onPressed: () => onOpen(summary), child: Text(tr('作品详情'))),
          TextButton(onPressed: () => onRead(summary), child: Text(tr('阅读'))),
        ],
      );
    },
  );
}
