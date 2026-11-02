import 'shelf_management.dart';
import 'shelf_filter.dart';
import 'single_book_view.dart';
import 'document_edition_editor.dart';
import '../discovery/comic_discovery.dart';
import 'series_detail_header.dart';
import 'shelf_grid.dart';
import 'series_cover.dart';
import 'resizable_sidebar.dart';
import '../notes/note_attachments.dart';
import '../sources/remote_preparation_controller.dart';
import 'series_editor.dart';
import 'package:flutter/services.dart';
import 'import_title.dart';
import '../documents/local_document_factory.dart';
import 'dart:io';
import '../covers/cover_cache.dart';
import '../covers/comic_cover.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../offline/offline_actions.dart';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import '../reader/reader_launcher.dart';
import '../notes/notes_gallery.dart';
import '../notes/note_source_link.dart';
import '../notes/note_source_links.dart';
import '../backup/backup_sheet.dart';
import '../backup/library_backup.dart';
import '../reader/reader_preferences_store.dart';
import '../sources/sources_controller.dart';
import '../sources/sources_screen.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

class LibraryScreen extends StatefulWidget {
  LibraryScreen({
    super.key,
    required this.catalog,
    AnnotationStore? annotationStore,
    this.documentsDirectory,
    this.selectCbzPath,
    this.importCbz,
    required this.openDocument,
    this.sources,
    this.offline,
    this.preparations,
    this.onAccounts,
  }) : annotationStore = annotationStore ?? MemoryAnnotationStore();

  final VoidCallback? onAccounts;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String? documentsDirectory;
  final Future<String?> Function()? selectCbzPath;
  final Future<ImportedComicDocument> Function(String, String, DocumentId)?
  importCbz;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final SourcesController? sources;
  final OfflineCoordinator? offline;
  final RemotePreparationController? preparations;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final LibraryCatalog _catalog = widget.catalog;
  late final _readerPreferences = ReaderPreferencesStore(
    file: widget.documentsDirectory == null
        ? null
        : File(
            p.join(
              p.dirname(widget.documentsDirectory!),
              'reader-preferences.json',
            ),
          ),
  );
  String _filter = '全部';
  final _notesKey = GlobalKey<NotesGalleryState>();
  bool _opening = false;
  bool _listView = false;
  bool _singleBooks = false;
  _LibrarySort _sort = _LibrarySort.recentRead;
  _VolumeSort _volumeSort = _VolumeSort.numberAscending;
  double _coverWidth = 160;
  int _navigation = 0;
  late final CoverCache? _covers =
      widget.preparations?.covers ??
      (widget.documentsDirectory == null
          ? null
          : CoverCache(
              directory: p.join(
                p.dirname(widget.documentsDirectory!),
                'covers',
              ),
              openDocument: widget.openDocument,
            ));

  static const _menu = MethodChannel('comicnotes/menu');
  late final _sourceLinks = NoteSourceLinks(onOpen: _openSourceUrl);
  int _sourceRequest = 0;
  @override
  void initState() {
    super.initState();
    widget.preparations?.addListener(_refreshPreparation);
    widget.sources?.discovery?.addListener(_refreshPreparation);
    _menu.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'importComic') {
        Navigator.of(context).popUntil((route) => route.isFirst);
        await _importCbz();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sourceLinks.start();
    });
  }

  void _refreshPreparation() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sourceLinks.dispose();
    _menu.setMethodCallHandler(null);
    widget.preparations?.removeListener(_refreshPreparation);
    widget.sources?.discovery?.removeListener(_refreshPreparation);
    if (widget.preparations == null) _covers?.dispose();
    super.dispose();
  }

  void _selectSection(String value) async {
    if (_filter == '笔记' && value != '笔记') {
      if (!(await _notesKey.currentState?.confirmLeave() ?? true) || !mounted) {
        return;
      }
    }
    // Navigation intent is synchronous; disposal happens in a later frame.
    ++_navigation;
    if (_filter == '网盘来源') widget.sources?.leave();
    setState(() {
      _filter = value;
      if (value == '最近阅读') _sort = _LibrarySort.recentRead;
      _opening = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final navigation = _navigation;
    Shelf? selectedShelf;
    for (final shelf in _catalog.shelves) {
      if ('shelf:${shelf.id.value}' == _filter) selectedShelf = shelf;
    }
    final tagsBySeries = <String, Set<String>>{
      for (final summary in _catalog.seriesSummaries)
        summary.series.id.value: {
          for (final tag
              in (widget.sources?.discovery?.store.metadata(
                        summary.series.id.value,
                      )?['tags']
                      as List? ??
                  []))
            if (tag is String && tag.trim().isNotEmpty) tag.trim(),
        },
    };
    final tags = tagsBySeries.values.expand((tags) => tags).toSet().toList()
      ..sort();
    final entries = filterLibraryEntries(
      selectedShelf == null
          ? _catalog.entries
          : _catalog.entriesOnShelf(selectedShelf.id),
      _filter,
      tagsBySeries: tagsBySeries,
    );
    entries.sort((a, b) {
      int order;
      switch (_sort) {
        case _LibrarySort.title:
          order = a.series.title.compareTo(b.series.title);
          if (order == 0) {
            order = a.publication.sortOrder.compareTo(b.publication.sortOrder);
          }
          if (order == 0) {
            order = a.publication.title.compareTo(b.publication.title);
          }
        case _LibrarySort.recentAdded:
          order = b.document.createdAt.compareTo(a.document.createdAt);
        case _LibrarySort.recentRead:
          final ar = a.progress?.updatedAt;
          final br = b.progress?.updatedAt;
          order = ar == null && br == null
              ? b.document.createdAt.compareTo(a.document.createdAt)
              : ar == null
              ? 1
              : br == null
              ? -1
              : br.compareTo(ar);
      }
      return order != 0
          ? order
          : a.document.id.value.compareTo(b.document.id.value);
    });
    final visibleSeries = summarizeSeries(entries);

    visibleSeries.sort((a, b) {
      int compared;
      switch (_sort) {
        case _LibrarySort.title:
          compared = a.series.title.toLowerCase().compareTo(
            b.series.title.toLowerCase(),
          );
        case _LibrarySort.recentAdded:
          compared = _addedAt(b).compareTo(_addedAt(a));
        case _LibrarySort.recentRead:
          final aRead = a.lastRead?.progress?.updatedAt;
          final bRead = b.lastRead?.progress?.updatedAt;
          compared = aRead == null && bRead == null
              ? _addedAt(b).compareTo(_addedAt(a))
              : aRead == null
              ? 1
              : bRead == null
              ? -1
              : bRead.compareTo(aRead);
      }
      return compared != 0
          ? compared
          : a.series.id.value.compareTo(b.series.id.value);
    });

    return Scaffold(
      body: Row(
        children: [
          ResizableSidebar(
            preferencesFile: widget.documentsDirectory == null
                ? null
                : File(
                    p.join(
                      p.dirname(widget.documentsDirectory!),
                      'sidebar-width.txt',
                    ),
                  ),
            builder: (width) => _LibraryRail(
              width: width,
              selected: _filter,
              onSelected: _selectSection,
              onSources: widget.sources == null
                  ? null
                  : () => _selectSection('网盘来源'),
              onAccounts: widget.onAccounts,
              onBackup: widget.documentsDirectory == null
                  ? null
                  : () => showBackupPanel(
                      context,
                      LibraryBackup(p.dirname(widget.documentsDirectory!)),
                      () => widget.offline?.active != null,
                    ),
              onAdd: _addPublication,
              onImport: _importCbz,
              tags: tags,
              shelves: _catalog.shelves,
              onCreateShelf: _createShelf,
              onRenameShelf: (shelf) async {
                await renameLibraryShelf(context, _catalog, shelf);
                if (mounted) setState(() {});
              },
              onMoveShelf: (shelf, offset) {
                _catalog.moveShelf(shelf.id, offset);
                setState(() {});
              },
              onDeleteShelf: (shelf) {
                _catalog.deleteShelf(shelf.id);
                setState(() {
                  if (_filter == 'shelf:${shelf.id.value}') {
                    _filter = '全部';
                  }
                });
              },
            ),
          ),
          Expanded(
            child: _filter == '笔记'
                ? NotesGallery(
                    key: _notesKey,
                    catalog: _catalog,
                    store: widget.annotationStore,
                    attachments: _noteAttachments,
                    openDocument: widget.openDocument,
                    onRead: (entry, note) =>
                        _openEntry(entry, targetAnnotation: note),
                  )
                : _filter == '网盘来源' && widget.sources != null
                ? SourcesScreen(
                    controller: widget.sources!,
                    onAccounts: widget.onAccounts,
                    onShow: (entry) {
                      if (!mounted ||
                          navigation != _navigation ||
                          _filter != '网盘来源') {
                        return;
                      }
                      _selectSection('全部');
                      final summary = _catalog.seriesSummaries.firstWhere(
                        (s) => s.series.id == entry.series.id,
                      );
                      _showSeries(summary);
                    },
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _LibraryHeader(
                        title:
                            selectedShelf?.title ??
                            (_filter.startsWith('tag:')
                                ? _filter.substring(4)
                                : _filter),
                        onBatch: () async {
                          await Navigator.of(context).push<bool>(
                            MaterialPageRoute(
                              builder: (_) => ShelfBatchScreen(
                                catalog: _catalog,
                                entries: entries,
                                singleBooks: _singleBooks,
                                currentShelf: selectedShelf,
                              ),
                            ),
                          );
                          if (mounted) setState(() {});
                        },
                        count: _singleBooks
                            ? entries.length
                            : visibleSeries.length,
                        singleBooks: _singleBooks,
                        onToggleUnit: () =>
                            setState(() => _singleBooks = !_singleBooks),
                        listView: _listView,
                        sort: _sort,
                        coverWidth: _coverWidth,
                        onToggleView: () =>
                            setState(() => _listView = !_listView),
                        onSort: (value) => setState(() => _sort = value),
                        onCoverWidth: (value) =>
                            setState(() => _coverWidth = value),
                        onAdd: _addPublication,
                        onImport: _importCbz,
                      ),
                      if (_opening)
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 6,
                          ),
                          child: Text(
                            '正在准备漫画，请稍候…',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      Expanded(
                        child: entries.isEmpty
                            ? _EmptyLibrary(
                                filtered: _filter != '全部',
                                onAdd: _addPublication,
                                onImport: _importCbz,
                              )
                            : _singleBooks
                            ? SingleBookView(
                                entries: entries,
                                listView: _listView,
                                coverWidth: _coverWidth,
                                covers: _covers,
                                onRead: _openEntry,
                                onShelves: _editBookShelves,
                                onDetails: (entry) => _showSeries(
                                  _catalog.seriesSummaries.firstWhere(
                                    (s) => s.series.id == entry.series.id,
                                  ),
                                ),
                              )
                            : _listView
                            ? _PublicationList(
                                series: visibleSeries,
                                covers: _covers,
                                onOpen: _showSeries,
                                onRead: (summary) => _openEntry(
                                  summary.lastRead ?? firstSeriesEntry(summary),
                                ),
                              )
                            : _PublicationGrid(
                                coverWidth: _coverWidth,
                                onRead: (summary) => _openEntry(
                                  summary.lastRead ?? firstSeriesEntry(summary),
                                ),
                                series: visibleSeries,
                                covers: _covers,
                                onOpen: _showSeries,
                              ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _editBookShelves(LibraryEntry entry) async {
    if (_catalog.shelves.isEmpty) {
      await _createShelf();
      if (!mounted || _catalog.shelves.isEmpty) return;
    }
    await editBookShelves(context, _catalog, entry);
    if (mounted) setState(() {});
  }

  Future<void> _showSeries(SeriesSummary summary) async {
    final navigation = ++_navigation;
    final selected = await Navigator.of(context).push<LibraryEntry>(
      PageRouteBuilder<LibraryEntry>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, animation, secondaryAnimation) =>
            StatefulBuilder(
              builder: (context, refresh) => ListenableBuilder(
                listenable: Listenable.merge([
                  widget.preparations,
                  widget.sources?.discovery,
                ]),
                builder: (context, _) => _SeriesDetailScreen(
                  discovery: widget.sources?.discovery,
                  sort: _volumeSort,
                  onSort: (value) => refresh(() => _volumeSort = value),
                  summary:
                      _catalog.seriesSummaries
                          .where((s) => s.series.id == summary.series.id)
                          .firstOrNull ??
                      summary,
                  onEdit: () async {
                    final current = _catalog.seriesSummaries
                        .firstWhere((s) => s.series.id == summary.series.id)
                        .series;
                    if (await editSeries(
                          context,
                          _catalog,
                          current,
                          onlineCover: Uri.tryParse(
                            widget.sources?.discovery?.store.metadata(
                                      current.id.value,
                                    )?['coverLocal']
                                    as String? ??
                                '',
                          ),
                        ) &&
                        context.mounted) {
                      refresh(() {});
                    }
                  },
                  onBookShelves: (entry) async {
                    await _editBookShelves(entry);
                    if (context.mounted) refresh(() {});
                  },
                  onEdition: (entry) async {
                    if (await editDocumentEdition(context, _catalog, entry) &&
                        context.mounted) {
                      refresh(() {});
                    }
                  },
                  onMove: (entry) async {
                    if (await moveToSeries(context, _catalog, entry) &&
                        context.mounted) {
                      Navigator.of(context).pop();
                    }
                  },
                  covers: _covers,
                  offline: widget.offline,
                  onOpen: (entry) => Navigator.of(context).pop(entry),
                  onContinue: summary.lastRead == null
                      ? null
                      : () => Navigator.of(context).pop(summary.lastRead),
                  shelves: _catalog.shelves,
                  seriesShelves: [
                    for (final shelf in _catalog.shelves)
                      if (_catalog
                          .seriesOnShelf(shelf.id)
                          .any((series) => series.id == summary.series.id))
                        shelf.id,
                  ],
                  onShelvesChanged: (selected) =>
                      _catalog.setSeriesShelves(summary.series.id, selected),
                ),
              ),
            ),
      ),
    );
    if (selected != null && mounted && navigation == _navigation) {
      await _openEntry(selected);
    }
    if (mounted) setState(() {});
  }

  Future<void> _createShelf() async {
    final formKey = GlobalKey<FormState>();
    var title = '';
    if (CNNativeForms.available) {
      final values = await CNNativeForms.show(
        title: '新建书架',
        inlineTitle: true,
        submit: '创建',
        fields: [
          {
            'id': 'title',
            'label': '书架名称',
            'required': true,
            'placeholder': '例如：想读的漫画',
          },
        ],
      );
      title = values?['title'] as String? ?? '';
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) {
          return CNDialog(
            title: const Text('新建书架'),
            content: Form(
              key: formKey,
              child: TextFormField(
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '书架名称',
                  hintText: '例如：想读的漫画',
                ),
                validator: (value) =>
                    value == null || value.trim().isEmpty ? '请输入书架名称' : null,
                onSaved: (value) => title = value?.trim() ?? '',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  formKey.currentState!.save();
                  Navigator.pop(context);
                },
                child: const Text('创建'),
              ),
            ],
          );
        },
      );
    }
    if (title.isEmpty) return;
    final now = DateTime.now().toUtc();
    final shelf = Shelf(
      id: ShelfId('shelf-${now.microsecondsSinceEpoch}'),
      title: title.trim(),
      sortOrder:
          _catalog.shelves.fold<int>(
            -1,
            (max, shelf) => shelf.sortOrder > max ? shelf.sortOrder : max,
          ) +
          1,
      createdAt: now,
    );
    _catalog.saveShelf(shelf);
    _selectSection('shelf:${shelf.id.value}');
  }

  Future<void> _addPublication() async {
    _PublicationDraft? draft;
    if (CNNativeForms.available) {
      final data = await CNNativeForms.show(
        title: '添加条目',
        submit: '添加到书库',
        message: '建立书目信息；阅读漫画请使用“导入漫画”。',
        fields: [
          {'id': 'series', 'label': '系列名称', 'required': true},
          {'id': 'title', 'label': '卷册名称', 'required': true},
          {'id': 'author', 'label': '作者（可选）'},
          {'id': 'pages', 'label': '页数', 'value': '1', 'positiveInteger': true},
          {
            'id': 'format',
            'label': '格式',
            'value': 'cbz',
            'options': [
              for (final format in DocumentFormat.values)
                {'value': format.name, 'label': format.name.toUpperCase()},
            ],
          },
        ],
      );
      if (data != null) {
        draft = _PublicationDraft(
          series: data['series'] as String,
          title: data['title'] as String,
          author: data['author'] as String,
          pageCount: int.parse(data['pages'] as String),
          format: DocumentFormat.values.byName(data['format'] as String),
        );
      }
    } else {
      draft = await showDialog<_PublicationDraft>(
        context: context,
        builder: (_) => const _AddPublicationDialog(),
      );
    }
    final values = draft;
    if (values == null) return;

    final now = DateTime.now().toUtc();
    final matchingEntries = _catalog.entries.where(
      (entry) =>
          entry.series.title.toLowerCase() == values.series.toLowerCase(),
    );
    final series = matchingEntries.isEmpty
        ? Series(
            id: SeriesId('series-${now.microsecondsSinceEpoch}'),
            title: values.series,
            author: values.author.isEmpty ? null : values.author,
          )
        : matchingEntries.first.series;
    final publicationId = PublicationId(
      'publication-${now.microsecondsSinceEpoch}',
    );
    _catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: publicationId,
          seriesId: series.id,
          title: values.title,
        ),
        document: Document(
          id: DocumentId('document-${now.microsecondsSinceEpoch}'),
          format: values.format,
          title: values.title,
          pageCount: values.pageCount,
          createdAt: now,
        ),
      ),
    );
    _selectSection('全部');
  }

  Future<void> _importCbz() async {
    final selectedPath = widget.selectCbzPath == null
        ? (await openFile(
            acceptedTypeGroups: const [
              XTypeGroup(
                label: '漫画与 PDF',
                extensions: ['cbz', 'pdf', 'epub', 'mobi'],
              ),
            ],
          ))?.path
        : await widget.selectCbzPath!();
    if (selectedPath == null || !mounted) return;
    final managedDirectory = widget.documentsDirectory;
    if (managedDirectory == null) {
      _showMessage('当前预览未配置漫画存储位置');
      return;
    }
    try {
      final documentId = _catalog.allocateDocumentId();
      final imported = widget.importCbz == null
          ? await LocalDocumentFactory.importCopy(
              selectedPath,
              managedDirectory,
              documentId,
            )
          : await widget.importCbz!(selectedPath, managedDirectory, documentId);
      final document = imported.document;
      if (document.id != documentId) {
        await document.close();
        throw StateError('Imported document identity does not match Catalog');
      }
      final now = DateTime.now().toUtc();
      final basename = p.basenameWithoutExtension(selectedPath);
      final title = ImportTitle.parse(basename);
      final existing = _catalog.entries.where(
        (entry) =>
            entry.series.title.trim().toLowerCase() ==
            title.series.trim().toLowerCase(),
      );
      final series = existing.isEmpty
          ? Series(
              id: SeriesId('series-${now.microsecondsSinceEpoch}'),
              title: title.series,
            )
          : existing.first.series;
      final pageCount = document.pages.length;
      final documentPath = imported.replicaLocation;
      await document.close();
      final publication = Publication(
        id: PublicationId('publication-${now.microsecondsSinceEpoch}'),
        seriesId: series.id,
        title: title.publication,
        number: title.number,
        sortOrder: title.number ?? 0,
      );
      final documentPages = document.documentPages;
      final documentFingerprint = document.fingerprint;
      _catalog.add(
        LibraryEntry(
          series: series,
          publication: publication,
          document: Document(
            id: documentId,
            format: LocalDocumentFactory.formatForPath(selectedPath),
            title: basename,
            pageCount: pageCount,
            fingerprint: documentFingerprint,
            pages: documentPages,
            createdAt: now,
          ),
          documentPages: documentPages,
          replica: DocumentReplica(
            id: DocumentReplicaId('replica-${now.microsecondsSinceEpoch}'),
            documentId: documentId,
            sourceId: const SourceId('local'),
            locator: SourceLocator(documentPath),
            kind: DocumentReplicaKind.managedLocal,
            updatedAt: now,
          ),
        ),
      );
      if (!mounted) return;
      _selectSection('全部');
      _showMessage('已导入 $pageCount 页');
    } on ComicDocumentException catch (error) {
      _showMessage(error.message);
    } on FileSystemException catch (error) {
      _showMessage('无法复制漫画：${error.message}');
    } catch (error) {
      _showMessage('导入未完成，请重试。');
    }
  }

  NoteAttachments? get _noteAttachments => widget.documentsDirectory == null
      ? null
      : NoteAttachments(
          p.join(p.dirname(widget.documentsDirectory!), 'note-attachments'),
        );

  Future<void> _openEntry(
    LibraryEntry entry, {
    Annotation? targetAnnotation,
    PageId? targetPageId,
    bool lookupOnly = false,
  }) async {
    final navigation = ++_navigation;
    await ReaderLauncher(
      preferences: _readerPreferences,
      catalog: _catalog,
      annotationStore: widget.annotationStore,
      attachments: _noteAttachments,
      openDocument: widget.openDocument,
    ).open(
      context,
      entry.document.id,
      targetAnnotation: targetAnnotation,
      targetPageId: targetPageId,
      lookupOnly: lookupOnly,
      isCurrent: () => mounted && navigation == _navigation,
      onLoading: (loading) {
        if (mounted && navigation == _navigation) {
          setState(() => _opening = loading);
        }
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _openSourceUrl(String raw) async {
    final request = ++_sourceRequest;
    late NoteSourceLink link;
    try {
      link = NoteSourceLink.parse(raw);
    } on FormatException {
      _showMessage('无法打开这个来源链接。请从 Eagle 重新点击来源。');
      return;
    }
    final entry = _catalog.entries
        .where((entry) => entry.document.id == link.documentId)
        .firstOrNull;
    if (entry == null) {
      _showMessage('这份原作不在当前漫笺资料库中。已导入 Eagle 的图片仍可查看。');
      return;
    }
    final note = widget.annotationStore
        .query(AnnotationQuery(annotationIds: [link.annotationId], limit: 1))
        .firstOrNull;
    if (note != null &&
        (note.documentId != link.documentId || note.pageId != link.pageId)) {
      _showMessage('来源链接与当前笔记不一致，未跳转到其他页面。');
      return;
    }
    if (!(await _notesKey.currentState?.confirmLeave() ?? true) ||
        !mounted ||
        request != _sourceRequest) {
      return;
    }
    final navigator = Navigator.of(context);
    final homeRoute = ModalRoute.of(context);
    if (homeRoute?.isCurrent == false) {
      if (!await navigator.maybePop() ||
          !mounted ||
          request != _sourceRequest) {
        if (mounted) _showMessage('请先保存并关闭当前编辑区，再点击来源链接。');
        return;
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || request != _sourceRequest) return;
      if (homeRoute?.isCurrent == false) {
        _showMessage('请先保存并关闭当前编辑区，再点击来源链接。');
        return;
      }
    }
    if (!mounted || request != _sourceRequest) return;
    await _openEntry(
      entry,
      targetAnnotation: note,
      targetPageId: link.pageId,
      lookupOnly: true,
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _LibraryRail extends StatelessWidget {
  const _LibraryRail({
    required this.width,
    this.onSources,
    this.onAccounts,
    this.onBackup,
    required this.selected,
    required this.onSelected,
    required this.onAdd,
    required this.onImport,
    required this.shelves,
    required this.onCreateShelf,
    required this.onDeleteShelf,
    required this.onRenameShelf,
    required this.onMoveShelf,
    required this.tags,
  });

  final double width;
  final VoidCallback? onSources, onAccounts, onBackup;
  final String selected;
  final ValueChanged<String> onSelected;
  final VoidCallback onAdd;
  final VoidCallback onImport;
  final List<String> tags;
  final List<Shelf> shelves;
  final VoidCallback onCreateShelf;
  final ValueChanged<Shelf> onDeleteShelf, onRenameShelf;
  final void Function(Shelf, int) onMoveShelf;

  @override
  Widget build(BuildContext context) {
    const sections = ['全部', '笔记'];
    return CNSidebar(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CNSidebarSection(
                    title: '书库',
                    children: [
                      for (final section in sections)
                        CNSidebarItem(
                          label: section,
                          icon: switch (section) {
                            '正在阅读' => CupertinoIcons.book,
                            '未读' => CupertinoIcons.bookmark,
                            '笔记' => CupertinoIcons.square_grid_2x2,
                            _ => CupertinoIcons.square_stack_3d_up,
                          },
                          selected: selected == section,
                          onTap: () => onSelected(section),
                        ),
                      if (onSources != null)
                        CNSidebarItem(
                          label: '网盘来源',
                          icon: CupertinoIcons.cloud,
                          selected: selected == '网盘来源',
                          onTap: onSources!,
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  CNSidebarSection(
                    title: '智能书架',
                    children: [
                      for (final label in ['最近阅读', '正在阅读', '未读', '已读完'])
                        CNSidebarItem(
                          label: label,
                          icon: label == '最近阅读'
                              ? CupertinoIcons.clock
                              : CupertinoIcons.book,
                          selected: selected == label,
                          onTap: () => onSelected(label),
                        ),
                      ListTileTheme(
                        minLeadingWidth: 18,
                        horizontalTitleGap: 9,
                        child: ExpansionTile(
                          dense: true,
                          minTileHeight: 32,
                          visualDensity: const VisualDensity(vertical: -2),
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: CNSpace.xs,
                          ),
                          iconColor: CNPalette.of(context).textSecondary,
                          collapsedIconColor: CNPalette.of(
                            context,
                          ).textSecondary,
                          shape: const RoundedRectangleBorder(
                            borderRadius: CNRadius.item,
                          ),
                          collapsedShape: const RoundedRectangleBorder(
                            borderRadius: CNRadius.item,
                          ),
                          leading: Icon(
                            CupertinoIcons.tag,
                            size: 17,
                            color: CNPalette.of(context).textSecondary,
                          ),
                          title: Text(
                            '题材标签',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          initiallyExpanded: selected.startsWith('tag:'),
                          children: [
                            if (tags.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text(
                                  '匹配 Bangumi 作品后，题材标签会显示在这里。',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            for (final tag in tags)
                              CNSidebarItem(
                                label: tag,
                                icon: CupertinoIcons.tag,
                                selected: selected == 'tag:$tag',
                                onTap: () => onSelected('tag:$tag'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  CNSidebarSection(
                    title: '我的书架',
                    children: [
                      for (final shelf in shelves)
                        CNSidebarItem(
                          label: shelf.title,
                          icon: CupertinoIcons.list_bullet,
                          selected: selected == 'shelf:${shelf.id.value}',
                          onTap: () => onSelected('shelf:${shelf.id.value}'),
                          trailing: PopupMenuButton<String>(
                            tooltip: '管理书架',
                            icon: const Icon(CupertinoIcons.ellipsis, size: 14),
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'rename',
                                child: Text('重命名书架'),
                              ),
                              PopupMenuItem(
                                value: 'up',
                                enabled: shelves.first.id != shelf.id,
                                child: const Text('上移'),
                              ),
                              PopupMenuItem(
                                value: 'down',
                                enabled: shelves.last.id != shelf.id,
                                child: const Text('下移'),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('删除书架'),
                              ),
                            ],
                            onSelected: (value) {
                              if (value == 'rename') onRenameShelf(shelf);
                              if (value == 'up') onMoveShelf(shelf, -1);
                              if (value == 'down') onMoveShelf(shelf, 1);
                              if (value == 'delete') onDeleteShelf(shelf);
                            },
                          ),
                        ),
                      CNSidebarItem(
                        label: '新建书架',
                        icon: CupertinoIcons.plus,
                        selected: false,
                        onTap: onCreateShelf,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (onBackup != null)
            CNSidebarItem(
              label: '备份与恢复',
              icon: CupertinoIcons.arrow_clockwise,
              selected: false,
              onTap: onBackup!,
            ),
          if (onAccounts != null) ...[
            const SizedBox(height: 12),
            CNSidebarItem(
              label: '来源账号',
              icon: CupertinoIcons.person_crop_circle,
              selected: false,
              onTap: onAccounts!,
            ),
          ],
        ],
      ),
    );
  }
}

enum _LibrarySort { recentRead, recentAdded, title }

DateTime _addedAt(SeriesSummary summary) => summary.documents
    .map((entry) => entry.document.createdAt)
    .reduce((a, b) => a.isAfter(b) ? a : b);

String _sortLabel(_LibrarySort sort) => switch (sort) {
  _LibrarySort.recentRead => '最近阅读',
  _LibrarySort.recentAdded => '最近添加',
  _LibrarySort.title => '书名',
};

class _LibraryHeader extends StatelessWidget {
  const _LibraryHeader({
    required this.title,
    required this.count,
    required this.listView,
    required this.sort,
    required this.coverWidth,
    required this.onToggleView,
    required this.singleBooks,
    required this.onToggleUnit,
    required this.onBatch,
    required this.onSort,
    required this.onCoverWidth,
    required this.onAdd,
    required this.onImport,
  });
  final String title;
  final int count;
  final bool listView;
  final bool singleBooks;
  final VoidCallback onToggleUnit, onBatch;
  final _LibrarySort sort;
  final double coverWidth;
  final VoidCallback onToggleView, onAdd, onImport;
  final ValueChanged<_LibrarySort> onSort;
  final ValueChanged<double> onCoverWidth;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 12, 24, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CNGlass(
              radius: 20,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '批量管理漫画',
                    onPressed: onBatch,
                    icon: const Icon(CupertinoIcons.checkmark_circle),
                  ),
                  IconButton(
                    tooltip: '导入漫画',
                    onPressed: onImport,
                    icon: const Icon(CupertinoIcons.plus),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '书库选项',
                    icon: const Icon(CupertinoIcons.ellipsis),
                    onSelected: (value) {
                      if (value == 'view') onToggleView();
                      if (value == 'unit') onToggleUnit();
                      if (value == 'add') onAdd();
                      if (value.startsWith('sort:')) {
                        onSort(_LibrarySort.values.byName(value.substring(5)));
                      }
                      if (value.startsWith('size:')) {
                        onCoverWidth(double.parse(value.substring(5)));
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'unit',
                        height: 30,
                        child: Text(singleBooks ? '按系列呈现' : '按单本呈现'),
                      ),
                      PopupMenuItem(
                        value: 'view',
                        height: 30,
                        child: Text(listView ? '切换网格' : '切换列表'),
                      ),
                      const PopupMenuDivider(height: 8),
                      for (final value in _LibrarySort.values)
                        CNCheckedMenuItem(
                          value: 'sort:${value.name}',
                          checked: value == sort,
                          child: Text(_sortLabel(value)),
                        ),
                      if (!listView) ...[
                        const PopupMenuDivider(height: 8),
                        for (final size in <double, String>{
                          128: '小',
                          160: '中',
                          200: '大',
                        }.entries)
                          CNCheckedMenuItem(
                            value: 'size:${size.key}',
                            checked: coverWidth == size.key,
                            child: Text('封面尺寸：${size.value}'),
                          ),
                      ],
                      const PopupMenuDivider(height: 8),
                      const PopupMenuItem(
                        value: 'add',
                        height: 30,
                        child: Text('手动添加条目…'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.displaySmall!.copyWith(
            fontSize: 28,
            letterSpacing: 0,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('系列'),
              selected: !singleBooks,
              onSelected: (_) {
                if (singleBooks) onToggleUnit();
              },
            ),
            ChoiceChip(
              label: const Text('单本'),
              selected: singleBooks,
              onSelected: (_) {
                if (!singleBooks) onToggleUnit();
              },
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          singleBooks ? '$count 本漫画' : '$count 个系列',
          style: Theme.of(
            context,
          ).textTheme.labelMedium!.copyWith(fontWeight: FontWeight.w400),
        ),
      ],
    ),
  );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({
    required this.onAdd,
    required this.onImport,
    this.filtered = false,
  });

  final bool filtered;

  final VoidCallback onAdd;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) => CNEmptyState(
    icon: const Icon(
      Icons.auto_stories_outlined,
      size: 38,
      color: CNColors.accent,
    ),
    title: filtered ? '这个书架还没有漫画' : '把喜欢的漫画放进书库',
    description: filtered
        ? '书架只展示符合条件或手动加入的漫画，全部漫画仍在书库中。'
        : '导入漫画，继续阅读，并留下你的想法。',
    primaryAction: FilledButton.icon(
      onPressed: onImport,
      icon: const Icon(CupertinoIcons.square_arrow_down, size: 18),
      label: const Text('导入漫画'),
    ),
  );
}

class _PublicationGrid extends StatelessWidget {
  const _PublicationGrid({
    required this.series,
    required this.coverWidth,
    required this.onRead,
    required this.onOpen,
    this.covers,
  });
  final CoverCache? covers;
  final double coverWidth;
  final ValueChanged<SeriesSummary> onRead;

  final List<SeriesSummary> series;
  final ValueChanged<SeriesSummary> onOpen;

  @override
  Widget build(BuildContext context) => ShelfGrid(
    coverWidth: coverWidth,
    itemCount: series.length,
    itemBuilder: (context, index) => _PublicationTile(
      key: ValueKey(series[index].series.id.value),
      summary: series[index],
      covers: covers,
      onOpen: () => onOpen(series[index]),
      onRead: () => onRead(series[index]),
    ),
  );
}

class _PublicationTile extends StatelessWidget {
  const _PublicationTile({
    super.key,
    required this.summary,
    required this.onOpen,
    required this.onRead,
    this.covers,
  });
  final CoverCache? covers;

  final SeriesSummary summary;
  final VoidCallback onOpen;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    final primary = seriesCoverEntry(summary);
    final progress = summary.lastRead?.progress;
    return GestureDetector(
      onSecondaryTapDown: (details) =>
          _showSeriesMenu(context, details.globalPosition, onOpen, onRead),
      child: CNPosterCard(
        alignMetadata: true,
        trailing: SizedBox(
          width: 24,
          height: 24,
          child: PopupMenuButton<String>(
            tooltip: '更多操作',
            padding: EdgeInsets.zero,
            icon: const Icon(CupertinoIcons.ellipsis, size: 16),
            itemBuilder: (_) => _seriesMenuItems(),
            onSelected: (value) => value == 'read' ? onRead() : onOpen(),
          ),
        ),
        cover: ComicCover(
          document: primary.document,
          title: summary.series.title,
          seriesCover: summary.series.coverUri,
          cache: covers,
        ),
        title: summary.series.title,
        subtitle: progress == null
            ? '${summary.publicationCount} 卷 · 未读'
            : '${summary.publicationCount} 卷 · 已读 ${(summary.progress * 100).round()}%',
        placeholderSeed: summary.series.id.value,
        semanticLabel: '${summary.series.title}，${summary.publicationCount} 卷',
        onTap: onOpen,
      ),
    );
  }
}

List<PopupMenuEntry<String>> _seriesMenuItems() => const [
  PopupMenuItem(height: 32, value: 'read', child: Text('打开阅读')),
  PopupMenuItem(height: 32, value: 'details', child: Text('查看卷册与书架')),
];

Future<void> _showSeriesMenu(
  BuildContext context,
  Offset point,
  VoidCallback onOpen,
  VoidCallback onRead,
) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final local = overlay.globalToLocal(point);
  final value = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(local.dx, local.dy, 0, 0),
      Offset.zero & overlay.size,
    ),
    items: _seriesMenuItems(),
  );
  if (!context.mounted) return;
  if (value == 'read') onRead();
  if (value == 'details') onOpen();
}

class _PublicationList extends StatelessWidget {
  const _PublicationList({
    required this.series,
    required this.onOpen,
    required this.onRead,
    this.covers,
  });
  final List<SeriesSummary> series;
  final CoverCache? covers;
  final ValueChanged<SeriesSummary> onOpen;
  final ValueChanged<SeriesSummary> onRead;
  @override
  Widget build(BuildContext context) => ListView.separated(
    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
    itemCount: series.length,
    separatorBuilder: (_, _) => const Divider(height: 1),
    itemBuilder: (context, index) {
      final summary = series[index];
      final primary = seriesCoverEntry(summary);
      return GestureDetector(
        onSecondaryTapDown: (details) => _showSeriesMenu(
          context,
          details.globalPosition,
          () => onOpen(summary),
          () => onRead(summary),
        ),
        child: ListTile(
          key: ValueKey('series-row-${summary.series.id.value}'),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 8,
          ),
          minTileHeight: 96,
          leading: SizedBox(
            width: 48,
            height: 72,
            child: ComicCover(
              document: primary.document,
              title: summary.series.title,
              seriesCover: summary.series.coverUri,
              cache: covers,
            ),
          ),
          title: Text(
            summary.series.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${summary.publicationCount} 卷 · ${summary.lastRead == null ? '未读' : '已读 ${(summary.progress * 100).round()}%'}',
          ),
          onTap: () => onOpen(summary),
          trailing: PopupMenuButton<String>(
            tooltip: '更多操作',
            itemBuilder: (_) => _seriesMenuItems(),
            onSelected: (value) =>
                value == 'read' ? onRead(summary) : onOpen(summary),
          ),
        ),
      );
    },
  );
}

enum _VolumeSort {
  numberAscending('卷号升序'),
  numberDescending('卷号降序'),
  recentRead('最近阅读'),
  recentAdded('最近添加'),
  filename('文件名');

  const _VolumeSort(this.label);
  final String label;
}

int _compareSeriesVolumes(_VolumeSort sort, LibraryEntry a, LibraryEntry b) {
  final aTitle = a.document.title ?? a.publication.title;
  final bTitle = b.document.title ?? b.publication.title;
  final aNumber = a.publication.number ?? ImportTitle.parse(aTitle).number;
  final bNumber = b.publication.number ?? ImportTitle.parse(bTitle).number;
  final numberOrder = aNumber == null
      ? (bNumber == null ? 0 : 1)
      : bNumber == null
      ? -1
      : aNumber.compareTo(bNumber);
  final titleOrder = aTitle.toLowerCase().compareTo(bTitle.toLowerCase());
  final aRead = a.progress?.updatedAt;
  final bRead = b.progress?.updatedAt;
  final order = switch (sort) {
    _VolumeSort.numberAscending => numberOrder,
    _VolumeSort.numberDescending =>
      aNumber == null || bNumber == null ? numberOrder : -numberOrder,
    _VolumeSort.recentRead =>
      aRead == null
          ? (bRead == null ? 0 : 1)
          : bRead == null
          ? -1
          : bRead.compareTo(aRead),
    _VolumeSort.recentAdded => b.document.createdAt.compareTo(
      a.document.createdAt,
    ),
    _VolumeSort.filename => titleOrder,
  };
  if (order != 0) return order;
  if (numberOrder != 0) return numberOrder;
  if (titleOrder != 0) return titleOrder;
  return a.document.id.value.compareTo(b.document.id.value);
}

class _SeriesDetailScreen extends StatelessWidget {
  final ComicDiscovery? discovery;
  final CoverCache? covers;
  final OfflineCoordinator? offline;
  const _SeriesDetailScreen({
    this.discovery,
    this.covers,
    this.offline,
    required this.summary,
    required this.sort,
    required this.onSort,
    required this.onOpen,
    this.onContinue,
    required this.shelves,
    required this.seriesShelves,
    required this.onShelvesChanged,
    required this.onEdit,
    required this.onMove,
    required this.onEdition,
    required this.onBookShelves,
  });

  final SeriesSummary summary;
  final _VolumeSort sort;
  final ValueChanged<_VolumeSort> onSort;
  final VoidCallback onEdit;
  final ValueChanged<LibraryEntry> onMove;
  final ValueChanged<LibraryEntry> onEdition;
  final ValueChanged<LibraryEntry> onBookShelves;
  final ValueChanged<LibraryEntry> onOpen;
  final VoidCallback? onContinue;
  final List<Shelf> shelves;
  final List<ShelfId> seriesShelves;
  final ValueChanged<Set<ShelfId>> onShelvesChanged;

  @override
  Widget build(BuildContext context) {
    final documents = [...summary.documents]
      ..sort((a, b) => _compareSeriesVolumes(sort, a, b));
    final selectedShelves = seriesShelves.toSet();
    return Scaffold(
      appBar: CNGlassAppBar(
        child: AppBar(
          backgroundColor: Colors.transparent,
          actions: [
            IconButton(
              tooltip: '编辑系列',
              onPressed: onEdit,
              icon: const Icon(CupertinoIcons.pencil),
            ),
          ],
          title: Text(
            '作品详情',
            style: TextStyle(
              fontSize: 13,
              color: CNPalette.of(context).textSecondary,
            ),
          ),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: constraints.maxWidth.clamp(0, 960),
            height: constraints.maxHeight,
            child: ListView(
              children: [
                SeriesDetailHeader(
                  summary: summary,
                  covers: covers,
                  discovery: discovery,
                  onContinue: onContinue,
                ),
                if (shelves.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 20, 28, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              CupertinoIcons.bookmark,
                              size: 15,
                              color: CNPalette.of(context).accent,
                            ),
                            const SizedBox(width: 7),
                            const Text(
                              '收藏到书架',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                '整系列，包含后续新卷',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: CNPalette.of(context).textTertiary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        StatefulBuilder(
                          builder: (context, setState) => Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final shelf in shelves)
                                FilterChip(
                                  label: Text(shelf.title),
                                  selected: selectedShelves.contains(shelf.id),
                                  backgroundColor: CNPalette.of(context).hover,
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    color: selectedShelves.contains(shelf.id)
                                        ? CNPalette.of(context).accent
                                        : CNPalette.of(context).textSecondary,
                                  ),
                                  checkmarkColor: CNPalette.of(context).accent,
                                  selectedColor: CNPalette.of(
                                    context,
                                  ).accent.withValues(alpha: .16),
                                  side: BorderSide(
                                    color: CNPalette.of(context).separator,
                                  ),
                                  onSelected: (value) {
                                    final updated = {...selectedShelves};
                                    if (value) {
                                      updated.add(shelf.id);
                                    } else {
                                      updated.remove(shelf.id);
                                    }
                                    try {
                                      onShelvesChanged(updated);
                                      setState(() {
                                        selectedShelves
                                          ..clear()
                                          ..addAll(updated);
                                      });
                                    } catch (_) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text('书架操作失败，请重试。'),
                                        ),
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (summary.series.description?.trim().isNotEmpty ?? false)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 26, 28, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '作品简介',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SelectableText(
                          summary.series.description!,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.65,
                            color: CNPalette.of(context).textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 28, 28, 10),
                  child: Row(
                    children: [
                      const Text(
                        '卷册',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${summary.publicationCount}',
                        style: TextStyle(
                          fontSize: 12,
                          color: CNPalette.of(context).textSecondary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        sort.label,
                        style: TextStyle(
                          fontSize: 12,
                          color: CNPalette.of(context).textSecondary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      CNGlass(
                        background: false,
                        child: PopupMenuButton<_VolumeSort>(
                          tooltip: '卷册排序',
                          icon: const Icon(
                            CupertinoIcons.arrow_up_arrow_down,
                            size: 16,
                          ),
                          onSelected: onSort,
                          itemBuilder: (_) => [
                            for (final value in _VolumeSort.values)
                              CNCheckedMenuItem(
                                value: value,
                                checked: value == sort,
                                child: Text(value.label),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final entry in documents)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Column(
                      children: [
                        Divider(
                          height: 1,
                          indent: 78,
                          endIndent: 10,
                          color: CNPalette.of(context).separator,
                        ),
                        _SeriesVolumeRow(
                          key: ValueKey(entry.document.id),
                          entry: entry,
                          covers: covers,
                          offline: offline,
                          onOpen: () => onOpen(entry),
                          onBookShelves: () => onBookShelves(entry),
                          onEdition: () => onEdition(entry),
                          onMove: () => onMove(entry),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SeriesVolumeRow extends StatelessWidget {
  const _SeriesVolumeRow({
    super.key,
    required this.entry,
    this.covers,
    this.offline,
    required this.onOpen,
    required this.onBookShelves,
    required this.onEdition,
    required this.onMove,
  });

  final LibraryEntry entry;
  final CoverCache? covers;
  final OfflineCoordinator? offline;
  final VoidCallback onOpen;
  final VoidCallback onBookShelves;
  final VoidCallback onEdition;
  final VoidCallback onMove;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final parsed = ImportTitle.parse(
      entry.document.title ?? entry.publication.title,
    );
    final number = entry.publication.number ?? parsed.number;
    final title = number != null
        ? '第 $number 卷'
        : entry.document.title == null
        ? entry.publication.title
        : parsed.publication;
    final edition = fileEdition(entry);
    final preparing = entry.document.needsPreparation;
    final progress =
        !preparing && entry.progress != null && entry.document.pageCount > 0
        ? ((entry.progress!.pageIndex + 1) / entry.document.pageCount).clamp(
            0.0,
            1.0,
          )
        : null;
    final progressColor = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8AC7AC)
        : const Color(0xFF347C68);
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onTap: onOpen,
      hoverColor: palette.hover.withValues(alpha: .5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      minTileHeight: 106,
      minVerticalPadding: 14,
      horizontalTitleGap: 12,
      title: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              width: 52,
              height: 78,
              child: ComicCover(
                title: entry.publication.title,
                document: entry.document,
                cache: covers,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '版本：${edition ?? '未指定'}',
                  style: TextStyle(fontSize: 11, color: palette.textTertiary),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    if (progress != null) ...[
                      SizedBox(
                        width: 48,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          borderRadius: BorderRadius.circular(2),
                          color: progressColor,
                          backgroundColor: palette.progressTrack,
                          semanticsLabel: '阅读进度',
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        preparing
                            ? (entry.document.preparationError == null
                                  ? (entry.document.format == DocumentFormat.pdf
                                        ? '正在缓存 PDF 并解析 · 点击打开'
                                        : '准备页数与封面 · 点击优先打开')
                                  : '解析失败 · 点击重试')
                            : entry.progress == null
                            ? '${entry.document.pageCount} 页 · 未读'
                            : '第 ${entry.progress!.pageIndex + 1} / ${entry.document.pageCount} 页',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (offline != null && !preparing) ...[
                  const SizedBox(height: 4),
                  OfflineActions(
                    coordinator: offline!,
                    documentId: entry.document.id,
                    compact: true,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      trailing: CNGlass(
        background: false,
        child: PopupMenuButton<String>(
          key: ValueKey('volume-actions-${entry.document.id.value}'),
          tooltip: '卷册操作',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 190),
          icon: Icon(CupertinoIcons.ellipsis, size: 17, color: palette.accent),
          onSelected: (value) {
            switch (value) {
              case 'shelf':
                onBookShelves();
              case 'edition':
                onEdition();
              case 'series':
                onMove();
            }
          },
          itemBuilder: (_) => [
            for (final item in [
              ('shelf', '单本加入书架', CupertinoIcons.bookmark),
              ('edition', '设置文件版本', CupertinoIcons.doc_on_doc),
              ('series', '更改所属系列', CupertinoIcons.square_stack_3d_up),
            ])
              PopupMenuItem(
                value: item.$1,
                height: 30,
                child: Row(
                  children: [
                    Icon(item.$3, size: 14, color: palette.textSecondary),
                    const SizedBox(width: 10),
                    Text(item.$2),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PublicationDraft {
  const _PublicationDraft({
    required this.series,
    required this.title,
    required this.author,
    required this.pageCount,
    required this.format,
  });

  final String series;
  final String title;
  final String author;
  final int pageCount;
  final DocumentFormat format;
}

class _AddPublicationDialog extends StatefulWidget {
  const _AddPublicationDialog();

  @override
  State<_AddPublicationDialog> createState() => _AddPublicationDialogState();
}

class _AddPublicationDialogState extends State<_AddPublicationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _series = TextEditingController();
  final _title = TextEditingController();
  final _author = TextEditingController();
  final _pages = TextEditingController(text: '1');
  DocumentFormat _format = DocumentFormat.cbz;

  @override
  void dispose() {
    _series.dispose();
    _title.dispose();
    _author.dispose();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('添加条目'),
    content: SizedBox(
      width: 390,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_series, '系列名称'),
            const SizedBox(height: 12),
            _field(_title, '卷册名称'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _field(_author, '作者（可选）', required: false)),
                const SizedBox(width: 12),
                SizedBox(width: 98, child: _field(_pages, '页数', number: true)),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<DocumentFormat>(
              initialValue: _format,
              decoration: const InputDecoration(labelText: '格式'),
              items: DocumentFormat.values
                  .map(
                    (format) => DropdownMenuItem(
                      value: format,
                      child: Text(format.name.toUpperCase()),
                    ),
                  )
                  .toList(),
              onChanged: (format) => setState(() => _format = format!),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('添加到书库')),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = true,
    bool number = false,
  }) => TextFormField(
    controller: controller,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      if (required && (value == null || value.trim().isEmpty)) {
        return '请填写此项';
      }
      if (number && (int.tryParse(value ?? '') ?? 0) < 1) {
        return '请输入大于零的页数';
      }
      return null;
    },
  );

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      _PublicationDraft(
        series: _series.text.trim(),
        title: _title.text.trim(),
        author: _author.text.trim(),
        pageCount: int.parse(_pages.text),
        format: _format,
      ),
    );
  }
}
