import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';
import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import 'document_edition_editor.dart';
import 'library_file_locations.dart';
import 'library_resource_link_menu.dart';
import 'shelf_grid.dart';
import 'volume_display_name.dart';

class SingleBookView extends StatelessWidget {
  const SingleBookView({
    super.key,
    required this.entries,
    required this.listView,
    required this.coverWidth,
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
    this.wantToRead = const {},
    this.onToggleWantToRead,
  });
  final List<LibraryEntry> entries;
  final bool listView;
  final double coverWidth;
  final CoverCache? covers;
  final ValueChanged<LibraryEntry> onRead, onShelves, onDetails;
  final LibraryFileAvailability Function(LibraryEntry) fileAvailability;
  final Set<DocumentId> downloaded, imported;
  final ValueChanged<LibraryEntry>? onRemoveDownload, onRemoveLocal;
  final ValueChanged<LibraryEntry>? onPermanentlyDelete;
  final Set<SeriesId> wantToRead;
  final ValueChanged<LibraryEntry>? onToggleWantToRead;

  @override
  Widget build(BuildContext context) {
    Widget item(BuildContext context, int index) {
      final entry = entries[index];
      final edition = fileEdition(entry);
      final title = volumeDisplayName(entry, includeSeries: true);
      final unavailable =
          fileAvailability(entry) != LibraryFileAvailability.readable;
      final status = entry.progress == null
          ? '未读'
          : entry.progress!.completed
          ? '已读完'
          : '已读 ${(entry.progressFraction * 100).round()}%';
      final subtitle = [
        ?edition,
        entry.document.format.name.toUpperCase(),
        status,
        if (downloaded.contains(entry.document.id)) '已下载',
        if (imported.contains(entry.document.id)) '本地导入',
        if (unavailable) '暂不可读',
      ].join(' · ');
      final cover = ComicCover(
        document: entry.document,
        title: entry.series.title,
        cache: covers,
      );
      final menu = CNGlass(
        background: false,
        child: PopupMenuButton<String>(
          tooltip: '单本操作',
          padding: EdgeInsets.zero,
          icon: const Icon(CupertinoIcons.ellipsis, size: 16),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'read',
              child: Text(unavailable ? '查看文件状态' : '打开阅读'),
            ),
            if (onToggleWantToRead != null)
              PopupMenuItem(
                value: 'wantToRead',
                child: Text(
                  wantToRead.contains(entry.series.id) ? '移出欲读清单' : '加入欲读清单',
                ),
              ),
            const PopupMenuItem(value: 'shelves', child: Text('加入书架…')),
            const PopupMenuItem(value: 'details', child: Text('查看所属系列')),
            const PopupMenuDivider(),
            ...resourceLinkMenuItems(
              uriAction: copyResourceUri,
              markdownAction: copyResourceMarkdown,
              uriLabel: '复制单本首页链接',
            ),
            if ((downloaded.contains(entry.document.id) &&
                    onRemoveDownload != null) ||
                (imported.contains(entry.document.id) && onRemoveLocal != null))
              const PopupMenuDivider(),
            if (downloaded.contains(entry.document.id) &&
                onRemoveDownload != null)
              const PopupMenuItem(
                value: 'removeDownload',
                child: Text('移除下载…'),
              ),
            if (imported.contains(entry.document.id) && onRemoveLocal != null)
              const PopupMenuItem(value: 'removeLocal', child: Text('删除本地文件…')),
            if (onPermanentlyDelete != null) ...[
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'permanentlyDelete',
                child: Text(
                  '永久删除书库记录…',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ],
          onSelected: (value) {
            if (value == 'read') onRead(entry);
            if (value == 'wantToRead') onToggleWantToRead?.call(entry);
            if (value == 'shelves') onShelves(entry);
            if (value == 'details') onDetails(entry);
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
          },
        ),
      );
      if (listView) {
        return ListTile(
          key: ValueKey(entry.document.id),
          leading: SizedBox(width: 40, height: 60, child: cover),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            unavailable && entry.originLocations.isNotEmpty
                ? '$subtitle\n${entry.originLocations.first}'
                : subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: menu,
          onTap: () => onRead(entry),
        );
      }
      return CNPosterCard(
        key: ValueKey(entry.document.id),
        alignMetadata: true,
        cover: cover,
        title: title,
        subtitle: subtitle,
        placeholderSeed: entry.document.id.value,
        trailing: SizedBox(
          width: CNNativeGlass.available ? 34 : 24,
          height: CNNativeGlass.available ? 34 : 24,
          child: menu,
        ),
        onTap: () => onRead(entry),
      );
    }

    return listView
        ? ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            itemCount: entries.length,
            itemBuilder: item,
            separatorBuilder: (_, _) => const Divider(height: 1),
          )
        : ShelfGrid(
            metadataMinHeight: CNNativeGlass.available ? 34 : 24,
            coverWidth: coverWidth,
            itemCount: entries.length,
            itemBuilder: item,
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
                    CheckboxListTile(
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
