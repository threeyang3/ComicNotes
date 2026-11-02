import 'dart:async';
import 'dart:typed_data';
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
export 'note_previews.dart';

List<NoteGalleryItem> galleryNotes(
  LibraryCatalog catalog,
  AnnotationStore store,
  String text,
) {
  final entries = {for (final e in catalog.entries) e.document.id: e};
  AnnotationQuery query(int limit) => AnnotationQuery(
    documentIds: entries.keys,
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
      .map((n) => NoteGalleryItem(entries[n.documentId]!, n))
      .toList();
}

enum _Scope { all, series, volume, page }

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
  final _checked = <AnnotationId, Annotation>{};
  GlobalKey<NoteComposerState> _editorKey = GlobalKey();
  Timer? _debounce;
  String _query = '';
  _Scope _scope = _Scope.all;
  AnnotationKind? _kind;
  final _tags = <String>{};
  AnnotationTagMatch _tagMatch = AnnotationTagMatch.all;
  AnnotationSort _sort = AnnotationSort.updatedAt;
  DocumentId? _reference;
  PageId? _referencePage;
  bool _list = false, _exporting = false, _cancelExport = false;
  int _page = 0, _total = 0;
  static const _pageSize = 48;
  List<NoteGalleryItem> _items = [];
  List<LibraryEntry> _entries = [];
  List<String> _recentTags = [];
  NoteGalleryItem? _selected;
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
      documentIds: _entries
          .where(
            (e) => switch (_scope) {
              _Scope.all => true,
              _Scope.series => e.series.id == ref?.series.id,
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
    _entries = widget.catalog.entries.toList()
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
    final byId = {for (final e in _entries) e.document.id: e};
    _items = widget.store
        .query(_filter())
        .map((n) => NoteGalleryItem(byId[n.documentId]!, n))
        .toList();
    _recentTags = widget.store.recentTags();
    if (reset && _scroll.hasClients) _scroll.jumpTo(0);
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
  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _select(NoteGalleryItem item, bool wide) async {
    if (!await _discard() || !mounted) return;
    setState(() {
      _selected = item;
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
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Wrap(
            spacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: () async {
                  if (!await _discard() || !mounted) return;
                  await widget.onRead(item.entry, item.note);
                  if (mounted) {
                    setState(() => _reload(reset: false));
                    refresh?.call();
                  }
                },
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: const Text('回到漫画'),
              ),
              IconButton(
                tooltip: '以此出处筛选',
                icon: const Icon(Icons.filter_alt_outlined, size: 18),
                onPressed: () => _change(() {
                  _setReference(item.entry, item.note);
                  _scope = _Scope.page;
                }),
              ),
              IconButton(
                tooltip: '删除',
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => _delete(item, close),
              ),
              IconButton(
                tooltip: '关闭详情',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () async {
                  if (await _discard() && mounted) close();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: NoteComposer(
            key: _editorKey,
            note: item.note,
            recentTags: _recentTags,
            source: '${item.entry.series.title}\n${_caption(item)}',
            preview: item.note.kind == AnnotationKind.bookmark
                ? null
                : _preview(item, full: true),
            onSave: (note) async {
              _service.update(note, body: note.body, tags: note.tags);
            },
            onCancel: close,
            onSaved: (note) {
              setState(() {
                _selected = NoteGalleryItem(item.entry, note);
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
          message: '截图和笔记可撤销恢复。',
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
          content: const Text('已删除笔记'),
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

  Future<void> _batch(NoteTagOperation operation) async {
    if (!await _discard() || !mounted) return;
    final tags = await showDialog<List<String>>(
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
        if (_selected case final item?) {
          final latest = widget.store
              .query(AnnotationQuery(annotationIds: [item.note.id], limit: 1))
              .firstOrNull;
          if (latest != null) {
            _selected = NoteGalleryItem(item.entry, latest);
            _editorKey = GlobalKey();
          }
        }
        _reload(reset: false);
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
          return Image.memory(
            snapshot.data!,
            fit: BoxFit.contain,
            cacheWidth: full ? 1400 : 400,
          );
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

  Widget _filters() {
    final available = {..._tags, ..._recentTags}.toList()..sort();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('筛选笔记', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 16),
          DropdownButtonFormField<_Scope>(
            key: ValueKey('scope-$_scope'),
            initialValue: _scope,
            decoration: const InputDecoration(labelText: '来源范围'),
            items: [
              for (final s in _Scope.values)
                DropdownMenuItem(
                  value: s,
                  child: Text(switch (s) {
                    _Scope.all => '全部',
                    _Scope.series => '当前作品',
                    _Scope.volume => '当前卷',
                    _Scope.page => '当前页',
                  }),
                ),
            ],
            onChanged: (v) {
              if (v != null) _change(() => _scope = v);
            },
          ),
          if (_scope != _Scope.all) ...[
            const SizedBox(height: 16),
            DropdownButtonFormField<DocumentId>(
              key: ValueKey('reference-$_reference'),
              initialValue: _reference,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '参考出处'),
              items: [
                for (final e in _entries)
                  DropdownMenuItem(
                    value: e.document.id,
                    child: Text(
                      '${e.series.title} / ${e.publication.title}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) {
                if (v != null) {
                  _change(
                    () => _setReference(
                      _entries.firstWhere((e) => e.document.id == v),
                    ),
                  );
                }
              },
            ),
            if (_scope == _Scope.page) ...[
              const SizedBox(height: 12),
              if (_reference != null &&
                  widget.catalog.pagesForDocument(_reference!).isNotEmpty)
                DropdownButtonFormField<PageId>(
                  key: ValueKey('page-$_referencePage'),
                  initialValue:
                      widget.catalog
                          .pagesForDocument(_reference!)
                          .any((page) => page.id == _referencePage)
                      ? _referencePage
                      : null,
                  decoration: const InputDecoration(labelText: '页面'),
                  items: [
                    for (final p in widget.catalog.pagesForDocument(
                      _reference!,
                    ))
                      DropdownMenuItem(
                        value: p.id,
                        child: Text('第 ${p.pageIndex + 1} 页'),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) _change(() => _referencePage = v);
                  },
                )
              else
                const Text('在笔记详情中点击「以此出处筛选」可指定页面。'),
            ],
          ],
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: ValueKey('kind-$_kind'),
            initialValue: _kind?.name ?? 'all',
            decoration: const InputDecoration(labelText: '内容类型'),
            items: const [
              DropdownMenuItem(value: 'all', child: Text('全部类型')),
              DropdownMenuItem(value: 'region', child: Text('区域摘录')),
              DropdownMenuItem(value: 'pageNote', child: Text('整页笔记')),
              DropdownMenuItem(value: 'bookmark', child: Text('页面书签')),
            ],
            onChanged: (v) => _change(
              () => _kind = v == null || v == 'all'
                  ? null
                  : AnnotationKind.values.byName(v),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<AnnotationSort>(
            key: ValueKey('sort-$_sort'),
            initialValue: _sort,
            decoration: const InputDecoration(labelText: '排序'),
            items: [
              for (final v in AnnotationSort.values)
                DropdownMenuItem(
                  value: v,
                  child: Text(switch (v) {
                    AnnotationSort.updatedAt => '最近更新',
                    AnnotationSort.createdAt => '最近创建',
                    AnnotationSort.readingOrder => '作品内阅读顺序',
                  }),
                ),
            ],
            onChanged: (v) {
              if (v != null) _change(() => _sort = v);
            },
          ),
          const SizedBox(height: 24),
          Text('标签', style: Theme.of(context).textTheme.titleSmall),
          TextField(
            controller: _filterTags,
            onSubmitted: (_) => _addFilterTags(),
            decoration: InputDecoration(
              hintText: '输入标签筛选',
              suffixIcon: IconButton(
                tooltip: '添加筛选标签',
                onPressed: _addFilterTags,
                icon: const Icon(Icons.add, size: 18),
              ),
            ),
          ),
          DropdownButton<AnnotationTagMatch>(
            value: _tagMatch,
            isExpanded: true,
            items: const [
              DropdownMenuItem(
                value: AnnotationTagMatch.all,
                child: Text('同时包含所有标签'),
              ),
              DropdownMenuItem(
                value: AnnotationTagMatch.any,
                child: Text('包含任意标签'),
              ),
            ],
            onChanged: (v) {
              if (v != null) _change(() => _tagMatch = v);
            },
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final tag in available)
                FilterChip(
                  label: Text(tag),
                  backgroundColor: Theme.of(
                    context,
                  ).colorScheme.surfaceContainerHighest,
                  selectedColor: Theme.of(context).colorScheme.primaryContainer,
                  labelStyle: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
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
          if (available.isEmpty) const Text('创建或编辑笔记时添加标签。'),
          TextButton(
            onPressed: () => _change(() {
              _debounce?.cancel();
              _tags.clear();
              _scope = _Scope.all;
              _kind = null;
              _sort = AnnotationSort.updatedAt;
              _tagMatch = AnnotationTagMatch.all;
              _query = '';
              _search.clear();
            }),
            child: const Text('清除筛选'),
          ),
        ],
      ),
    );
  }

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
          style: const TextStyle(fontSize: 14, height: 1.4),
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
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _select(item, wide),
        child: _list
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    check,
                    SizedBox(width: 76, height: 76, child: _preview(item)),
                    const SizedBox(width: 12),
                    Expanded(child: caption),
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
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: ColoredBox(
                              color: colors.surfaceContainerHighest,
                              child: _preview(item),
                            ),
                          ),
                          Positioned(top: 0, left: 0, child: check),
                        ],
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

  Widget _results(bool wide) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('$_total 则笔记'),
            if (_items.isNotEmpty)
              TextButton(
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
              PopupMenuButton<NoteTagOperation>(
                tooltip: '批量标签',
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
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('批量标签'),
                ),
              ),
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
                      ? '还没有笔记\n阅读时框选画面，收藏你的想法。'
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
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, local) {
          _filtersRefresh = local;
          return Dialog(
            child: SizedBox(
              width: 320,
              height: (MediaQuery.sizeOf(context).height - 80).clamp(220, 620),
              child: Column(
                children: [
                  Expanded(child: _filters()),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    _filtersRefresh = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 1050,
          filters = constraints.maxWidth >= 800;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '笔记工作区',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: constraints.maxWidth < 450
                          ? constraints.maxWidth - 40
                          : 280,
                      child: TextField(
                        key: const ValueKey('note-search'),
                        controller: _search,
                        onChanged: (v) {
                          _debounce?.cancel();
                          _debounce = Timer(
                            const Duration(milliseconds: 180),
                            () => _change(() => _query = v),
                          );
                        },
                        decoration: const InputDecoration(
                          hintText: '搜索笔记、漫画或标签',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    if (!filters)
                      OutlinedButton.icon(
                        onPressed: _showFilters,
                        icon: const Icon(Icons.filter_alt_outlined),
                        label: const Text('筛选'),
                      ),
                    IconButton(
                      tooltip: _list ? '切换图库' : '切换列表',
                      onPressed: () => setState(() => _list = !_list),
                      icon: Icon(
                        _list ? Icons.grid_view : Icons.view_list_outlined,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _exporting || _total == 0
                          ? null
                          : () => _export(
                              widget.store
                                  .query(_filter(offset: 0, limit: _total))
                                  .map(
                                    (n) => NoteGalleryItem(
                                      _entries.firstWhere(
                                        (e) => e.document.id == n.documentId,
                                      ),
                                      n,
                                    ),
                                  )
                                  .toList(),
                            ),
                      icon: const Icon(Icons.file_download_outlined),
                      label: Text(_exporting ? '正在导出…' : '导出当前结果（$_total）'),
                    ),
                    if (_exporting)
                      TextButton(
                        onPressed: () => setState(() => _cancelExport = true),
                        child: const Text('取消导出'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (filters) ...[
                        SizedBox(width: 200, child: _filters()),
                        const VerticalDivider(width: 1),
                      ],
                      Expanded(child: _results(wide)),
                      if (wide && _inlineDetail && _selected != null)
                        const SizedBox(width: 351),
                    ],
                  ),
                ),
                // Keep one editor mounted while crossing window breakpoints.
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
      );
    },
  );

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _filterTags.dispose();
    _scroll.dispose();
    _thumbnails.dispose();
    super.dispose();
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
    return CNDialog(
      title: Text('$label · ${widget.count} 则笔记'),
      content: SizedBox(
        width: 420,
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
