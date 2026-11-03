import 'dart:async';
import 'package:flutter/services.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'note_attachments.dart';
import 'note_editor.dart';
import 'note_export_service.dart';
import 'note_previews.dart';
import 'note_controls.dart';
import 'note_image_clipboard.dart';
import 'note_html_export_service.dart';
import 'eagle_export_service.dart';
import 'note_native_panels.dart';
import 'note_sources.dart';
import 'note_backup.dart';
import 'note_tag_manager.dart';
export 'note_previews.dart';

List<NoteGalleryItem> galleryNotes(
  LibraryCatalog catalog,
  AnnotationStore store,
  String text,
) {
  final entries = {for (final e in catalog.entries) e.document.id: e};
  AnnotationQuery query(int limit) => AnnotationQuery(
    text: text,
    sourceMatchDocumentIds: entries.values
        .where(
          (e) => '${e.series.title} ${e.publication.title}'
              .toLowerCase()
              .contains(text.trim().toLowerCase()),
        )
        .map((e) => e.document.id),
    limit: limit,
  );
  return store
      .query(query(store.count(query(1)).clamp(1, 1 << 30)))
      .map(
        (n) => NoteGalleryItem(
          entries[n.documentId] ?? unavailableNoteSource(n),
          n,
          sourceAvailable: entries.containsKey(n.documentId),
        ),
      )
      .toList();
}

enum _Scope { all, series, volume, page }

enum _ExportFormat { markdown, html, eagle }

enum _Maintenance { backup, restore, attachments, tags }

class NotesGallery extends StatefulWidget {
  const NotesGallery({
    super.key,
    required this.catalog,
    required this.store,
    required this.openDocument,
    required this.onRead,
    this.attachments,
  });
  final LibraryCatalog catalog;
  final AnnotationStore store;
  final NoteAttachments? attachments;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final Future<void> Function(LibraryEntry, Annotation) onRead;
  @override
  State<NotesGallery> createState() => NotesGalleryState();
}

class NotesGalleryState extends State<NotesGallery> {
  late final _thumbnails = NoteThumbnails(
    widget.openDocument,
    attachments: widget.attachments,
  );
  late final _service = NoteService(widget.store);
  final _search = TextEditingController();
  final _filterTags = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'notes-workspace');
  final _checked = <AnnotationId, Annotation>{};
  GlobalKey<NoteComposerState> _editorKey = GlobalKey();
  Timer? _debounce;
  String _query = '';
  _Scope _scope = _Scope.all;
  AnnotationKind? _kind;
  AnnotationReviewStatus? _reviewStatus;
  bool _trash = false, _maintaining = false;
  final _tags = <String>{};
  AnnotationTagMatch _tagMatch = AnnotationTagMatch.all;
  AnnotationSort _sort = AnnotationSort.updatedAt;
  DocumentId? _reference;
  PageId? _referencePage;
  bool _list = false, _exporting = false, _cancelExport = false;
  AnnotationId? _copying;
  int _page = 0, _total = 0;
  static const _pageSize = 48;
  List<NoteGalleryItem> _items = [];
  List<LibraryEntry> _entries = [];
  Map<DocumentId, LibraryEntry> _availableSources = {};
  Map<DocumentId, ValueId> _seriesGroups = {};
  List<String> _recentTags = [];
  NoteGalleryItem? _selected;
  Future<NoteSourceHealth>? _selectedHealth;
  bool _repairing = false;
  bool _inlineDetail = false;
  StateSetter? _filtersRefresh;

  @override
  void initState() {
    super.initState();
    _reload(reset: false);
  }

  LibraryEntry? get _referenceEntry =>
      _entries.where((e) => e.document.id == _reference).firstOrNull;

  AnnotationQuery _filter({int? limit, int? offset}) {
    final ref = _referenceEntry;
    return AnnotationQuery(
      deletion: _trash ? AnnotationDeletion.deleted : AnnotationDeletion.active,
      reviewStatus: _reviewStatus,
      documentIds: _scope == _Scope.all
          ? null
          : _entries
                .where(
                  (e) => switch (_scope) {
                    _Scope.all => true,
                    _Scope.series =>
                      _seriesGroups[e.document.id] == _seriesGroups[_reference],
                    _Scope.volume => e.publication.id == ref?.publication.id,
                    _Scope.page => e.document.id == ref?.document.id,
                  },
                )
                .map((e) => e.document.id),
      pageId: _scope == _Scope.page
          ? _referencePage ?? const PageId('unavailable-page')
          : null,
      kinds: _kind == null ? const [] : [_kind!],
      tags: _tags,
      tagMatch: _tagMatch,
      text: _query,
      sourceMatchDocumentIds: _entries
          .where(
            (e) => '${e.series.title} ${e.publication.title}'
                .toLowerCase()
                .contains(_query.trim().toLowerCase()),
          )
          .map((e) => e.document.id),
      documentOrder: _entries.map((e) => e.document.id),
      sort: _sort,
      offset: offset ?? _page * _pageSize,
      limit: limit ?? _pageSize,
    );
  }

  void _reload({bool reset = true}) {
    _availableSources = {
      for (final entry in widget.catalog.entries) entry.document.id: entry,
    };
    final known = Map<DocumentId, LibraryEntry>.of(_availableSources);
    // A fallback DocumentId never compares equal to a real SeriesId, even
    // when their strings match. Neither kind of group re-associates a note.
    _seriesGroups = _availableSources.map(
      (documentId, entry) => MapEntry(documentId, entry.series.id),
    );
    for (final note in widget.store.sourceRepresentatives()) {
      known.putIfAbsent(note.documentId, () => unavailableNoteSource(note));
      _seriesGroups.putIfAbsent(
        note.documentId,
        () => note.source?.seriesId ?? note.documentId,
      );
    }
    _entries = known.values.toList()
      ..sort((a, b) {
        var order = a.series.title.compareTo(b.series.title);
        if (order == 0) {
          order = a.publication.sortOrder.compareTo(b.publication.sortOrder);
        }
        if (order == 0) {
          order = (a.publication.number ?? 1 << 30).compareTo(
            b.publication.number ?? 1 << 30,
          );
        }
        if (order == 0) {
          order = a.publication.id.value.compareTo(b.publication.id.value);
        }
        return order == 0
            ? a.document.id.value.compareTo(b.document.id.value)
            : order;
      });
    if (_referenceEntry == null && _entries.isNotEmpty) {
      final recent = _entries.toList()
        ..sort(
          (a, b) => (b.progress?.updatedAt ?? DateTime(1970)).compareTo(
            a.progress?.updatedAt ?? DateTime(1970),
          ),
        );
      _setReference(recent.first);
    }
    if (reset) {
      _page = 0;
      _checked.clear();
    }
    _total = widget.store.count(_filter());
    if (_page * _pageSize >= _total) {
      _page = _total == 0 ? 0 : (_total - 1) ~/ _pageSize;
    }
    _items = widget.store.query(_filter()).map(_item).toList();
    _recentTags = widget.store.recentTags();
    if (reset && _scroll.hasClients) _scroll.jumpTo(0);
  }

  NoteGalleryItem _item(Annotation note) {
    final available = _availableSources[note.documentId];
    return NoteGalleryItem(
      available ?? unavailableNoteSource(note),
      note,
      sourceAvailable: available != null,
    );
  }

  void _setReference(LibraryEntry entry, [Annotation? note]) {
    _reference = entry.document.id;
    _referencePage =
        note?.pageId ??
        entry.progress?.pageId ??
        widget.catalog.pagesForDocument(entry.document.id).firstOrNull?.id ??
        widget.store
            .query(AnnotationQuery(documentIds: [entry.document.id], limit: 1))
            .firstOrNull
            ?.pageId;
  }

  void _change(VoidCallback change) {
    setState(() {
      change();
      _reload();
    });
    _filtersRefresh?.call(() {});
  }

  Future<bool> _discard() async =>
      await _editorKey.currentState?.confirmDiscard() ?? true;
  Future<bool> confirmLeave() => _discard();

  Future<void> openAnnotation(AnnotationId id) async {
    final note = widget.store
        .query(AnnotationQuery(annotationIds: [id], limit: 1))
        .firstOrNull;
    if (note == null || !mounted) {
      if (mounted) _message('这则笔记已不存在或已移入回收站');
      return;
    }
    final width = (context.findRenderObject() as RenderBox?)?.size.width ?? 0;
    await _select(_item(note), width >= 1050);
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _select(NoteGalleryItem item, bool wide) async {
    if (!await _discard() || !mounted) return;
    _focus.requestFocus();
    setState(() {
      _selected = item;
      _selectedHealth = _attachmentHealth(item);
      _inlineDetail = wide;
      _editorKey = GlobalKey();
    });
    if (!wide) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, refresh) => PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) async {
              if (!didPop && await _discard() && dialogContext.mounted) {
                Navigator.pop(dialogContext);
              }
            },
            child: Dialog(
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: CNPalette.of(context).separator,
                  width: .5,
                ),
              ),
              child: SizedBox(
                width: 560,
                height: (MediaQuery.sizeOf(context).height - 80).clamp(
                  240,
                  760,
                ),
                child: _detail(
                  close: () => Navigator.pop(dialogContext),
                  refresh: () => refresh(() {}),
                ),
              ),
            ),
          ),
        ),
      );
    }
  }

  Widget _detail({required VoidCallback close, VoidCallback? refresh}) {
    final item = _selected!;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  '笔记详情',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              CNGlass(
                background: false,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '回到漫画',
                      icon: const Icon(CupertinoIcons.book, size: 17),
                      onPressed: !item.sourceAvailable || _trash
                          ? null
                          : () async {
                              if (!await _discard() || !mounted) return;
                              await widget.onRead(item.entry, item.note);
                              if (mounted) {
                                setState(() => _reload(reset: false));
                                refresh?.call();
                              }
                            },
                    ),
                    IconButton(
                      tooltip: '复制图片',
                      icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
                      onPressed:
                          !NoteImageClipboard.supported ||
                              item.note.kind == AnnotationKind.bookmark ||
                              _copying != null
                          ? null
                          : () => _copyImage(item),
                    ),
                    IconButton(
                      tooltip: '以此出处筛选',
                      icon: const Icon(
                        CupertinoIcons.slider_horizontal_3,
                        size: 17,
                      ),
                      onPressed: () => _change(() {
                        _setReference(item.entry, item.note);
                        _scope = _Scope.page;
                      }),
                    ),
                    IconButton(
                      tooltip: _trash ? '恢复笔记' : '删除',
                      icon: Icon(
                        _trash
                            ? CupertinoIcons.arrow_uturn_left
                            : CupertinoIcons.trash,
                        size: 16,
                      ),
                      onPressed: _trash
                          ? () => _restoreNotes([item.note], close: close)
                          : () => _delete(item, close),
                    ),
                    IconButton(
                      tooltip: '关闭详情',
                      icon: const Icon(CupertinoIcons.xmark_circle, size: 17),
                      onPressed: () async {
                        if (await _discard() && mounted) close();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        _healthPanel(item, refresh),
        Expanded(
          child: _trash
              ? _trashDetail(item, close)
              : NoteComposer(
                  key: _editorKey,
                  note: item.note,
                  recentTags: _recentTags,
                  source: '${item.entry.series.title}\n${_caption(item)}',
                  preview: item.note.kind == AnnotationKind.bookmark
                      ? null
                      : _preview(item, full: true),
                  onSave: (note) async {
                    _service.update(
                      note,
                      body: note.body,
                      tags: note.tags,
                      title: note.title,
                      reviewStatus: note.reviewStatus,
                    );
                  },
                  onCancel: close,
                  onSaved: (note) {
                    setState(() {
                      _selected = _item(note);
                      _editorKey = GlobalKey();
                      _reload(reset: false);
                    });
                    refresh?.call();
                    _message('已保存笔记');
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _delete(NoteGalleryItem item, VoidCallback close) async {
    if (!await _discard() || !mounted) return;
    if (!await cnConfirm(
          context,
          title: '删除这则笔记？',
          message: '移入回收站，正文、截图和出处保留。可在回收站恢复，30 天后可清理。',
          confirm: '删除笔记',
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      _service.delete(item.note);
      close();
      setState(() {
        _checked.remove(item.note.id);
        _reload(reset: false);
      });
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('已移入回收站'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              try {
                _service.restore(item.note);
                if (mounted) setState(() => _reload(reset: false));
              } catch (_) {
                if (mounted) _message('恢复未完成，请重试。');
              }
            },
          ),
        ),
      );
    } catch (_) {
      if (mounted) _message('删除未完成，请重试。');
    }
  }

  Future<NoteSourceHealth> _attachmentHealth(NoteGalleryItem item) async =>
      NoteSourceHealth(
        attachment:
            await widget.attachments?.inspect(item.note) ??
            NoteAttachmentInspection(
              state: item.note.kind == AnnotationKind.bookmark
                  ? NoteAttachmentState.notRequired
                  : NoteAttachmentState.missing,
            ),
        sourceState: item.sourceAvailable
            ? NoteSourceState.notChecked
            : NoteSourceState.unavailable,
        capturedFingerprint: item.note.source?.fingerprint,
      );

  Widget _healthPanel(
    NoteGalleryItem item,
    VoidCallback? refresh,
  ) => FutureBuilder<NoteSourceHealth>(
    future: _selectedHealth,
    builder: (context, snapshot) {
      final health = snapshot.data;
      if (health == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${health.attachmentLabel} · ${health.sourceLabel}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (item.sourceAvailable &&
                health.sourceState == NoteSourceState.notChecked)
              TextButton(
                onPressed: () {
                  setState(() => _selectedHealth = _thumbnails.inspect(item));
                  refresh?.call();
                },
                child: const Text('检查原作版本与页面'),
              ),
            if (health.capturedFingerprint != null ||
                health.currentFingerprint != null)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('来源版本', style: TextStyle(fontSize: 12)),
                children: [
                  SelectableText(
                    '收藏时：${health.capturedFingerprint ?? '未记录'}\n当前：${health.currentFingerprint ?? '未验证'}',
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
            if (health.canRepair && !_trash)
              TextButton(
                key: const ValueKey('repair-note-attachment'),
                onPressed: _repairing
                    ? null
                    : () async {
                        if (!await _discard() || !mounted) return;
                        setState(() => _repairing = true);
                        refresh?.call();
                        try {
                          await _thumbnails.repair(item);
                          if (mounted) {
                            setState(
                              () => _selectedHealth = _thumbnails.inspect(item),
                            );
                            _message('已从验证过的原始页面修复图片');
                          }
                        } catch (_) {
                          if (mounted) _message('无法修复。需要收藏时的原作版本与精确页面，原附件已保留。');
                        } finally {
                          if (mounted) {
                            setState(() => _repairing = false);
                            refresh?.call();
                          }
                        }
                      },
                child: Text(_repairing ? '正在修复…' : '从原作修复附件'),
              ),
          ],
        ),
      );
    },
  );

  Widget _trashDetail(
    NoteGalleryItem item,
    VoidCallback close,
  ) => SingleChildScrollView(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          noteTitle(item.note),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        Text(
          '${item.source}\n${_caption(item)}\n移入时间：${item.note.deletedAt?.toLocal().toString().split('.').first ?? ''}',
        ),
        if (item.note.kind != AnnotationKind.bookmark)
          SizedBox(height: 220, child: _preview(item, full: true)),
        SelectableText(item.note.body),
        const SizedBox(height: 12),
        Text(item.note.tags.join('、')),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: () => _restoreNotes([item.note], close: close),
              child: const Text('恢复笔记'),
            ),
            TextButton(
              onPressed: () => _permanentDelete([item.note], close: close),
              child: const Text('永久删除…'),
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> _restoreNotes(
    List<Annotation> notes, {
    VoidCallback? close,
  }) async {
    try {
      final restored = _service.restoreAll(notes);
      close?.call();
      if (!mounted) return;
      setState(() {
        _selected = null;
        _checked.clear();
        _reload(reset: false);
      });
      _message('已恢复 ${restored.length} 则笔记');
    } catch (_) {
      if (mounted) _message('恢复未完成，回收站内容已保留。');
    }
  }

  Future<void> _deleteSelected() async {
    if (!await _discard() || !mounted) return;
    final notes = _checked.values.toList();
    if (!await cnConfirm(
          context,
          title: '删除 ${notes.length} 则笔记？',
          message: '移入回收站后仍可恢复，正文、截图和出处会保留。',
          confirm: '移入回收站',
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      final deleted = _service.deleteAll(notes);
      setState(() {
        _selected = null;
        _checked.clear();
        _reload(reset: false);
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text('已移入回收站 ${deleted.length} 则'),
            action: SnackBarAction(
              label: '撤销',
              onPressed: () => _restoreNotes(deleted),
            ),
          ),
        );
    } catch (_) {
      if (mounted) _message('批量删除未完成，请重试。');
    }
  }

  Future<void> _permanentDelete(
    List<Annotation> notes, {
    VoidCallback? close,
  }) async {
    if (!await cnConfirm(
          context,
          title: '永久删除 ${notes.length} 则笔记？',
          message: '这些笔记将无法从回收站恢复。无引用的图片可随后在附件管理中清理。',
          confirm: '永久删除',
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      final deleted = _service.permanentlyDeleteAll(notes);
      close?.call();
      if (!mounted) return;
      setState(() {
        _selected = null;
        _checked.clear();
        _reload(reset: false);
      });
      _message('已永久删除 ${deleted.length} 则笔记');
    } catch (_) {
      if (mounted) _message('永久删除未完成，请重试。');
    }
  }

  Future<void> _batchStatus(AnnotationReviewStatus status) async {
    if (!await _discard() || !mounted) return;
    try {
      _service.changeReviewStatus(_checked.values.toList(), status);
      setState(() {
        _selected = null;
        _checked.clear();
        _reload(reset: false);
      });
      _message('已更新整理状态');
    } catch (_) {
      if (mounted) _message('整理状态未修改，请重试。');
    }
  }

  Future<void> _batch(NoteTagOperation operation) async {
    if (!await _discard() || !mounted) return;
    final tags = CNNativeForms.available
        ? await showNativeBatchNoteTags(
            operation: operation,
            count: _checked.length,
            recentTags: _recentTags,
          )
        : await showDialog<List<String>>(
            context: context,
            builder: (context) => _BatchTags(
              operation: operation,
              count: _checked.length,
              recentTags: _recentTags,
            ),
          );
    if (tags == null || !mounted) return;
    try {
      _service.changeTags(_checked.values.toList(), tags, operation: operation);
      setState(() {
        _checked.clear();
        _reload(reset: false);
        if (_selected case final item?) {
          final latest = widget.store
              .query(AnnotationQuery(annotationIds: [item.note.id], limit: 1))
              .firstOrNull;
          if (latest != null) {
            final updatedItem = _item(latest);
            _selected = updatedItem;
            _selectedHealth = _attachmentHealth(updatedItem);
            _editorKey = GlobalKey();
          }
        }
      });
      _message('已修改标签');
    } catch (_) {
      _message('标签未修改。最多 32 个标签，每个最多 64 字；请检查后重试。');
    }
  }

  String _caption(NoteGalleryItem item) =>
      '${item.entry.publication.title}${item.note.pageIndex == null ? '' : ' · 第 ${item.note.pageIndex! + 1} 页'}';
  Widget _preview(NoteGalleryItem item, {bool full = false}) {
    if (item.note.kind == AnnotationKind.bookmark) {
      return const Center(child: Icon(Icons.bookmark_outline, size: 32));
    }
    return FutureBuilder<Uint8List?>(
      future: full ? _thumbnails.loadFull(item) : _thumbnails.load(item),
      builder: (context, snapshot) {
        if (snapshot.data != null) {
          final image = Image.memory(
            snapshot.data!,
            fit: BoxFit.contain,
            cacheWidth: full ? 1400 : 400,
          );
          return full
              ? GestureDetector(
                  onTap: () => _showFullImage(snapshot.data!),
                  child: Tooltip(message: '点击查看完整图片', child: image),
                )
              : image;
        }
        return Center(
          child: Text(
            snapshot.connectionState == ConnectionState.done
                ? '预览暂不可用'
                : '正在加载摘录',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        );
      },
    );
  }

  Future<void> _showFullImage(Uint8List bytes) => showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: SizedBox(
        width: 1000,
        height: (MediaQuery.sizeOf(context).height - 80).clamp(200, 1000),
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: '关闭完整图片',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            Expanded(
              child: InteractiveViewer(
                minScale: .1,
                maxScale: 8,
                child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _filters({bool heading = true}) {
    final available = {..._tags, ..._recentTags}.toList()..sort();
    final pages = _reference == null
        ? const <DocumentPage>[]
        : widget.catalog.pagesForDocument(_reference!);
    return ColoredBox(
      color: CNPalette.of(context).sidebar,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (heading) ...[
              Text(
                '筛选笔记',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: CNPalette.of(context).textPrimary,
                ),
              ),
              const SizedBox(height: 18),
            ],
            NotePopup<_Scope>(
              label: '来源范围',
              value: _scope,
              options: const {
                _Scope.all: '全部',
                _Scope.series: '当前作品',
                _Scope.volume: '当前卷',
                _Scope.page: '当前页',
              },
              onSelected: (value) => _change(() => _scope = value),
            ),
            if (_scope != _Scope.all) ...[
              const SizedBox(height: 16),
              if (_reference != null)
                NotePopup<DocumentId>(
                  label: '参考出处',
                  value: _reference!,
                  options: {
                    for (final e in _entries)
                      e.document.id:
                          '${e.series.title} / ${e.publication.title}',
                  },
                  onSelected: (value) => _change(
                    () => _setReference(
                      _entries.firstWhere((e) => e.document.id == value),
                    ),
                  ),
                ),
              if (_scope == _Scope.page) ...[
                const SizedBox(height: 12),
                if (pages.isNotEmpty)
                  NotePopup<PageId>(
                    label: '页面',
                    value: _referencePage ?? pages.first.id,
                    options: {
                      for (final page in pages)
                        page.id: '第 ${page.pageIndex + 1} 页',
                    },
                    onSelected: (value) =>
                        _change(() => _referencePage = value),
                  )
                else
                  Text(
                    '在详情中选择「以此出处筛选」可指定页面。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ],
            const SizedBox(height: 18),
            NotePopup<String>(
              label: '整理状态',
              value: _reviewStatus?.name ?? 'all',
              options: const {
                'all': '全部状态',
                'inbox': '待整理',
                'organized': '已整理',
              },
              onSelected: (value) => _change(
                () => _reviewStatus = value == 'all'
                    ? null
                    : AnnotationReviewStatus.values.byName(value),
              ),
            ),
            const SizedBox(height: 18),
            NotePopup<String>(
              label: '内容类型',
              value: _kind?.name ?? 'all',
              options: const {
                'all': '全部类型',
                'region': '区域摘录',
                'pageNote': '整页笔记',
                'bookmark': '页面书签',
              },
              onSelected: (value) => _change(
                () => _kind = value == 'all'
                    ? null
                    : AnnotationKind.values.byName(value),
              ),
            ),
            const SizedBox(height: 18),
            NotePopup<AnnotationSort>(
              label: '排序',
              value: _sort,
              options: const {
                AnnotationSort.updatedAt: '最近更新',
                AnnotationSort.createdAt: '最近创建',
                AnnotationSort.readingOrder: '作品内阅读顺序',
              },
              onSelected: (value) => _change(() => _sort = value),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Divider(height: 1),
            ),
            NotePopup<AnnotationTagMatch>(
              label: '标签匹配方式',
              value: _tagMatch,
              options: const {
                AnnotationTagMatch.all: '同时包含所有标签',
                AnnotationTagMatch.any: '包含任意标签',
              },
              onSelected: (value) => _change(() => _tagMatch = value),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _filterTags,
              style: const TextStyle(fontSize: 12),
              onSubmitted: (_) => _addFilterTags(),
              decoration: noteFieldDecoration(
                context,
                hintText: '输入标签筛选',
                suffixIcon: IconButton(
                  tooltip: '添加筛选标签',
                  onPressed: _addFilterTags,
                  icon: const Icon(CupertinoIcons.plus, size: 14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final tag in available)
                  FilterChip(
                    label: Text(tag, style: const TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(5),
                    ),
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    selectedColor: CNPalette.of(
                      context,
                    ).accent.withValues(alpha: .16),
                    side: BorderSide(
                      color: CNPalette.of(context).separator,
                      width: .5,
                    ),
                    labelStyle: TextStyle(
                      color: CNPalette.of(context).textPrimary,
                    ),
                    selected: _tags.contains(tag),
                    onSelected: (selected) => _change(() {
                      if (selected) {
                        _tags.add(tag);
                      } else {
                        _tags.remove(tag);
                      }
                    }),
                  ),
              ],
            ),
            if (available.isEmpty)
              Text(
                '添加标签后可在这里筛选。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _clearFilters,
              child: const Text('清除筛选', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  void _clearFilters() => _change(() {
    _debounce?.cancel();
    _tags.clear();
    _scope = _Scope.all;
    _kind = null;
    _reviewStatus = null;
    _sort = AnnotationSort.updatedAt;
    _tagMatch = AnnotationTagMatch.all;
    _query = '';
    _search.clear();
  });

  Widget _result(NoteGalleryItem item, bool wide) {
    final colors = Theme.of(context).colorScheme;
    final check = Checkbox(
      value: _checked.containsKey(item.note.id),
      onChanged: (v) => setState(() {
        if (v == true) {
          _checked[item.note.id] = item.note;
        } else {
          _checked.remove(item.note.id);
        }
      }),
    );
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          noteTitle(item.note),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 14,
            height: 1.4,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          item.entry.series.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(
          _caption(item),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (!item.sourceAvailable)
          Text(
            '原作不可用 · 摘录已独立保留',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (item.note.tags.isNotEmpty)
          Text(
            item.note.tags.join('、'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.primary),
          ),
      ],
    );
    return Material(
      color: _selected?.note.id == item.note.id
          ? CNPalette.of(context).selected
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: _selected?.note.id == item.note.id
              ? CNPalette.of(context).accent.withValues(alpha: .65)
              : Colors.transparent,
          width: .75,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _select(item, wide),
        onSecondaryTapDown: (details) =>
            _imageMenu(item, details.globalPosition),
        child: _list
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    check,
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 76,
                        height: 76,
                        child: ColoredBox(
                          color: colors.surfaceContainerLow,
                          child: _preview(item),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: caption),
                    _copyButton(item),
                    const SizedBox(width: 8),
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: ColoredBox(
                                color: colors.surfaceContainerLow,
                                child: _preview(item),
                              ),
                            ),
                            Positioned(top: 0, left: 0, child: check),
                            Positioned(
                              top: 3,
                              right: 3,
                              child: _copyButton(item),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    caption,
                  ],
                ),
              ),
      ),
    );
  }

  Widget _copyButton(NoteGalleryItem item) =>
      item.note.kind == AnnotationKind.bookmark
      ? const SizedBox.shrink()
      : IconButton(
          key: ValueKey('copy-${item.note.id.value}'),
          tooltip: '复制图片',
          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: Theme.of(
              context,
            ).colorScheme.surface.withValues(alpha: .92),
          ),
          onPressed: !NoteImageClipboard.supported || _copying != null
              ? null
              : () => _copyImage(item),
          icon: const Icon(CupertinoIcons.doc_on_doc, size: 15),
        );

  Widget _results(bool wide) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _scope == _Scope.all &&
                      _kind == null &&
                      _tags.isEmpty &&
                      _query.isEmpty
                  ? (_trash ? '回收站' : '所有笔记')
                  : '筛选结果',
              style: TextStyle(
                fontSize: 12,
                color: CNPalette.of(context).textSecondary,
              ),
            ),
            if (_items.isNotEmpty)
              TextButton(
                style: noteSecondaryButtonStyle(),
                onPressed: () => setState(() {
                  final all = _items.every(
                    (i) => _checked.containsKey(i.note.id),
                  );
                  for (final i in _items) {
                    if (all) {
                      _checked.remove(i.note.id);
                    } else {
                      _checked[i.note.id] = i.note;
                    }
                  }
                }),
                child: const Text('选择本页'),
              ),
            if (_checked.isNotEmpty) ...[
              Text('已选 ${_checked.length} 则'),
              if (!_trash)
                CNGlass(
                  background: false,
                  child: PopupMenuButton<NoteTagOperation>(
                    tooltip: '批量标签',
                    icon: CNNativeGlass.available
                        ? const Icon(CupertinoIcons.tag, size: 16)
                        : null,
                    onSelected: _batch,
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: NoteTagOperation.add,
                        child: Text('添加标签'),
                      ),
                      PopupMenuItem(
                        value: NoteTagOperation.remove,
                        child: Text('移除标签'),
                      ),
                      PopupMenuItem(
                        value: NoteTagOperation.replace,
                        child: Text('替换全部标签'),
                      ),
                    ],
                    child: CNNativeGlass.available
                        ? null
                        : Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(CupertinoIcons.tag, size: 14),
                                const SizedBox(width: 6),
                                const Text(
                                  '批量标签',
                                  style: TextStyle(fontSize: 12),
                                ),
                                const SizedBox(width: 6),
                                const Icon(
                                  CupertinoIcons.chevron_down,
                                  size: 10,
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
              if (_trash) ...[
                TextButton(
                  onPressed: () => _restoreNotes(_checked.values.toList()),
                  child: const Text('恢复所选'),
                ),
                TextButton(
                  onPressed: () => _permanentDelete(_checked.values.toList()),
                  child: const Text('永久删除所选…'),
                ),
              ] else ...[
                TextButton(
                  onPressed: _deleteSelected,
                  child: const Text('删除所选…'),
                ),
                PopupMenuButton<AnnotationReviewStatus>(
                  tooltip: '批量整理状态',
                  onSelected: _batchStatus,
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: AnnotationReviewStatus.inbox,
                      child: Text('标为待整理'),
                    ),
                    PopupMenuItem(
                      value: AnnotationReviewStatus.organized,
                      child: Text('标为已整理'),
                    ),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('整理状态', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
              TextButton(
                onPressed: () => setState(_checked.clear),
                child: const Text('取消选择'),
              ),
            ],
          ],
        ),
      ),
      Expanded(
        child: _items.isEmpty
            ? Center(
                child: Text(
                  _query.isEmpty &&
                          _tags.isEmpty &&
                          _scope == _Scope.all &&
                          _kind == null
                      ? (_trash ? '回收站为空' : '还没有笔记\n阅读时框选画面，收藏你的想法。')
                      : '没有找到匹配的笔记',
                  textAlign: TextAlign.center,
                ),
              )
            : _list
            ? ListView.builder(
                key: const PageStorageKey('note-list'),
                controller: _scroll,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _items.length,
                itemBuilder: (context, i) => _result(_items[i], wide),
              )
            : GridView.builder(
                key: const PageStorageKey('note-grid'),
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 280,
                  mainAxisExtent: 300,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 16,
                ),
                itemCount: _items.length,
                itemBuilder: (context, i) => _result(_items[i], wide),
              ),
      ),
      if (_total > _pageSize)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: '上一页结果',
                onPressed: _page == 0 ? null : () => _changePage(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${_page + 1} / ${(_total / _pageSize).ceil()}'),
              IconButton(
                tooltip: '下一页结果',
                onPressed: (_page + 1) * _pageSize >= _total
                    ? null
                    : () => _changePage(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
    ],
  );

  void _changePage(int delta) => setState(() {
    _page += delta;
    _reload(reset: false);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  });

  void _addFilterTags() => _change(() {
    _tags.addAll(parseNoteTags(_filterTags.text));
    _filterTags.clear();
  });
  Future<void> _showFilters() async {
    if (CNNativeForms.available) {
      await showNativeNoteFilters(
        values: NoteFilterValues(
          scope: _scope.name,
          kind: _kind?.name ?? 'all',
          reviewStatus: _reviewStatus?.name ?? 'all',
          sort: _sort.name,
          tagMatch: _tagMatch.name,
          reference: _reference?.value,
          page: _referencePage?.value,
          tags: _tags.toList(),
        ),
        sources: [
          for (final entry in _entries)
            NoteFilterSource(
              id: entry.document.id.value,
              title: '${entry.series.title} / ${entry.publication.title}',
              pages: [
                for (final page in widget.catalog.pagesForDocument(
                  entry.document.id,
                ))
                  NoteFilterPage(
                    id: page.id.value,
                    label: '第 ${page.pageIndex + 1} 页',
                  ),
              ],
            ),
        ],
        recentTags: _recentTags,
        onClear: _clearFilters,
        onChanged: (values) {
          if (!mounted) return;
          _change(() {
            _scope = _Scope.values.byName(values.scope);
            _kind = values.kind == 'all'
                ? null
                : AnnotationKind.values.byName(values.kind);
            _reviewStatus = values.reviewStatus == 'all'
                ? null
                : AnnotationReviewStatus.values.byName(values.reviewStatus);
            _sort = AnnotationSort.values.byName(values.sort);
            _tagMatch = AnnotationTagMatch.values.byName(values.tagMatch);
            _reference = values.reference == null
                ? null
                : DocumentId(values.reference!);
            _referencePage = values.page == null ? null : PageId(values.page!);
            _tags
              ..clear()
              ..addAll(values.tags);
          });
        },
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, local) {
          _filtersRefresh = local;
          return NoteSheet(
            title: '筛选笔记',
            width: 400,
            height: (MediaQuery.sizeOf(context).height - 80).clamp(220, 690),
            content: _filters(heading: false),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('完成'),
              ),
            ],
          );
        },
      ),
    );
    _filtersRefresh = null;
  }

  List<Annotation> _allNotes() {
    final count = widget.store.count(
      AnnotationQuery(deletion: AnnotationDeletion.all),
    );
    return widget.store.query(
      AnnotationQuery(
        deletion: AnnotationDeletion.all,
        limit: count.clamp(1, 1 << 30),
      ),
    );
  }

  Future<void> _maintain(_Maintenance action) async {
    if (_maintaining || !await _discard() || !mounted) return;
    if (action == _Maintenance.tags) {
      await _manageTags();
      return;
    }
    final attachments = widget.attachments;
    if (attachments == null) {
      _message('当前资料目录尚未就绪');
      return;
    }
    setState(() => _maintaining = true);
    try {
      if (action == _Maintenance.attachments) {
        await _manageAttachments(attachments);
        return;
      }
      final directory = await getDirectoryPath(
        confirmButtonText: action == _Maintenance.backup
            ? '备份至此目录'
            : '选择笔记备份目录',
      );
      if (directory == null || !mounted) return;
      final backup = NoteBackup(
        store: widget.store,
        attachments: attachments,
        catalog: widget.catalog,
      );
      if (action == _Maintenance.backup) {
        final result = await backup.create(directory);
        if (mounted) {
          await _exportNotice(
            '笔记独立备份完成',
            '已备份 ${result.noteCount} 则笔记（含回收站）、图片与出处。\n${result.directory}${result.warnings.isEmpty ? '' : '\n${result.warnings.length} 则附件异常，文字已保留。'}',
          );
        }
      } else {
        if (!await cnConfirm(
              context,
              title: '恢复独立笔记备份？',
              message: '仅添加新笔记与图片，不替换书库。相同笔记会跳过，冲突会报告并保留已有内容。',
              confirm: '恢复笔记',
            ) ||
            !mounted) {
          return;
        }
        final result = await backup.restore(directory);
        if (!mounted) return;
        setState(() {
          _selected = null;
          _reload();
        });
        await _exportNotice(
          '笔记恢复完成',
          '新增 ${result.created} 则，跳过 ${result.skipped} 则，冲突 ${result.conflicts.length} 则。'
              '${result.conflicts.isEmpty ? '' : '\n保留已有笔记：${result.conflicts.join('、')}'}'
              '${result.warnings.isEmpty ? '' : '\n${result.warnings.join('\n')}'}',
        );
      }
    } catch (error) {
      if (mounted) {
        await _exportNotice(
          '笔记维护未完成',
          error is FormatException
              ? error.message.toString()
              : '操作失败，已有笔记未覆盖。请检查备份完整性和存储权限后重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _maintaining = false);
    }
  }

  Future<void> _manageAttachments(NoteAttachments attachments) async {
    final stats = await attachments.statistics(_allNotes());
    if (!mounted) return;
    String size(num bytes) =>
        '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MiB';
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('笔记附件管理'),
        content: SingleChildScrollView(
          child: Text(
            '笔记总数（含回收站）：${stats.noteCount}\n持久图片：${stats.imageCount}\n图片占用：${size(stats.totalBytes)}\n平均大小：${size(stats.averageBytes)}\n'
            '缺失：${stats.missingCount} · 损坏：${stats.corruptCount} · 出处不匹配：${stats.anchorMismatchCount}\n'
            '无引用附件：${stats.orphanCount}（${size(stats.orphanBytes)}）\n\n'
            '回收仅处理超过 24 小时且未被任何笔记或回收站引用的受管图片。损坏附件可在详情中验证来源后修复。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'expired'),
            child: const Text('清理回收站满 30 天的笔记…'),
          ),
          FilledButton(
            onPressed: stats.orphanCount == 0
                ? null
                : () => Navigator.pop(context, 'orphans'),
            child: const Text('回收无引用附件…'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'expired') {
      final cutoff = DateTime.now().subtract(const Duration(days: 30));
      final expired = _allNotes()
          .where((n) => n.deletedAt != null && !n.deletedAt!.isAfter(cutoff))
          .toList();
      if (expired.isEmpty) {
        _message('没有满 30 天的已删除笔记');
        return;
      }
      await _permanentDelete(expired);
    } else {
      if (!await cnConfirm(
            context,
            title: '回收无引用的笔记附件？',
            message: '只清理超过 24 小时、且当前笔记与回收站均未引用的图片。此操作不可撤销。',
            confirm: '回收附件',
            destructive: true,
          ) ||
          !mounted) {
        return;
      }
      final count = await attachments.collectOrphans(currentNotes: _allNotes);
      if (mounted) _message('已回收 $count 个无引用附件');
    }
  }

  Future<void> _manageTags() async {
    final counts = _service.tagCounts();
    if (counts.isEmpty) {
      _message('还没有标签');
      return;
    }
    try {
      final values = await showDialog<List<String>>(
        context: context,
        builder: (context) => NoteTagManager(counts: counts),
      );
      if (values == null || !mounted) return;
      final sources = parseNoteTags(values[0]);
      if (sources.isEmpty || sources.any((tag) => !counts.containsKey(tag))) {
        _message('请选择存在的原标签');
        return;
      }
      final changed = _service.mergeTags(sources, values[1]);
      final selectedSource = _tags.any(sources.contains);
      _tags.removeAll(sources);
      if (selectedSource) _tags.add(values[1].trim());
      setState(() {
        _selected = null;
        _reload();
      });
      _message('已更新 ${changed.length} 则笔记的标签');
    } catch (_) {
      if (mounted) _message('标签未修改。目标标签需要 1–64 字。');
    }
  }

  Future<void> _toggleTrash() async {
    if (!await _discard() || !mounted) return;
    _change(() {
      _trash = !_trash;
      _selected = null;
    });
  }

  Widget _toolbar(double width) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 12, 24, 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 16,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: width < 450 ? (width - 56).clamp(140, 250) : 250,
              child: TextField(
                key: const ValueKey('note-search'),
                controller: _search,
                style: const TextStyle(fontSize: 13),
                onChanged: (value) {
                  _debounce?.cancel();
                  _debounce = Timer(
                    const Duration(milliseconds: 180),
                    () => _change(() => _query = value),
                  );
                },
                decoration: noteFieldDecoration(
                  context,
                  hintText: '搜索笔记、漫画或标签',
                  prefixIcon: const Icon(CupertinoIcons.search, size: 15),
                ),
              ),
            ),
            CNGlass(
              radius: 18,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '筛选',
                    onPressed: _showFilters,
                    icon: const Icon(
                      CupertinoIcons.slider_horizontal_3,
                      size: 17,
                    ),
                  ),
                  IconButton(
                    tooltip: _list ? '切换图库' : '切换列表',
                    onPressed: () => setState(() => _list = !_list),
                    icon: Icon(
                      _list
                          ? CupertinoIcons.square_grid_2x2
                          : CupertinoIcons.list_bullet,
                      size: 17,
                    ),
                  ),
                  IconButton(
                    tooltip: _trash ? '返回笔记' : '回收站',
                    onPressed: _toggleTrash,
                    icon: Icon(
                      _trash
                          ? CupertinoIcons.square_stack
                          : CupertinoIcons.trash,
                      size: 17,
                    ),
                  ),
                  PopupMenuButton<_Maintenance>(
                    tooltip: '笔记管理',
                    enabled: !_maintaining && !_exporting,
                    icon: const Icon(CupertinoIcons.ellipsis_circle, size: 17),
                    onSelected: _maintain,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: _Maintenance.tags,
                        child: Text('标签管理…'),
                      ),
                      PopupMenuItem(
                        value: _Maintenance.attachments,
                        enabled: widget.attachments != null,
                        child: const Text('附件与回收站管理…'),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: _Maintenance.backup,
                        enabled: widget.attachments != null,
                        child: const Text('独立备份全部笔记…'),
                      ),
                      PopupMenuItem(
                        value: _Maintenance.restore,
                        enabled: widget.attachments != null,
                        child: const Text('恢复笔记备份…'),
                      ),
                    ],
                  ),
                  PopupMenuButton<_ExportFormat>(
                    tooltip: _checked.isEmpty
                        ? '导出当前结果（$_total）'
                        : '导出所选（${_checked.length}）',
                    enabled:
                        !_trash &&
                        !_exporting &&
                        !_maintaining &&
                        (_total > 0 || _checked.isNotEmpty),
                    icon: const Icon(CupertinoIcons.square_arrow_up, size: 17),
                    onSelected: _export,
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: _ExportFormat.markdown,
                        child: Text('Markdown 与原图…'),
                      ),
                      PopupMenuItem(
                        value: _ExportFormat.html,
                        child: Text('HTML 图文快照…'),
                      ),
                      PopupMenuDivider(),
                      PopupMenuItem(
                        value: _ExportFormat.eagle,
                        child: Text('导入 Eagle…'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_exporting)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _cancelExport = true),
                    child: const Text('取消导出'),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _trash ? '笔记回收站' : '笔记工作区',
          style: Theme.of(context).textTheme.displaySmall!.copyWith(
            fontSize: 28,
            letterSpacing: 0,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '$_total 则笔记',
          style: TextStyle(
            fontSize: 12,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
      ],
    ),
  );

  Widget _keyboard(Widget child) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.keyC &&
          (HardwareKeyboard.instance.isMetaPressed ||
              HardwareKeyboard.instance.isControlPressed) &&
          !_editingText &&
          _selected != null &&
          NoteImageClipboard.supported) {
        _copySelected();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: child,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 1050,
          filters = constraints.maxWidth >= 800;
      return _keyboard(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolbar(constraints.maxWidth),
            const Divider(height: 1),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (filters) ...[
                          SizedBox(width: 210, child: _filters()),
                          const VerticalDivider(width: 1),
                        ],
                        Expanded(child: _results(wide)),
                        if (wide && _inlineDetail && _selected != null)
                          const SizedBox(width: 351),
                      ],
                    ),
                  ),
                  if (_inlineDetail && _selected != null)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: constraints.maxWidth.clamp(0, 351),
                      child: Material(
                        color: Theme.of(context).colorScheme.surface,
                        child: Row(
                          children: [
                            const VerticalDivider(width: 1),
                            Expanded(
                              child: _detail(
                                close: () => setState(() => _selected = null),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _filterTags.dispose();
    _scroll.dispose();
    _focus.dispose();
    _thumbnails.dispose();
    super.dispose();
  }

  List<NoteGalleryItem> _exportItems() {
    if (_checked.isNotEmpty) {
      final notes = widget.store.query(
        AnnotationQuery(annotationIds: _checked.keys, limit: _checked.length),
      );
      return notes.map(_item).toList();
    }
    if (_total == 0) return [];
    return widget.store
        .query(_filter(offset: 0, limit: _total))
        .map(_item)
        .toList();
  }

  Future<ResolvedAnnotationImage> _resolveImage(Annotation note) async {
    final saved = await widget.attachments?.read(note);
    if (saved != null) return saved;
    if (!_availableSources.containsKey(note.documentId)) {
      throw StateError('原作不可用，且没有可读取的持久摘录图片');
    }
    final entry = _entries.firstWhere((e) => e.document.id == note.documentId);
    final document = await widget.openDocument(note.documentId);
    try {
      final captured = note.source?.fingerprint;
      if (captured != null && captured != document.fingerprint) {
        throw StateError('当前文件与收藏时的版本不一致，未重新生成摘录');
      }
      final page = notePageIndex(document, note);
      final resolved = ResolvedAnnotationImage(
        bytes: await document.readPage(page),
        quality: entry.document.format == DocumentFormat.pdf
            ? AnnotationImageQuality.displayCache
            : AnnotationImageQuality.original,
        warning: entry.document.format == DocumentFormat.pdf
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
  }

  Future<void> _export(_ExportFormat format) async {
    final items = _exportItems();
    if (items.isEmpty || _exporting) return;
    if (format == _ExportFormat.eagle) {
      await _exportEagle(items);
      return;
    }
    final destination = await getDirectoryPath(confirmButtonText: '导出到此文件夹');
    if (destination == null || !mounted) return;
    setState(() {
      _exporting = true;
      _cancelExport = false;
    });
    try {
      final notes = items.map((i) => i.note).toList();
      final titles = {
        for (final item in items) item.note.documentId.value: item.source,
      };
      String path;
      if (format == _ExportFormat.html) {
        final result = await NoteHtmlExportService(resolveImage: _resolveImage)
            .export(
              destination: destination,
              title: '漫笺笔记',
              annotations: notes,
              sourceTitles: titles,
              isCancelled: () => !mounted || _cancelExport,
            );
        path = result.htmlPath;
      } else {
        final result =
            await AnnotationExportService(resolveImage: _resolveImage).export(
              destination: destination,
              title: '漫笺笔记',
              annotations: notes,
              sourceTitles: titles,
              isCancelled: () => !mounted || _cancelExport,
            );
        path = result.directory;
      }
      if (mounted) _message('已导出 ${items.length} 则笔记\n$path');
    } on AnnotationExportCancelled {
      if (mounted) _message('已取消导出');
    } catch (_) {
      if (mounted) _message('导出未完成。请确认来源可读取及目标文件夹可写，然后重试。');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportEagle(List<NoteGalleryItem> items) async {
    setState(() {
      _exporting = true;
      _cancelExport = false;
    });
    final service = EagleExportService(resolveImage: _resolveImage);
    try {
      final target = await service.connect();
      if (!mounted || _cancelExport) return;
      final choice = await _chooseEagleFolder(target, items.length);
      if (choice == null || !mounted || _cancelExport) return;
      final result = await service.export(
        annotations: items.map((i) => i.note).toList(),
        sourceTitles: {
          for (final item in items) item.note.documentId.value: item.source,
        },
        target: target,
        folderId: choice.isEmpty ? null : choice,
        isCancelled: () => !mounted || _cancelExport,
      );
      if (!mounted) return;
      final summary =
          '导入 ${result.imported} 张，已有 ${result.alreadyPresent} 张，跳过 ${result.skippedBookmarks} 个书签';
      if (result.complete) {
        _message('Eagle：$summary');
      } else {
        await _showEagleResult(result, summary);
      }
    } on EagleApiException catch (error) {
      if (mounted) {
        if (_cancelExport) {
          _message('已取消 Eagle 导入');
        } else {
          await _exportNotice('无法导入 Eagle', error.message);
        }
      }
    } catch (_) {
      if (mounted) {
        if (_cancelExport) {
          _message('已取消 Eagle 导入');
        } else {
          await _exportNotice(
            'Eagle 导入未完成',
            '请检查 Eagle 当前资料库和图片来源后重试。已导入的项目会在重试时跳过。',
          );
        }
      }
    } finally {
      service.close();
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<String?> _chooseEagleFolder(EagleConnection target, int count) async {
    final message =
        '${target.libraryName}${target.libraryPath == null ? '' : '\n${target.libraryPath}'}\n将导入 $count 则结果中的图片，书签单独跳过。重复导入跳过已有条目，不覆盖 Eagle 中的修改。';
    final options = {
      '': '不指定文件夹',
      for (final folder in target.folders) folder.id: folder.path,
    };
    if (CNNativeForms.available) {
      final values = await CNNativeForms.show(
        title: '导入 Eagle',
        message: message,
        submit: '开始导入',
        fields: [
          {
            'id': 'folder',
            'label': '目标文件夹',
            'value': '',
            'options': [
              for (final e in options.entries)
                {'value': e.key, 'label': e.value},
            ],
          },
        ],
      );
      return values?['folder'] as String?;
    }
    var selected = '';
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => CNDialog(
          title: const Text('导入 Eagle'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(message),
                const SizedBox(height: 16),
                NotePopup<String>(
                  label: '目标文件夹',
                  value: selected,
                  options: options,
                  onSelected: (value) => refresh(() => selected = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: const Text('开始导入'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportNotice(String title, String message) async {
    if (CNNativeForms.available) {
      await CNNativeForms.show(title: title, message: message, submit: '好');
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(title),
          content: SelectableText(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('好'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _showEagleResult(
    EagleExportResult result,
    String summary,
  ) => _exportNotice(
    result.cancelled ? '已停止 Eagle 导入' : '部分图片未导入 Eagle',
    '$summary\n失败 ${result.failures.length} 则，未处理 ${result.remaining} 则。已导入的项目会保留，重试时跳过。'
    '${result.failures.isEmpty ? '' : '\n${result.failures.first.message}'}',
  );

  Future<void> _copyImage(NoteGalleryItem item) async {
    if (_copying != null || item.note.kind == AnnotationKind.bookmark) return;
    setState(() => _copying = item.note.id);
    try {
      final bytes = await _thumbnails.loadFull(item);
      if (bytes == null) throw StateError('image unavailable');
      await const NoteImageClipboard().copy(bytes);
      if (mounted) _message('已复制完整图片');
    } catch (_) {
      if (mounted) _message('图片未复制。请确认截图可读取后重试。');
    } finally {
      if (mounted) setState(() => _copying = null);
    }
  }

  void _copySelected() {
    if (_editingText) return;
    final item = _selected;
    if (item != null && NoteImageClipboard.supported) {
      unawaited(_copyImage(item));
    }
  }

  bool get _editingText {
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus?.widget is EditableText ||
        focus?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  Future<void> _imageMenu(NoteGalleryItem item, Offset position) async {
    final wide = (context.findRenderObject()! as RenderBox).size.width >= 1050;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'copy',
          enabled:
              NoteImageClipboard.supported &&
              item.note.kind != AnnotationKind.bookmark,
          height: 30,
          child: const Text('复制图片'),
        ),
        const PopupMenuItem(value: 'detail', height: 30, child: Text('查看笔记')),
      ],
    );
    if (!mounted) return;
    if (action == 'copy') await _copyImage(item);
    if (action == 'detail') {
      await _select(item, wide);
    }
  }
}

class _BatchTags extends StatefulWidget {
  const _BatchTags({
    required this.operation,
    required this.count,
    required this.recentTags,
  });
  final NoteTagOperation operation;
  final int count;
  final List<String> recentTags;
  @override
  State<_BatchTags> createState() => _BatchTagsState();
}

class _BatchTagsState extends State<_BatchTags> {
  final _input = TextEditingController();
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = switch (widget.operation) {
      NoteTagOperation.add => '添加标签',
      NoteTagOperation.remove => '移除标签',
      NoteTagOperation.replace => '替换全部标签',
    };
    return NoteSheet(
      title: label,
      subtitle: '修改已选的 ${widget.count} 则笔记',
      content: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.operation == NoteTagOperation.replace)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Text('这会清空所选笔记原有的全部标签，并替换为下方标签。'),
              ),
            NoteTagField(controller: _input, suggestions: widget.recentTags),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, parseNoteTags(_input.text)),
          child: Text(label),
        ),
      ],
    );
  }
}
