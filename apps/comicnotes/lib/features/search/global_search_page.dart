import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../library/edition_tags.dart';
import '../library/publication_names.dart';
import '../notes/note_editor.dart' show noteTitle;
import '../notes/note_workspace_sources.dart' show annotationVisibilityFor;
import '../privacy/privacy_space_controller.dart';
import 'global_search_controller.dart';
import 'content_search_store.dart';

export 'global_search_controller.dart';

/// Matches library metadata without opening any comic sources.
List<LibraryEntry> searchLibraryEntries(
  Iterable<LibraryEntry> entries,
  String text, {
  Map<String, Set<String>> tagsBySeries = const {},
}) {
  final query = text.trim().toLowerCase();
  if (query.isEmpty) return const [];
  final matches = <DocumentId, LibraryEntry>{};
  for (final entry in entries) {
    final fields = [
      entry.series.title,
      entry.series.originalTitle ?? '',
      entry.series.author ?? '',
      entry.publication.title,
      publicationFullName(entry),
      entry.document.originalFilename ?? '',
      entry.document.title ?? '',
      entry.edition ?? '',
      ...?tagsBySeries[entry.series.id.value],
    ];
    if (fields.any((value) => value.toLowerCase().contains(query))) {
      matches.putIfAbsent(entry.document.id, () => entry);
    }
  }
  return matches.values.toList()..sort((a, b) {
    var comparison = a.series.title.toLowerCase().compareTo(
      b.series.title.toLowerCase(),
    );
    if (comparison == 0) {
      comparison = a.publication.sortOrder.compareTo(b.publication.sortOrder);
    }
    if (comparison == 0) {
      comparison = a.publication.title.compareTo(b.publication.title);
    }
    return comparison == 0
        ? a.document.id.value.compareTo(b.document.id.value)
        : comparison;
  });
}

class GlobalSearchField extends StatelessWidget {
  const GlobalSearchField({
    super.key,
    required this.controller,
    this.autofocus = false,
    this.compact = false,
    this.onTap,
    this.onClear,
    this.onChanged,
    this.onSubmitted,
  });

  final GlobalSearchController controller;
  final bool autofocus, compact;
  final VoidCallback? onTap, onClear;
  final ValueChanged<String>? onChanged, onSubmitted;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.field,
    builder: (context, value, _) => TextField(
      key: const ValueKey('global-search-field'),
      controller: controller.field,
      focusNode: controller.focusNode,
      autofocus: autofocus,
      textInputAction: TextInputAction.search,
      textAlignVertical: compact ? TextAlignVertical.center : null,
      style: compact ? const TextStyle(fontSize: 13) : null,
      onTap: onTap,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      decoration: cnSearchDecoration(
        context,
        hint: tr('搜索书库与笔记'),
        compact: compact,
        clearLabel: value.text.isEmpty ? tr('退出搜索') : tr('清除搜索'),
        onClear: value.text.isEmpty ? onClear : onClear ?? controller.clear,
      ),
    ),
  );
}

class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({
    super.key,
    required this.catalog,
    required this.store,
    required this.controller,
    required this.onOpenBook,
    required this.onOpenNote,
    this.contentSearch,
    this.onOpenContent,
    this.covers,
    this.tagsBySeries = const {},
    this.embedded = false,
    this.pageTools,
    this.privacy,
  });

  final LibraryCatalog catalog;
  final AnnotationStore store;
  final GlobalSearchController controller;
  final CoverCache? covers;
  final Map<String, Set<String>> tagsBySeries;
  final Future<void> Function(LibraryEntry) onOpenBook;
  final Future<void> Function(Annotation) onOpenNote;
  final ContentSearchStore? contentSearch;
  final Future<void> Function(ContentSearchHit)? onOpenContent;
  final bool embedded;
  final Widget Function(List<Widget> actions)? pageTools;
  final PrivacySpaceController? privacy;

  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  static const _pageSize = 30;
  late final _scroll = ScrollController(
    initialScrollOffset: widget.controller.scrollOffset,
  );
  Timer? _debounce;
  Map<DocumentId, LibraryEntry> _entries = {};
  AnnotationVisibility _noteVisibility = const AnnotationVisibility();
  LibraryBrowseObserver? _catalogObserver;
  int? _entriesRevision;
  Map<String, String> _validDocuments = const {};
  bool _identitiesDirty = true;
  bool _routeCurrent = true, _reloadOnReturn = false;
  List<LibraryEntry> _books = [];
  List<Annotation> _notes = [];
  int _noteCount = 0;
  ContentSearchResults _contentResults = const ContentSearchResults(0, []);
  ContentSearchCoverage? _coverage;
  String? _contentError;
  bool _searching = false;
  String? _error;
  String? _opening;
  String _loadedQuery = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    widget.contentSearch?.addListener(_contentChanged);
    widget.privacy?.addListener(_privacyChanged);
    _scroll.addListener(_rememberPosition);
    _observeCatalog();
    _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeCurrent = ModalRoute.isCurrentOf(context) != false;
    if (_routeCurrent && _reloadOnReturn && _opening == null) _load();
  }

  @override
  void didUpdateWidget(covariant GlobalSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    if (oldWidget.contentSearch != widget.contentSearch) {
      oldWidget.contentSearch?.removeListener(_contentChanged);
      widget.contentSearch?.addListener(_contentChanged);
      _coverage = null;
    }
    if (oldWidget.privacy != widget.privacy) {
      oldWidget.privacy?.removeListener(_privacyChanged);
      widget.privacy?.addListener(_privacyChanged);
      _entriesRevision = null;
    }
    if (oldWidget.catalog != widget.catalog) {
      _entries = {};
      _entriesRevision = null;
      _identitiesDirty = true;
      _observeCatalog();
    }
    _reload();
  }

  void _observeCatalog() {
    _catalogObserver?.dispose();
    final catalog = widget.catalog;
    _catalogObserver = catalog is SqliteLibraryCatalog
        ? catalog.observeBrowseChanges(_catalogChanged)
        : null;
  }

  void _catalogChanged() {
    if (!mounted || _entriesRevision == _catalogObserver?.entriesRevision) {
      return;
    }
    _reload();
  }

  void _privacyChanged() {
    _entriesRevision = null;
    // Drop cached rows immediately, including when a reader covers this page.
    _entries = {};
    _noteVisibility = const AnnotationVisibility(hideAll: true);
    _identitiesDirty = true;
    _books = [];
    _notes = [];
    _noteCount = 0;
    _contentResults = const ContentSearchResults(0, []);
    _coverage = null;
    _reload();
  }

  void _refreshEntries() {
    final observer = _catalogObserver;
    if (observer?.transactionActive == true) {
      // An open transaction may be rolled back. Keep the last committed view.
      observer!.requestNotificationAfterTransaction();
      return;
    }
    if (observer != null && _entriesRevision == observer.entriesRevision) {
      return;
    }
    final entries = widget.catalog.browseEntries;
    _entries = {
      for (final entry in entries)
        if (widget.privacy?.isPrivate(entry.series.id) != true)
          entry.document.id: entry,
    };
    _noteVisibility = annotationVisibilityFor(
      widget.privacy,
      widget.catalog,
      widget.store,
      entries: entries,
    );
    _entriesRevision = observer?.entriesRevision;
    _identitiesDirty = true;
  }

  Map<String, String> _contentIdentities() {
    if (_identitiesDirty) {
      final current = {
        for (final entry in _entries.values)
          if (entry.document.fingerprint case final fingerprint?
              when fingerprint.isNotEmpty)
            entry.document.id.value: fingerprint,
      };
      if (!mapEquals(_validDocuments, current)) {
        _validDocuments = current;
        _coverage = null;
      }
      _identitiesDirty = false;
    }
    return _validDocuments;
  }

  void _contentChanged() {
    _coverage = null;
    // A reader route can collect a chapter while this search remains beneath
    // it. Returning through _open refreshes once, rather than searching per OCR.
    if (!mounted) return;
    if (widget.controller.scope == GlobalSearchScope.content ||
        widget.controller.scope == GlobalSearchScope.all) {
      _reload();
    }
  }

  void _reload() {
    if (_routeCurrent) {
      _load();
    } else {
      _reloadOnReturn = true;
    }
  }

  void _rememberPosition() => widget.controller.scrollOffset = _scroll.offset;

  void _changed() {
    _debounce?.cancel();
    if (_loadedQuery == widget.controller.query ||
        widget.controller.query.isEmpty) {
      _load();
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 160), _load);
  }

  void _load() {
    _debounce?.cancel();
    _reloadOnReturn = false;
    final query = widget.controller.query;
    final scope = widget.controller.scope;
    final onlyContent = scope == GlobalSearchScope.content;
    final index = widget.contentSearch;
    final searchBooks =
        query.isNotEmpty &&
        (scope == GlobalSearchScope.all || scope == GlobalSearchScope.library);
    final searchNotes =
        query.isNotEmpty &&
        (scope == GlobalSearchScope.all || scope == GlobalSearchScope.notes);
    final searchContent =
        index != null &&
        (onlyContent || (scope == GlobalSearchScope.all && query.isNotEmpty));
    try {
      if (searchBooks || searchNotes || searchContent) _refreshEntries();
      final books = searchBooks
          ? searchLibraryEntries(
              _entries.values,
              query,
              tagsBySeries: widget.tagsBySeries,
            )
          : const <LibraryEntry>[];
      var notes = const <Annotation>[];
      var noteCount = 0;
      if (searchNotes) {
        // Only source titles participate in matching notes, independently of
        // which books match their author, tags, or original filename.
        final normalized = query.toLowerCase();
        final sourceMatches = {
          for (final entry in _entries.values)
            if (entry.series.title.toLowerCase().contains(normalized) ||
                entry.publication.title.toLowerCase().contains(normalized))
              entry.document.id,
        };
        AnnotationQuery noteQuery({int offset = 0}) => AnnotationQuery(
          text: query,
          visibility: _noteVisibility,
          sourceMatchDocumentIds: sourceMatches,
          offset: offset,
          limit: _pageSize,
        );
        noteCount = widget.store.count(noteQuery());
        if (noteCount > 0) {
          final lastPage = (noteCount - 1) ~/ _pageSize;
          final page = widget.controller.notePage.clamp(0, lastPage);
          notes = widget.store.query(noteQuery(offset: page * _pageSize));
        }
      }
      var content = const ContentSearchResults(0, <ContentSearchHit>[]);
      String? contentError;
      if (searchContent) {
        try {
          final identities = _contentIdentities();
          if (onlyContent) _coverage ??= index.coverage(identities);
          if (query.length > 1000) {
            contentError = tr('正文搜索请使用 1000 字以内的关键词。');
          } else if (query.isNotEmpty) {
            content = index.search(
              query,
              validDocuments: identities,
              offset: widget.controller.contentPage * _pageSize,
              limit: _pageSize,
            );
            if (content.total > 0 && content.hits.isEmpty) {
              content = index.search(
                query,
                validDocuments: identities,
                offset: ((content.total - 1) ~/ _pageSize) * _pageSize,
                limit: _pageSize,
              );
            }
          }
        } catch (_) {
          contentError = tr('本机正文索引暂不可用，书库与笔记搜索仍可使用。');
        }
      }
      setState(() {
        _books = books;
        _notes = notes;
        _noteCount = noteCount;
        _contentResults = content;
        _contentError = contentError;
        _loadedQuery = query;
        _searching = false;
        _error = null;
      });
      if (widget.controller.scrollOffset == 0 && _scroll.hasClients) {
        _scroll.jumpTo(0);
      }
    } catch (_) {
      setState(() {
        _searching = false;
        _error = tr('暂时无法搜索。请重试，或检查资料库是否可用。');
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_changed);
    widget.contentSearch?.removeListener(_contentChanged);
    widget.privacy?.removeListener(_privacyChanged);
    _catalogObserver?.dispose();
    _scroll
      ..removeListener(_rememberPosition)
      ..dispose();
    super.dispose();
  }

  Future<void> _open(String key, Future<void> Function() action) async {
    if (_opening != null) return;
    setState(() => _opening = key);
    var opened = false;
    try {
      await action();
      opened = true;
    } catch (_) {
      if (mounted) {
        setState(() => _error = tr('未能打开所选内容，请检查来源后重试。'));
      }
    } finally {
      if (mounted) {
        setState(() => _opening = null);
        if (opened || _reloadOnReturn) _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final palette = CNPalette.of(context);
    final scopeTabs = CupertinoSlidingSegmentedControl<GlobalSearchScope>(
      groupValue: controller.scope,
      children: {
        GlobalSearchScope.all: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(tr('全部')),
        ),
        GlobalSearchScope.library: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(tr('书库')),
        ),
        GlobalSearchScope.notes: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(tr('笔记')),
        ),
        if (widget.contentSearch != null)
          GlobalSearchScope.content: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(tr('正文')),
          ),
      },
      onValueChanged: (scope) {
        if (scope != null) controller.setScope(scope);
      },
    );
    return CallbackShortcuts(
      bindings: {
        if (!widget.embedded)
          const SingleActivator(LogicalKeyboardKey.escape): controller.clear,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.pageTools case final buildTools?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: buildTools([scopeTabs]),
            )
          else
            Padding(
              padding: widget.embedded
                  ? const EdgeInsets.fromLTRB(32, 18, 32, 14)
                  : const EdgeInsets.fromLTRB(32, 24, 24, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!widget.embedded) ...[
                    Text(
                      tr('搜索'),
                      style: Theme.of(context).textTheme.displaySmall!.copyWith(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: GlobalSearchField(
                        controller: controller,
                        autofocus: true,
                        onSubmitted: (_) => _load(),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  scopeTabs,
                ],
              ),
            ),
          Divider(height: 1, color: palette.separator),
          if (_opening != null) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _content()),
        ],
      ),
    );
  }

  Widget _content() {
    final controller = widget.controller;
    if (_searching) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error case final error?) {
      return _message(
        CupertinoIcons.exclamationmark_circle,
        error,
        action: TextButton(onPressed: _load, child: Text(tr('重试'))),
      );
    }
    final onlyContent = controller.scope == GlobalSearchScope.content;
    if (_loadedQuery.isEmpty && !onlyContent) {
      return _message(
        CupertinoIcons.search,
        tr('查找书库与笔记'),
        detail: tr('输入作品、卷册、作者、标签，或笔记中的文字。'),
      );
    }
    final showBooks =
        controller.scope == GlobalSearchScope.all ||
        controller.scope == GlobalSearchScope.library;
    final showNotes =
        controller.scope == GlobalSearchScope.all ||
        controller.scope == GlobalSearchScope.notes;
    final showContent =
        widget.contentSearch != null &&
        (onlyContent || controller.scope == GlobalSearchScope.all);
    if ((!showBooks || _books.isEmpty) &&
        (!showNotes || _noteCount == 0) &&
        (!showContent || _contentResults.total == 0) &&
        !onlyContent) {
      return _message(
        CupertinoIcons.search,
        tr('没有找到匹配的内容'),
        detail: showContent
            ? tr('试试其他关键词。正文仅搜索已收录的章节和识别页面，可在“正文”查看范围。')
            : tr('试试其他关键词，或切换搜索范围。'),
      );
    }
    final bookPageCount = (_books.length / _pageSize).ceil().clamp(1, 1 << 30);
    final bookPage = controller.bookPage.clamp(0, bookPageCount - 1);
    final notePageCount = (_noteCount / _pageSize).ceil().clamp(1, 1 << 30);
    final notePage = controller.notePage.clamp(0, notePageCount - 1);
    final contentPageCount = (_contentResults.total / _pageSize).ceil().clamp(
      1,
      1 << 30,
    );
    final contentPage = controller.contentPage.clamp(0, contentPageCount - 1);
    return ListView(
      key: const PageStorageKey('global-search-results'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
      children: [
        if (onlyContent) _contentControls(),
        if (showBooks) ...[
          _heading(tr('书库'), trf('{count} 本漫画', {'count': _books.length})),
          if (_books.isEmpty) _groupEmpty(tr('没有匹配的漫画')),
          for (final entry in _books.skip(bookPage * _pageSize).take(_pageSize))
            _book(entry),
          if (bookPageCount > 1)
            _pagination(
              tr('漫画'),
              bookPage,
              bookPageCount,
              controller.setBookPage,
            ),
        ],
        if (showBooks && showNotes) const SizedBox(height: 24),
        if (showNotes) ...[
          _heading(tr('笔记'), trf('{count} 则笔记', {'count': _noteCount})),
          if (_noteCount == 0) _groupEmpty(tr('没有匹配的笔记')),
          for (final note in _notes) _note(note),
          if (notePageCount > 1)
            _pagination(
              tr('笔记'),
              notePage,
              notePageCount,
              controller.setNotePage,
            ),
        ],
        if (showContent && (onlyContent || _contentResults.total > 0)) ...[
          _heading(
            tr('已收录正文'),
            trf('{count} 处结果', {'count': _contentResults.total}),
          ),
          if (_contentError != null) _groupEmpty(_contentError!),
          if (_loadedQuery.isEmpty)
            _groupEmpty(tr('输入原文关键词，查找已收录的章节或 OCR 页面。'))
          else if (_contentResults.total == 0)
            _groupEmpty(tr('已收录范围内没有匹配；未收录内容尚未搜索。')),
          for (final hit in _contentResults.hits) _contentHit(hit),
          if (contentPageCount > 1)
            _pagination(
              tr('正文'),
              contentPage,
              contentPageCount,
              controller.setContentPage,
            ),
        ],
      ],
    );
  }

  Widget _contentControls() {
    final index = widget.contentSearch;
    if (index == null) return _groupEmpty(tr('本机正文索引暂不可用。'));
    final coverage = _coverage ?? const ContentSearchCoverage();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: CNSurfaceCard(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              key: const ValueKey('content-search-enabled'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              title: Text(tr('收录已打开内容')),
              subtitle: Text(tr('开启后收录已加载的 EPUB 章节和主动识别的 OCR 页面；暂停后保留已有索引。')),
              value: index.enabled,
              onChanged: (value) {
                try {
                  index.setEnabled(value);
                } catch (_) {
                  setState(() => _contentError = tr('正文索引设置未能保存，请检查本机存储。'));
                }
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                trf(
                      '当前馆藏已收录 {documents} 个文件 · {chapters} 章正文 · {pages} 页识别文字。\n这里只搜索已收录内容，不会扫描整本书或自动识别其他页面。OCR 仅包含已识别区域，结果可能有误。\n最多保留 2000 个章节或页面、8 MiB 正文；超出时移除较早收录的内容。',
                      {
                        'documents': coverage.documents,
                        'chapters': coverage.epubChapters,
                        'pages': coverage.ocrPages,
                      },
                    ) +
                    (index.usesTrigram
                        ? ''
                        : '\n${tr('本机使用有界逐字搜索；支持中日韩短词，内容较多时可能稍慢。')}'), // l10n-ignore
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (index.lastIssue case final issue?) _groupEmpty(issue),
            TextButton(
              key: const ValueKey('content-search-clear'),
              onPressed: () {
                try {
                  index.clear();
                } catch (_) {
                  setState(() => _contentError = tr('正文索引未能清空，请检查本机存储。'));
                }
              },
              child: Text(tr('清空本机正文索引')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _contentHit(ContentSearchHit hit) {
    final entry = _entries[DocumentId(hit.documentId)];
    final version = hit.fingerprint.length <= 24
        ? hit.fingerprint
        : '${hit.fingerprint.substring(0, 10)}…${hit.fingerprint.substring(hit.fingerprint.length - 10)}';
    return _row(
      key: ValueKey('search-content-${hit.id}'),
      leading: const Icon(CupertinoIcons.doc_text, size: 22),
      title: hit.title,
      subtitle: trf('{tr} · {title}\n{OCR} · {version}', {
        'tr': entry?.series.title ?? tr('原作不可用'),
        'title': entry?.publication.title ?? '',
        'OCR': hit.kind == ContentSearchKind.epub
            ? tr('EPUB 原文')
            : tr('OCR 原文'),
        'version': trf('原文件版本 {version}', {'version': version}),
      }),
      detail: hit.snippet,
      onTap: _opening == null && entry != null && widget.onOpenContent != null
          ? () {
              if (widget.privacy?.isPrivate(entry.series.id) != true) {
                _open('content:${hit.id}', () => widget.onOpenContent!(hit));
              }
            }
          : null,
    );
  }

  Widget _heading(String title, String count) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 16, 8, 10),
    child: Row(
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(width: 12),
        Text(count, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  Widget _groupEmpty(String text) => Padding(
    padding: const EdgeInsets.all(12),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );

  Widget _book(LibraryEntry entry) => _row(
    key: ValueKey('search-book-${entry.document.id.value}'),
    leading: SizedBox(
      width: 44,
      height: 44 / CNLayout.posterAspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: ComicCover(
          document: entry.document,
          title: entry.series.title,
          seriesCover: entry.series.coverUri,
          cache: widget.covers,
          cachedOnly: true,
          centerInFrame: true,
        ),
      ),
    ),
    title: entry.series.title,
    subtitle: [
      entry.publication.title,
      if (entry.series.author != null) entry.series.author!,
    ].join(' · '),
    editionLabels: editionLabelsForEntry(entry),
    onTap: _opening == null
        ? () => _open('book:${entry.document.id.value}', () async {
            if (widget.privacy?.isPrivate(entry.series.id) != true) {
              await widget.onOpenBook(entry);
            }
          })
        : null,
  );

  Widget _note(Annotation note) {
    final entry = _entries[note.documentId];
    final source = entry == null
        ? trf('{tr} · {documentIdValue}', {
            'tr': note.source?.seriesTitle ?? tr('原作不可用'),
            'documentIdValue':
                note.source?.publicationTitle ?? note.documentId.value,
          })
        : '${entry.series.title} · ${entry.publication.title}';
    return _row(
      key: ValueKey('search-note-${note.id.value}'),
      leading: Icon(
        switch (note.kind) {
          AnnotationKind.region => CupertinoIcons.photo,
          AnnotationKind.pageNote => CupertinoIcons.doc_text,
          AnnotationKind.bookmark => CupertinoIcons.bookmark,
        },
        size: 22,
        color: CNPalette.of(context).textSecondary,
      ),
      title: noteTitle(note),
      subtitle: [
        if (note.point != null) tr('点批注'),
        source,
        if (note.pageIndex != null)
          trf('第 {page} 页', {'page': note.pageIndex! + 1}),
        if (entry == null) tr('原作不可用'),
      ].join(' · '),
      detail: note.title.trim().isNotEmpty && note.body.trim().isNotEmpty
          ? note.body
          : note.tags.join('、'),
      onTap: _opening == null
          ? () {
              if (_noteVisibility.includes(note)) {
                _open('note:${note.id.value}', () => widget.onOpenNote(note));
              }
            }
          : null,
    );
  }

  Widget _row({
    required Key key,
    required Widget leading,
    required String title,
    required String subtitle,
    String? detail,
    List<String> editionLabels = const [],
    required VoidCallback? onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (editionLabels.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      EditionTags.labels(editionLabels),
                    ],
                    if (detail != null && detail.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(CupertinoIcons.chevron_right, size: 13),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _pagination(
    String label,
    int page,
    int count,
    ValueChanged<int> change,
  ) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: trf('上一页{label}结果', {'label': label}),
          onPressed: page == 0 ? null : () => change(page - 1),
          icon: const Icon(CupertinoIcons.chevron_left, size: 16),
        ),
        Text(
          '${page + 1} / $count',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        IconButton(
          tooltip: trf('下一页{label}结果', {'label': label}),
          onPressed: page + 1 >= count ? null : () => change(page + 1),
          icon: const Icon(CupertinoIcons.chevron_right, size: 16),
        ),
      ],
    ),
  );

  Widget _message(
    IconData icon,
    String text, {
    String? detail,
    Widget? action,
  }) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: CNEmptyState(
        icon: Icon(icon, size: 34, color: CNPalette.of(context).textTertiary),
        title: text,
        description: detail,
        action: action,
      ),
    ),
  );
}
