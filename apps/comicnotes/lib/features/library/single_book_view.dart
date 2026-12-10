import 'remote_file_relocation.dart' show RemoteFileRelocationAction;
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';
import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../settings/app_preferences.dart';
import 'book_metadata.dart';
import 'edition_tags.dart';
import 'library_book_menu.dart';
import 'library_context_menu.dart';
import 'library_file_locations.dart';
import 'library_columns.dart';
import 'library_table.dart';
import 'library_table_filters.dart';
import 'shelf_grid.dart';
import 'volume_display_name.dart';
import 'publication_status.dart';

class SingleBookView extends StatelessWidget {
  const SingleBookView({
    super.key,
    required this.entries,
    this.openMetadataDocument,
    this.loadMetadata,
    this.loadFilePaths,
    this.onRenameVolume,
    this.onEditEdition,
    this.onEditSeries,
    this.onEditFileMetadata,
    this.onEditEditorial,
    this.onReview,
    this.onSendToKindle,
    this.downloadAction,
    this.onRemark,
    this.onFolderSettings,
    required this.listView,
    required this.coverWidth,
    this.visibleColumns,
    this.columnStyles = const {},
    this.columnWidths = const {},
    this.onColumnWidthsChanged,
    this.sortResetKey,
    this.columnOrder = const [],
    this.previewWidth = 0,
    this.onPreviewWidthChanged,
    this.tableKey,
    this.tableFilters = const [],
    this.onFilterColumn,
    this.buildRelatedLinks,
    this.buildLinkCell,
    this.covers,
    required this.onRead,
    required this.onShelves,
    required this.onDetails,
    this.fileAvailability = libraryFileAvailability,
    this.downloaded = const {},
    this.imported = const {},
    this.onRemoveDownload,
    this.onRemoveLocal,
    this.onPermanentlyDelete,
    this.remoteRelocationAction,
    this.wantToRead = const {},
    this.onToggleWantToRead,
    this.onToggleRead,
    this.onCropCover,
    this.onResetCover,
    this.batchSelection,
    this.onToggleBatchItem,
    this.showPublicationStatusOnCovers = true,
  });
  final Future<ComicDocument> Function(DocumentId)? openMetadataDocument;
  final Future<ComicInfo?> Function(DocumentId)? loadMetadata;
  final Future<List<BookFilePath>> Function(LibraryEntry)? loadFilePaths;
  final ValueChanged<LibraryEntry>? onRenameVolume, onEditEdition;
  final ValueChanged<LibraryEntry>? onEditSeries, onEditFileMetadata;
  final ValueChanged<LibraryEntry>? onEditEditorial;
  final ValueChanged<LibraryEntry>? onReview, onSendToKindle;
  final VoidCallback? Function(LibraryEntry)? downloadAction;
  final ValueChanged<LibraryEntry>? onRemark;
  final ValueChanged<LibraryEntry>? onFolderSettings;
  final List<LibraryEntry> entries;
  final bool listView;
  final double coverWidth;
  final Set<String>? visibleColumns;
  final Map<String, LibraryColumnStyle> columnStyles;
  final Map<String, double> columnWidths;
  final ValueChanged<Map<String, double>>? onColumnWidthsChanged;
  final Object? sortResetKey;
  final List<String> columnOrder;
  final double previewWidth;
  final ValueChanged<double>? onPreviewWidthChanged;
  final GlobalKey<LibraryTableState<LibraryEntry>>? tableKey;
  final List<LibraryTableFilter> tableFilters;
  final ValueChanged<LibraryListColumn>? onFilterColumn;
  final Widget? Function(SeriesId)? buildRelatedLinks, buildLinkCell;
  final CoverCache? covers;
  final ValueChanged<LibraryEntry> onRead, onShelves, onDetails;
  final LibraryFileAvailability Function(LibraryEntry) fileAvailability;
  final Set<DocumentId> downloaded, imported;
  final ValueChanged<LibraryEntry>? onRemoveDownload, onRemoveLocal;
  final ValueChanged<LibraryEntry>? onPermanentlyDelete;
  final RemoteFileRelocationAction? Function(LibraryEntry)?
  remoteRelocationAction;
  final Set<SeriesId> wantToRead;
  final ValueChanged<LibraryEntry>? onToggleWantToRead;
  final ValueChanged<LibraryEntry>? onToggleRead;
  final ValueChanged<LibraryEntry>? onCropCover, onResetCover;
  final Set<Object>? batchSelection;
  final ValueChanged<Object>? onToggleBatchItem;
  final bool showPublicationStatusOnCovers;

  bool _unavailable(LibraryEntry entry) =>
      fileAvailability(entry) != LibraryFileAvailability.readable;

  bool get _canEditMetadata =>
      onRenameVolume != null ||
      onEditEdition != null ||
      onEditSeries != null ||
      onEditFileMetadata != null;

  Future<void> _editMetadata(BuildContext context, LibraryEntry entry) =>
      showLibraryActionPanel(
        context,
        title: tr('编辑元数据'),
        commands: [
          if (onRenameVolume case final edit?)
            LibraryMenuCommand(
              LibraryBookAction.rename.label,
              LibraryBookAction.rename.icon,
              () => edit(entry),
            ),
          if (onEditEdition case final edit?)
            LibraryMenuCommand(
              tr('设置文件版本…'),
              LibraryBookAction.edition.icon,
              () => edit(entry),
            ),
          if (onEditFileMetadata case final edit?)
            LibraryMenuCommand(
              tr('编辑文件元数据…'),
              CupertinoIcons.doc_text,
              () => edit(entry),
            ),
          if (onEditSeries case final edit?)
            LibraryMenuCommand(
              tr('编辑系列资料…'),
              CupertinoIcons.square_stack_3d_up,
              () => edit(entry),
            ),
        ],
      );

  String _progress(LibraryEntry entry) {
    if (entry.progress != null && entry.document.pageCount > 0) {
      final percent = (entry.progressFraction * 100).round();
      return entry.document.isReflowableEpub && !entry.isRead
          ? trf('约 {percent}%', {'percent': percent})
          : '$percent%';
    }
    return entry.isRead ? tr('已读完') : tr('未读');
  }

  String _format(LibraryEntry entry) => switch (entry.document.format) {
    DocumentFormat.folder => tr('文件夹'),
    DocumentFormat.imageSequence => tr('图像序列'),
    DocumentFormat.remotePages => tr('在线页面'),
    final format => format.name.toUpperCase(),
  };

  String _location(LibraryEntry entry) => _unavailable(entry)
      ? tr('暂不可读')
      : downloaded.contains(entry.document.id)
      ? tr('已下载')
      : imported.contains(entry.document.id)
      ? tr('本地导入')
      : switch (entry.replica?.kind) {
          DocumentReplicaKind.remote => tr('网盘'),
          DocumentReplicaKind.local ||
          DocumentReplicaKind.managedLocal => tr('本机'),
          null => '—',
        };

  (String, String) _contentCount(LibraryEntry entry) {
    final text = entry.document.isReflowableEpub;
    final unit = text ? tr('节') : tr('页');
    return (text ? tr('内容节数') : tr('页数'), '${entry.document.pageCount} $unit');
  }

  LibraryTablePreviewData _preview(BuildContext context, LibraryEntry entry) =>
      LibraryTablePreviewData(
        cover: Tooltip(
          message: tr('查看所属系列'),
          child: InkWell(
            onTap: () => onDetails(entry),
            child: ComicCover(
              document: entry.document,
              title: entry.series.title,
              seriesCover: entry.publication.coverUri,
              cache: covers,
              cachedOnly: _unavailable(entry),
              centerInFrame: true,
            ),
          ),
        ),
        title: singleBookDisplayName(entry),
        originalTitle: switch (entry.series.originalTitle?.trim()) {
          final title?
              when title.isNotEmpty && title != entry.series.title.trim() =>
            title,
          _ => null,
        },
        description: entry.series.description,
        relatedLinks: buildRelatedLinks?.call(entry.series.id),
        facts: [
          if (entry.series.author case final author? when author.isNotEmpty)
            (tr('作者'), author),
          if (editionLabelsForEntry(entry) case final tags when tags.isNotEmpty)
            (tr('版本'), tags.join(' · ')),
          if (entry.document.pageCount > 0) _contentCount(entry),
          (tr('进度'), _progress(entry)),
          if (entry.hasPublicationStatus)
            (tr('连载状态'), entry.series.publicationStatus.label),
          if (_location(entry) case final location when location != '—')
            (tr('文件'), location),
          if (_unavailable(entry) && entry.originLocations.isNotEmpty)
            (tr('原始位置'), entry.originLocations.first),
        ],
        actions: [
          FilledButton(
            onPressed: () => onRead(entry),
            child: Text(_unavailable(entry) ? tr('查看文件状态') : tr('打开阅读')),
          ),
          if (openMetadataDocument != null && canShowBookMetadata(entry))
            TextButton(
              onPressed: () => showBookMetadata(
                context,
                entry,
                openDocument: openMetadataDocument!,
                onEditEditorial: onEditEditorial == null
                    ? null
                    : () => onEditEditorial!(entry),
                loadMetadata: loadMetadata,
                loadFilePaths: loadFilePaths == null
                    ? null
                    : () => loadFilePaths!(entry),
                covers: covers,
              ),
              child: Text(tr('文件详情')),
            ),
          TextButton(
            onPressed: () => onDetails(entry),
            child: Text(tr('查看所属系列')),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    if (listView) {
      return LibraryTable<LibraryEntry>(
        key: tableKey,
        items: entries,
        itemId: (entry) => entry.document.id,
        batchSelection: batchSelection,
        onToggleBatchItem: onToggleBatchItem,
        title: singleBookDisplayName,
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
          if (entries.any((entry) => entry.hasPublicationStatus))
            LibraryTableColumn(
              column: LibraryListColumn.publicationStatus,
              width: 82,
              value: (entry) => entry.hasPublicationStatus
                  ? entry.series.publicationStatus.label
                  : '—',
            ),
          LibraryTableColumn<LibraryEntry>.links(
            (entry) =>
                buildLinkCell?.call(entry.series.id) ?? const SizedBox.shrink(),
          ),
          LibraryTableColumn(
            column: LibraryListColumn.author,
            width: 106,
            minTableWidth: 620,
            value: (entry) => entry.series.author ?? '—',
          ),
          LibraryTableColumn(
            column: LibraryListColumn.edition,
            width: 112,
            minTableWidth: 460,
            value: (entry) => editionIdentityLabel(entry) ?? '—',
            buildValue: (entry) {
              final tags = editionLabelsForEntry(entry);
              return tags.isEmpty
                  ? null
                  : EditionTags.labels(tags, compact: true);
            },
          ),
          LibraryTableColumn(
            column: LibraryListColumn.format,
            width: 62,
            value: _format,
          ),
          LibraryTableColumn(
            column: LibraryListColumn.progress,
            width: 70,
            value: _progress,
            sortValue: (entry) =>
                entry.progress != null && entry.document.pageCount > 0
                ? entry.progressFraction
                : entry.isRead
                ? 1.0
                : 0.0,
            fields: (entry) => {
              '百分比': '${(entry.progressFraction * 100).round()}', // l10n-ignore
            },
          ),
          LibraryTableColumn(
            column: LibraryListColumn.file,
            width: 78,
            minTableWidth: 340,
            value: _location,
          ),
        ],
        menu: _menu,
        onContextMenu: showBookMenu,
        preview: (entry) => _preview(context, entry),
        onOpen: onRead,
        onEditMetadata: _canEditMetadata
            ? (entry) => _editMetadata(context, entry)
            : null,
      );
    }

    Widget item(BuildContext context, int index) {
      final entry = entries[index];
      final editionTags = editionLabelsForEntry(entry);
      final selected = batchSelection?.contains(entry.document.id);
      final subtitle = [
        _progress(entry),
        if (downloaded.contains(entry.document.id)) tr('已下载'),
        if (imported.contains(entry.document.id)) tr('本地导入'),
        if (_unavailable(entry)) tr('暂不可读'),
      ].join(' · ');
      return GestureDetector(
        key: ValueKey(entry.document.id),
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: selected == null
            ? (details) => showBookMenu(context, entry, details.globalPosition)
            : null,
        onLongPressStart: selected == null
            ? (details) => showBookMenu(context, entry, details.globalPosition)
            : null,
        child: Semantics(
          checked: selected,
          child: CNPosterCard(
            alignMetadata: true,
            cover: shelfSelectionCover(
              publicationStatusCover(
                ComicCover(
                  document: entry.document,
                  title: entry.series.title,
                  seriesCover: entry.publication.coverUri,
                  cache: covers,
                ),
                entry.series.publicationStatus,
                coverEntry: entry,
                showStatus: showPublicationStatusOnCovers,
              ),
              selected,
            ),
            title: singleBookDisplayName(entry),
            subtitle: subtitle,
            metadata: editionTags.isEmpty
                ? null
                : EditionTags.labels(editionTags, compact: true),
            placeholderSeed: entry.document.id.value,
            onTap: selected == null
                ? () => onDetails(entry)
                : () => onToggleBatchItem?.call(entry.document.id),
          ),
        ),
      );
    }

    final indices = {
      for (final (index, entry) in entries.indexed) entry.document.id: index,
    };
    final textScaler = MediaQuery.textScalerOf(context);
    final tagStyle = EditionTag.textStyle(context);
    return ShelfGrid(
      coverWidth: coverWidth,
      metadataMinHeight:
          entries.any((entry) => editionLabelsForEntry(entry).isNotEmpty)
          ? 16 +
                textScaler.scale(tagStyle.fontSize!) * tagStyle.height! +
                textScaler.scale(12) * 1.5
          : 24,
      itemCount: entries.length,
      findChildIndexCallback: (key) =>
          key is ValueKey<DocumentId> ? indices[key.value] : null,
      itemBuilder: item,
    );
  }

  Widget _menu(BuildContext context, LibraryEntry entry) => CNGlass(
    background: false,
    child: CNPopupMenuButton<LibraryMenuCommand>(
      tooltip: tr('单本操作'),
      padding: EdgeInsets.zero,
      icon: const Icon(CupertinoIcons.ellipsis, size: 16),
      itemBuilder: (_) => _menuItems(context, entry),
      onSelected: (command) => command.run?.call(),
    ),
  );

  Future<void> showBookMenu(
    BuildContext context,
    LibraryEntry entry,
    Offset point,
  ) async {
    final command = await showLibraryContextMenu(
      context,
      point,
      _menuItems(context, entry),
    );
    if (context.mounted) command?.run?.call();
  }

  List<PopupMenuEntry<LibraryMenuCommand>> _menuItems(
    BuildContext context,
    LibraryEntry entry,
  ) {
    final relocation = remoteRelocationAction?.call(entry);
    return libraryBookMenuItems(
      context,
      entry,
      actions: {
        (_unavailable(entry)
            ? LibraryBookAction.status
            : LibraryBookAction.read): () =>
            onRead(entry),
        if (onToggleRead case final action?)
          LibraryBookAction.toggleRead: () => action(entry),
        LibraryBookAction.shelf: () => onShelves(entry),
        if (onToggleWantToRead case final action?)
          LibraryBookAction.want: () => action(entry),
        LibraryBookAction.seriesDetails: () => onDetails(entry),
        if (openMetadataDocument != null && canShowBookMetadata(entry))
          LibraryBookAction.details: () => showBookMetadata(
            context,
            entry,
            openDocument: openMetadataDocument!,
            onEditEditorial: onEditEditorial == null
                ? null
                : () => onEditEditorial!(entry),
            loadMetadata: loadMetadata,
            loadFilePaths: loadFilePaths == null
                ? null
                : () => loadFilePaths!(entry),
            covers: covers,
          ),
        if (onSendToKindle != null && !_unavailable(entry))
          LibraryBookAction.kindle: () => onSendToKindle!(entry),
        LibraryBookAction.download: ?downloadAction?.call(entry),
        if (onRenameVolume case final action?)
          LibraryBookAction.rename: () => action(entry),
        if (onCropCover case final action?)
          LibraryBookAction.crop: () => action(entry),
        if (onResetCover != null && entry.publication.coverUri != null)
          LibraryBookAction.resetCover: () => onResetCover!(entry),
        if (onRemark case final action?)
          LibraryBookAction.remark: () => action(entry),
        if (onReview case final action?)
          LibraryBookAction.review: () => action(entry),
        if (onEditEditorial case final action?)
          LibraryBookAction.editorial: () => action(entry),
        LibraryBookAction.location: ?bookFileLocationsAction(
          context,
          entry,
          loadFilePaths: loadFilePaths == null
              ? null
              : () => loadFilePaths!(entry),
        ),
        if (onFolderSettings case final action?)
          LibraryBookAction.folder: () => action(entry),
        if (relocation != null) LibraryBookAction.relocate: relocation.run,
        if (downloaded.contains(entry.document.id) && onRemoveDownload != null)
          LibraryBookAction.removeDownload: () => onRemoveDownload!(entry),
        if (imported.contains(entry.document.id) && onRemoveLocal != null)
          LibraryBookAction.removeLocal: () => onRemoveLocal!(entry),
        if (onPermanentlyDelete case final action?)
          LibraryBookAction.delete: () => action(entry),
      },
      labels: {
        if (entry.isRead) LibraryBookAction.toggleRead: tr('标为未读'),
        if (wantToRead.contains(entry.series.id))
          LibraryBookAction.want: tr('移出欲读清单'),
        if (relocation != null) LibraryBookAction.relocate: relocation.label,
      },
    );
  }
}

Future<void> editBookShelves(
  BuildContext context,
  LibraryCatalog catalog,
  LibraryEntry entry,
) async {
  final shelves = catalog.shelves;
  final selected = {
    for (final shelf in shelves)
      if (catalog.documentsOnShelf(shelf.id).contains(entry.document.id))
        shelf.id,
  };
  final inherited = {
    for (final shelf in shelves)
      if (catalog.seriesOnShelf(shelf.id).any((s) => s.id == entry.series.id) &&
          !catalog.excludedFromShelf(shelf.id).contains(entry.document.id))
        shelf.id,
  };
  final message = tr('仅收藏当前文件。整系列收录的书架会包含所有卷册，请在作品详情中调整整系列归属。');
  if (CNNativeForms.available) {
    final result = await CNNativeForms.show(
      title: tr('单本加入书架'),
      message: message,
      fields: [
        for (final shelf in shelves)
          {
            'id': shelf.id.value,
            'label': shelf.title,
            'value': inherited.contains(shelf.id)
                ? 'series'
                : selected.contains(shelf.id)
                ? 'yes'
                : 'no',
            'options': inherited.contains(shelf.id)
                ? [
                    {'value': 'series', 'label': tr('已由整系列收录')},
                  ]
                : [
                    {'value': 'no', 'label': tr('不收录')},
                    {'value': 'yes', 'label': tr('收录此本')},
                  ],
          },
      ],
    );
    if (result == null || !context.mounted) return;
    selected
      ..clear()
      ..addAll([
        for (final shelf in shelves)
          if (result[shelf.id.value] == 'yes') shelf.id,
      ]);
  } else {
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => CNDialog(
          title: Text(tr('单本加入书架')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(message),
                  for (final shelf in shelves)
                    CNCheckboxListTile(
                      title: Text(shelf.title),
                      subtitle: inherited.contains(shelf.id)
                          ? Text(tr('已由整系列收录'))
                          : null,
                      value:
                          inherited.contains(shelf.id) ||
                          selected.contains(shelf.id),
                      onChanged: inherited.contains(shelf.id)
                          ? null
                          : (value) => refresh(() {
                              if (value == true) {
                                selected.add(shelf.id);
                              } else {
                                selected.remove(shelf.id);
                              }
                            }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('保存')),
            ),
          ],
        ),
      ),
    );
    if (save != true || !context.mounted) return;
  }
  try {
    catalog.setDocumentShelves(entry.document.id, selected);
  } catch (_) {
    cnShowNotice(
      context,
      CNNotice(title: tr('书架操作失败，请重试。'), kind: CNNoticeKind.error),
      replaceCurrent: true,
    );
  }
}
