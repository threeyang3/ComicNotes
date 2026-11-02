import 'package:comicnotes_design/comicnotes_design.dart';
import 'note_attachments.dart';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'note_export_service.dart';
import 'note_editor.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

class NoteGalleryItem {
  const NoteGalleryItem(this.entry, this.note);
  final LibraryEntry entry;
  final Annotation note;
  String get source => '${entry.series.title} · ${entry.publication.title}';
}

List<NoteGalleryItem> galleryNotes(
  LibraryCatalog catalog,
  AnnotationStore store,
  String query,
) {
  final result = <NoteGalleryItem>[];
  final seen = <AnnotationId>{};
  final needle = query.trim().toLowerCase();
  for (final entry in catalog.entries) {
    for (final note in store.forDocument(entry.document.id)) {
      final item = NoteGalleryItem(entry, note);
      if (seen.add(note.id) &&
          '${item.source} ${note.body} ${note.tags.join(' ')}'
              .toLowerCase()
              .contains(needle)) {
        result.add(item);
      }
    }
  }
  result.sort((a, b) => b.note.updatedAt.compareTo(a.note.updatedAt));
  return result;
}

int notePageIndex(ComicDocument document, Annotation note) {
  final stable = document.documentPages.indexWhere((p) => p.id == note.pageId);
  if (stable >= 0) return stable;
  final legacy = note.pageIndex;
  if (legacy != null &&
      legacy >= 0 &&
      legacy < document.pageCount &&
      note.pageId.value == 'legacy-$legacy') {
    return legacy;
  }
  throw StateError('笔记对应页面已不可用');
}

/// Serial, bounded thumbnail work. Only visible cards request source pages.
class NoteThumbnails {
  NoteThumbnails(this.openDocument, {this.attachments});
  final NoteAttachments? attachments;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final _cache = <String, Future<Uint8List?>>{};
  Future<void> _queue = Future.value();
  bool _closed = false;
  Future<Uint8List?> load(NoteGalleryItem item) {
    final key =
        '${item.note.id.value}:${item.note.updatedAt.microsecondsSinceEpoch}:${item.entry.document.fingerprint}';
    return _cache.putIfAbsent(key, () {
      if (_cache.length >= 60) _cache.remove(_cache.keys.first);
      final task = _queue.then((_) => _render(item));
      _queue = task.then<void>((_) {});
      return task;
    });
  }

  Future<Uint8List?> _render(NoteGalleryItem item) async {
    if (_closed) return null;
    ComicDocument? document;
    try {
      final saved = await attachments?.read(item.note);
      if (saved != null) return saved.bytes;
      document = await openDocument(item.note.documentId);
      if (_closed) return null;
      final bytes = await document.readPage(notePageIndex(document, item.note));
      if (attachments != null) {
        final saved = await attachments!.save(
          item.note,
          ResolvedAnnotationImage(
            bytes: bytes,
            quality: item.entry.document.format == DocumentFormat.pdf
                ? AnnotationImageQuality.displayCache
                : AnnotationImageQuality.original,
            provenance: {
              'seriesTitle': item.entry.series.title,
              'publicationTitle': item.entry.publication.title,
              'fingerprint': document.fingerprint,
              'pageIndex': notePageIndex(document, item.note),
            },
          ),
        );
        return saved.bytes;
      }
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 900,
        allowUpscaling: false,
      );
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        try {
          final region = item.note.region;
          final source = region == null
              ? Rect.fromLTWH(
                  0,
                  0,
                  image.width.toDouble(),
                  image.height.toDouble(),
                )
              : Rect.fromLTRB(
                  region.left * image.width,
                  region.top * image.height,
                  region.right * image.width,
                  region.bottom * image.height,
                );
          final height = (400 * source.height / source.width).round().clamp(
            1,
            800,
          );
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          canvas.drawImageRect(
            image,
            source,
            Rect.fromLTWH(0, 0, 400, height.toDouble()),
            Paint()..filterQuality = FilterQuality.medium,
          );
          final picture = recorder.endRecording();
          try {
            final thumbnail = await picture.toImage(400, height);
            try {
              final data = await thumbnail.toByteData(
                format: ui.ImageByteFormat.png,
              );
              return _closed ? null : data?.buffer.asUint8List();
            } finally {
              thumbnail.dispose();
            }
          } finally {
            picture.dispose();
          }
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return null;
    } finally {
      try {
        await document?.close();
      } catch (_) {}
    }
  }

  void dispose() {
    _closed = true;
    _cache.clear();
  }
}

class NotesGallery extends StatefulWidget {
  const NotesGallery({
    super.key,
    required this.catalog,
    required this.store,
    required this.openDocument,
    required this.onRead,
    this.attachments,
  });
  final NoteAttachments? attachments;
  final LibraryCatalog catalog;
  final AnnotationStore store;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final Future<void> Function(LibraryEntry, Annotation) onRead;
  @override
  State<NotesGallery> createState() => _NotesGalleryState();
}

class _NotesGalleryState extends State<NotesGallery> {
  late final _thumbnails = NoteThumbnails(
    widget.openDocument,
    attachments: widget.attachments,
  );
  String _query = '';
  bool _exporting = false, _cancelExport = false;
  @override
  void dispose() {
    _thumbnails.dispose();
    super.dispose();
  }

  Future<String?> _nativePreview(NoteGalleryItem item) async {
    final image = await _thumbnails.load(item);
    if (!mounted) return null;
    late CNNativePanel panel;
    panel = CNNativePanel(
      title: item.entry.series.title,
      items: [
        {'label': _caption(item)},
        if (image != null)
          {'type': 'image', 'label': '笔记选区', 'bytes': image}
        else
          {'label': '暂时无法读取笔记图片，文字和出处仍保留。'},
        {'type': 'heading', 'label': noteTitle(item.note)},
        if (item.note.tags.isNotEmpty) {'label': item.note.tags.join('、')},
        {'type': 'button', 'id': 'read', 'label': '回到漫画'},
        {'type': 'button', 'id': 'edit', 'label': '编辑笔记'},
        {
          'type': 'button',
          'id': 'delete',
          'label': '删除笔记',
          'destructive': true,
        },
      ],
      onAction: (id, _) => panel.close(id),
    );
    return panel.show();
  }

  Future<void> _show(NoteGalleryItem item) async {
    String? action;
    if (CNNativeForms.available) {
      action = await _nativePreview(item);
    } else {
      action = await showDialog<String>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(item.entry.series.title),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 240,
                    width: double.infinity,
                    child: _preview(item),
                  ),
                  const SizedBox(height: 20),
                  SelectableText(
                    noteTitle(item.note),
                    style: const TextStyle(fontSize: 15, height: 1.6),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _caption(item),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'edit'),
              child: const Text('编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'delete'),
              child: const Text('删除'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'close'),
              child: const Text('关闭'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'read'),
              child: const Text('回到漫画'),
            ),
          ],
        ),
      );
    }
    if (!mounted) return;
    if (action == 'edit') {
      final edited = await editNote(context, item.note);
      if (edited != null && mounted) {
        await NoteService(widget.store).save(edited);
        setState(() {});
      }
    } else if (action == 'delete') {
      final confirmed = await cnConfirm(
        context,
        title: '删除这则笔记？',
        message: '不会删除漫画或阅读进度。',
        confirm: '删除笔记',
        destructive: true,
      );
      if (confirmed == true && mounted) {
        NoteService(widget.store).delete(item.note);
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('已删除笔记'),
            action: SnackBarAction(
              label: '撤销',
              onPressed: () {
                NoteService(widget.store).restore(item.note);
                if (mounted) setState(() {});
              },
            ),
          ),
        );
      }
    } else if (action == 'read') {
      await widget.onRead(item.entry, item.note);
      if (mounted) setState(() {});
    }
  }

  Future<void> _export(List<NoteGalleryItem> items) async {
    final destination = await getDirectoryPath(confirmButtonText: '导出到此文件夹');
    if (destination == null || !mounted) return;
    setState(() {
      _exporting = true;
      _cancelExport = false;
    });
    try {
      final result =
          await AnnotationExportService(
            resolveImage: (note) async {
              final saved = await widget.attachments?.read(note);
              if (saved != null) return saved;
              final document = await widget.openDocument(note.documentId);
              try {
                final page = notePageIndex(document, note);
                final resolved = ResolvedAnnotationImage(
                  bytes: await document.readPage(page),
                  quality:
                      items.any(
                        (item) =>
                            item.note.documentId == note.documentId &&
                            item.entry.document.format == DocumentFormat.pdf,
                      )
                      ? AnnotationImageQuality.displayCache
                      : AnnotationImageQuality.original,
                  warning:
                      items.any(
                        (item) =>
                            item.note.documentId == note.documentId &&
                            item.entry.document.format == DocumentFormat.pdf,
                      )
                      ? '图片来自 PDF 页面渲染'
                      : null,
                  provenance: {
                    'documentId': document.id.value,
                    'pageId': note.pageId.value,
                    'pageIndex': page,
                    'fingerprint': document.fingerprint,
                  },
                );
                return widget.attachments == null
                    ? resolved
                    : await widget.attachments!.save(note, resolved);
              } finally {
                await document.close();
              }
            },
          ).export(
            destination: destination,
            title: '漫笺笔记',
            annotations: items.map((i) => i.note).toList(),
            sourceTitles: {
              for (final i in items) i.note.documentId.value: i.source,
            },
            isCancelled: () => !mounted || _cancelExport,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: SelectableText(
              '已导出 ${result.annotationCount} 则笔记\n${result.directory}',
            ),
            duration: const Duration(seconds: 12),
          ),
        );
      }
    } on AnnotationExportCancelled {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已取消导出')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('导出未完成。请确认来源可读取及目标文件夹可写，然后重试。')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _caption(NoteGalleryItem item) =>
      '${item.entry.publication.title}${item.note.pageIndex == null ? '' : ' · 第 ${item.note.pageIndex! + 1} 页'}';
  Widget _preview(NoteGalleryItem item) => FutureBuilder<Uint8List?>(
    future: _thumbnails.load(item),
    builder: (context, snapshot) {
      if (snapshot.data != null) {
        return Image.memory(
          snapshot.data!,
          fit: BoxFit.contain,
          cacheWidth: 800,
        );
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.notes_rounded,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              size: 30,
            ),
            const SizedBox(height: 8),
            Text(
              snapshot.connectionState == ConnectionState.done
                  ? '预览暂不可用'
                  : '正在加载摘录',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    },
  );
  @override
  Widget build(BuildContext context) {
    final items = galleryNotes(widget.catalog, widget.store, _query);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 28, 28, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '笔记图库',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _exporting || items.isEmpty
                    ? null
                    : () => _export(List.of(items)),
                icon: const Icon(Icons.file_download_outlined),
                label: Text(_exporting ? '正在导出…' : '导出当前结果（${items.length}）'),
              ),
              if (_exporting)
                TextButton(
                  onPressed: () => setState(() => _cancelExport = true),
                  child: const Text('取消导出'),
                ),
            ],
          ),
          Text(
            '${items.length} 则笔记 · 最近更新',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: 380,
            child: TextField(
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: '搜索笔记、漫画或标签',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                fillColor: colors.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      _query.isEmpty ? '还没有笔记\n阅读时框选画面，收藏你的想法。' : '没有找到匹配的笔记',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        height: 1.8,
                      ),
                    ),
                  )
                : GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 300,
                          mainAxisExtent: 310,
                          crossAxisSpacing: 20,
                          mainAxisSpacing: 24,
                        ),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return Semantics(
                        button: true,
                        label: '查看笔记：${item.note.body}',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _show(item),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: ColoredBox(
                                  color: colors.surfaceContainerHighest,
                                  child: SizedBox(
                                    height: 190,
                                    width: double.infinity,
                                    child: _preview(item),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                noteTitle(item.note),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  height: 1.4,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                item.entry.series.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              Text(
                                _caption(item),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
