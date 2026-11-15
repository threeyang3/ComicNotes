import 'remote_file_relocation.dart' show RemoteFileRelocationAction;
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';
import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../settings/app_preferences.dart';
import 'book_metadata.dart';
import 'document_edition_editor.dart';
import 'edition_tags.dart';
import 'library_context_menu.dart';
import 'library_file_locations.dart';
import 'library_resource_link_menu.dart';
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
    this.onEditEditorial,
    this.onReview,
    this.onSendToKindle,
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
  final ValueChanged<LibraryEntry>? onRenameVolume;
  final ValueChanged<LibraryEntry>? onEditEditorial;
  final ValueChanged<LibraryEntry>? onReview, onSendToKindle;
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

  String _title(LibraryEntry entry) =>
      volumeDisplayName(entry, includeSeries: true, includeVolumeTitle: true);

  bool _unavailable(LibraryEntry entry) =>
      fileAvailability(entry) != LibraryFileAvailability.readable;

  String _progress(LibraryEntry entry) =>
      entry.progress != null && entry.document.pageCount > 0
      ? '${(entry.progressFraction * 100).round()}%'
      : entry.isRead
      ? '已读完'
      : '未读';

  String _format(LibraryEntry entry) => switch (entry.document.format) {
    DocumentFormat.folder => '文件夹',
    DocumentFormat.imageSequence => '图像序列',
    DocumentFormat.remotePages => '在线页面',
    final format => format.name.toUpperCase(),
  };

  String _location(LibraryEntry entry) => _unavailable(entry)
      ? '暂不可读'
      : downloaded.contains(entry.document.id)
      ? '已下载'
      : imported.contains(entry.document.id)
      ? '本地导入'
      : switch (entry.replica?.kind) {
          DocumentReplicaKind.remote => '网盘',
          DocumentReplicaKind.local || DocumentReplicaKind.managedLocal => '本机',
          null => '—',
        };

  LibraryTablePreviewData _preview(BuildContext context, LibraryEntry entry) =>
      LibraryTablePreviewData(
        cover: Tooltip(
          message: '查看所属系列',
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
        title: _title(entry),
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
            ('作者', author),
          if (editionLabelsForEntry(entry) case final tags when tags.isNotEmpty)
            ('版本', tags.join(' · ')),
          if (entry.document.pageCount > 0)
            ('页数', '${entry.document.pageCount} 页'),
          ('进度', _progress(entry)),
          ('连载状态', entry.series.publicationStatus.label),
          if (_location(entry) case final location when location != '—')
            ('文件', location),
          if (_unavailable(entry) && entry.originLocations.isNotEmpty)
            ('原始位置', entry.originLocations.first),
        ],
        actions: [
          FilledButton(
            onPressed: () => onRead(entry),
            child: Text(_unavailable(entry) ? '查看文件状态' : '打开阅读'),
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
              child: const Text('文件详情'),
            ),
          TextButton(
            onPressed: () => onDetails(entry),
            child: const Text('查看所属系列'),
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
        title: _title,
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
          LibraryTableColumn(
            column: LibraryListColumn.publicationStatus,
            width: 82,
            value: (entry) => entry.series.publicationStatus.label,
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
            value: (entry) => fileEdition(entry) ?? '—',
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
              '百分比': '${(entry.progressFraction * 100).round()}',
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
        onContextMenu: _showContextMenu,
        preview: (entry) => _preview(context, entry),
        onOpen: onRead,
      );
    }

    Widget item(BuildContext context, int index) {
      final entry = entries[index];
      final editionTags = editionLabelsForEntry(entry);
      final selected = batchSelection?.contains(entry.document.id);
      final subtitle = [
        _progress(entry),
        if (downloaded.contains(entry.document.id)) '已下载',
        if (imported.contains(entry.document.id)) '本地导入',
        if (_unavailable(entry)) '暂不可读',
      ].join(' · ');
      return GestureDetector(
        key: ValueKey(entry.document.id),
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: selected == null
            ? (details) =>
                  _showContextMenu(context, entry, details.globalPosition)
            : null,
        onLongPressStart: selected == null
            ? (details) =>
                  _showContextMenu(context, entry, details.globalPosition)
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
                showStatus: showPublicationStatusOnCovers,
              ),
              selected,
            ),
            title: _title(entry),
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
    child: CNPopupMenuButton<String>(
      tooltip: '单本操作',
      padding: EdgeInsets.zero,
      icon: const Icon(CupertinoIcons.ellipsis, size: 16),
      itemBuilder: (_) => _menuItems(context, entry),
      onSelected: (value) => _selectAction(context, entry, value),
    ),
  );

  Future<void> _showContextMenu(
    BuildContext context,
    LibraryEntry entry,
    Offset point,
  ) async {
    final value = await showLibraryContextMenu(
      context,
      point,
      _menuItems(context, entry),
    );
    if (context.mounted && value != null) _selectAction(context, entry, value);
  }

  List<PopupMenuEntry<String>> _menuItems(
    BuildContext context,
    LibraryEntry entry,
  ) => [
    libraryContextMenuItem(
      value: 'read',
      icon: _unavailable(entry)
          ? CupertinoIcons.info_circle
          : CupertinoIcons.book,
      label: _unavailable(entry) ? '查看文件状态' : '打开阅读',
    ),
    if (onSendToKindle != null && !_unavailable(entry))
      libraryContextMenuItem(
        value: 'sendKindle',
        icon: CupertinoIcons.paperplane,
        label: '发送到 Kindle…',
      ),
    if (onToggleRead != null)
      libraryContextMenuItem(
        value: 'toggleRead',
        icon: CupertinoIcons.check_mark_circled,
        label: entry.isRead ? '标为未读' : '标为已读',
      ),
    if (onToggleWantToRead != null)
      libraryContextMenuItem(
        value: 'wantToRead',
        icon: CupertinoIcons.bookmark,
        label: wantToRead.contains(entry.series.id) ? '移出欲读清单' : '加入欲读清单',
      ),
    libraryContextMenuItem(
      value: 'shelves',
      icon: CupertinoIcons.bookmark,
      label: '加入书架…',
    ),
    libraryContextMenuItem(
      value: 'details',
      icon: CupertinoIcons.square_stack_3d_up,
      label: '查看所属系列',
    ),
    if (openMetadataDocument != null && canShowBookMetadata(entry))
      libraryContextMenuItem(
        value: 'bookMetadata',
        icon: CupertinoIcons.info_circle,
        label: '文件详情…',
      ),
    if (onFolderSettings != null)
      libraryContextMenuItem(
        value: 'folderSettings',
        icon: CupertinoIcons.folder,
        label: '所属文件夹设置…',
      ),
    if (onRemark != null)
      libraryContextMenuItem(
        value: 'remark',
        icon: CupertinoIcons.text_bubble,
        label: '卷册备注…',
      ),
    if (onReview != null)
      libraryContextMenuItem(
        value: 'personalReview',
        icon: CupertinoIcons.star,
        label: '单本评价…',
      ),
    if (onRenameVolume != null)
      libraryContextMenuItem(
        value: 'renameVolume',
        icon: CupertinoIcons.pencil,
        label: '修改卷名…',
      ),
    if (onEditEditorial != null)
      libraryContextMenuItem(
        value: 'editorial',
        icon: CupertinoIcons.doc_text,
        label: '整理章节与资料…',
      ),
    if (onCropCover != null)
      libraryContextMenuItem(
        value: 'cropCover',
        icon: CupertinoIcons.crop,
        label: '裁剪单本封面…',
      ),
    if (onResetCover != null && entry.publication.coverUri != null)
      libraryContextMenuItem(
        value: 'resetCover',
        icon: CupertinoIcons.arrow_counterclockwise,
        label: '恢复原漫画封面',
      ),
    if (remoteRelocationAction?.call(entry) case final relocation?)
      libraryContextMenuItem(
        value: 'relocateRemote',
        icon: CupertinoIcons.link,
        label: relocation.label,
      ),
    const PopupMenuDivider(),
    ...resourceLinkMenuItems(
      uriAction: copyResourceUri,
      markdownAction: copyResourceMarkdown,
      uriLabel: '复制单本首页链接',
    ),
    if ((downloaded.contains(entry.document.id) && onRemoveDownload != null) ||
        (imported.contains(entry.document.id) && onRemoveLocal != null))
      const PopupMenuDivider(),
    if (downloaded.contains(entry.document.id) && onRemoveDownload != null)
      libraryContextMenuItem(
        value: 'removeDownload',
        icon: CupertinoIcons.minus_circle,
        label: '移除下载…',
      ),
    if (imported.contains(entry.document.id) && onRemoveLocal != null)
      libraryContextMenuItem(
        value: 'removeLocal',
        icon: CupertinoIcons.folder_badge_minus,
        label: '删除本地文件…',
      ),
    if (onPermanentlyDelete != null) ...[
      const PopupMenuDivider(),
      libraryContextMenuItem(
        value: 'permanentlyDelete',
        icon: CupertinoIcons.trash,
        label: '永久删除书库记录…',
        foregroundColor: Theme.of(context).colorScheme.error,
      ),
    ],
  ];

  void _selectAction(BuildContext context, LibraryEntry entry, String value) {
    if (value == 'read') onRead(entry);
    if (value == 'sendKindle') onSendToKindle?.call(entry);
    if (value == 'toggleRead') onToggleRead?.call(entry);
    if (value == 'wantToRead') onToggleWantToRead?.call(entry);
    if (value == 'shelves') onShelves(entry);
    if (value == 'details') onDetails(entry);
    if (value == 'folderSettings') onFolderSettings?.call(entry);
    if (value == 'remark') onRemark?.call(entry);
    if (value == 'personalReview') onReview?.call(entry);
    if (value == 'renameVolume') onRenameVolume?.call(entry);
    if (value == 'editorial') onEditEditorial?.call(entry);
    if (value == 'cropCover') onCropCover?.call(entry);
    if (value == 'resetCover') onResetCover?.call(entry);
    if (value == 'relocateRemote') remoteRelocationAction?.call(entry)?.run();
    if (value == 'bookMetadata' && openMetadataDocument != null) {
      showBookMetadata(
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
      );
    }
    if (value == copyResourceUri || value == copyResourceMarkdown) {
      copyDocumentResourceLink(
        context,
        entry,
        markdown: value == copyResourceMarkdown,
      );
    }
    if (value == 'removeDownload') onRemoveDownload?.call(entry);
    if (value == 'removeLocal') onRemoveLocal?.call(entry);
    if (value == 'permanentlyDelete') onPermanentlyDelete?.call(entry);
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
  const message = '仅收藏当前文件。整系列收录的书架会包含所有卷册，请在作品详情中调整整系列归属。';
  if (CNNativeForms.available) {
    final result = await CNNativeForms.show(
      title: '单本加入书架',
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
                    {'value': 'series', 'label': '已由整系列收录'},
                  ]
                : [
                    {'value': 'no', 'label': '不收录'},
                    {'value': 'yes', 'label': '收录此本'},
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
          title: const Text('单本加入书架'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(message),
                  for (final shelf in shelves)
                    CNCheckboxListTile(
                      title: Text(shelf.title),
                      subtitle: inherited.contains(shelf.id)
                          ? const Text('已由整系列收录')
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
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存'),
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
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('书架操作失败，请重试。')));
  }
}
