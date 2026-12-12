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
import '../notes/note_editor.dart' show noteTitle;
import '../notes/note_sources.dart' show notePageLabel;
import '../notes/note_workspace_sources.dart' show annotationVisibilityFor;
import '../privacy/privacy_space_controller.dart';
import 'content_search_store.dart';
import 'global_search_controller.dart';
import 'library_search.dart';
import 'search_result_row.dart';

export 'global_search_controller.dart';
export 'library_search.dart' show searchLibraryEntries;

class GlobalSearchField extends StatelessWidget {
  const GlobalSearchField({
    super.key,
    required this.controller,
    this.autofocus = false,
    this.compact = false,
    this.onTap,
    this.onExit,
    this.onChanged,
    this.onSubmitted,
  });

  final GlobalSearchController controller;
  final bool autofocus, compact;
  final VoidCallback? onTap, onExit;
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
        onClear: value.text.isEmpty
            ? onExit
            : () {
                controller.clear();
                controller.focusNode.requestFocus();
              },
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

// Each list attachment must read the current query's offset. The previous
// results are detached during debounce, when there is no position to reset.
class _ResultsScrollController extends ScrollController {
  _ResultsScrollController(this.offsetForQuery)
    : super(keepScrollOffset: false);
  final double Function() offsetForQuery;

  @override
  double get initialScrollOffset => offsetForQuery();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  static const _pageSize = 30;
  late final _scroll = _ResultsScrollController(
    () => widget.controller.scrollOffset,
  );
  final _bookHeading = GlobalKey();
  final _noteHeading = GlobalKey();
  final _contentHeading = GlobalKey();
  Timer? _debounce;
  Map<DocumentId, LibraryEntry> _entries = {};
  AnnotationVisibility _noteVisibility = const AnnotationVisibility(
    hideAll: true,
  );
  LibraryBrowseObserver? _catalogObserver;
  int? _entriesRevision;
  Map<String, String> _validDocuments = const {};
  bool _identitiesDirty = true;
  bool _routeCurrent = true, _reloadOnReturn = false;
  List<BookSearchHit> _books = [];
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
    }
    if (oldWidget.catalog != widget.catalog) _observeCatalog();
    if (oldWidget.catalog != widget.catalog ||
        oldWidget.store != widget.store ||
        oldWidget.privacy != widget.privacy ||
        oldWidget.contentSearch != widget.contentSearch) {
      _clearSnapshot();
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
    _clearSnapshot();
    _reload();
  }

  void _clearSnapshot() {
    _entriesRevision = null;
    // Drop cached rows immediately, including when a reader covers this page.
    _entries = {};
    _validDocuments = const {};
    _noteVisibility = const AnnotationVisibility(hideAll: true);
    _identitiesDirty = true;
    _books = [];
    _notes = [];
    _noteCount = 0;
    _contentResults = const ContentSearchResults(0, []);
    _coverage = null;
    _contentError = null;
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
    final controller = widget.controller;
    if (_loadedQuery == controller.query || controller.query.isEmpty) {
      _load(turned: _error == null ? controller.changedPage : null);
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 160), _load);
  }

  void _load({GlobalSearchScope? turned}) {
    _debounce?.cancel();
    _reloadOnReturn = false;
    final query = widget.controller.query;
    final scope = widget.controller.scope;
    final onlyContent = scope == GlobalSearchScope.content;
    final index = widget.contentSearch;
    final searchBooks =
        turned == null &&
        query.isNotEmpty &&
        (scope == GlobalSearchScope.all || scope == GlobalSearchScope.library);
    final searchNotes =
        (turned == null || turned == GlobalSearchScope.notes) &&
        query.isNotEmpty &&
        (scope == GlobalSearchScope.all || scope == GlobalSearchScope.notes);
    final searchContent =
        (turned == null || turned == GlobalSearchScope.content) &&
        index != null &&
        (onlyContent || (scope == GlobalSearchScope.all && query.isNotEmpty));
    try {
      if (searchBooks || searchNotes || searchContent) _refreshEntries();
      final matches = matchLibrary(
        _entries.values,
        query,
        tagsBySeries: widget.tagsBySeries,
        books: searchBooks,
        noteSources: searchNotes,
      );
      var notes = const <Annotation>[];
      var noteCount = 0;
      if (searchNotes && !_noteVisibility.hideAll) {
        AnnotationQuery noteQuery({int offset = 0}) => AnnotationQuery(
          text: query,
          visibility: _noteVisibility,
          sourceMatchDocumentIds: matches.noteSources,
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
        if (turned == null) _books = matches.books;
        if (turned == null || searchNotes) {
          _notes = notes;
          _noteCount = noteCount;
        }
        if (turned == null || searchContent) {
          _contentResults = content;
          _contentError = contentError;
        }
        _loadedQuery = query;
        _searching = false;
        _error = null;
      });
      if (turned != null) {
        final heading = switch (turned) {
          GlobalSearchScope.library => _bookHeading,
          GlobalSearchScope.notes => _noteHeading,
          GlobalSearchScope.content => _contentHeading,
          GlobalSearchScope.all => throw StateError('No shared result page'),
        };
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          final target = heading.currentContext?.findRenderObject();
          if (target != null) _scroll.position.ensureVisible(target);
        });
      } else if (widget.controller.scrollOffset == 0 && _scroll.hasClients) {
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
    final narrow = MediaQuery.sizeOf(context).width < 500;
    Widget tab(String label) => Padding(
      padding: EdgeInsets.symmetric(horizontal: narrow ? 2 : 12, vertical: 4),
      child: Text(label, textAlign: TextAlign.center),
    );
    final scopeTabs = CupertinoSlidingSegmentedControl<GlobalSearchScope>(
      groupValue: controller.scope,
      proportionalWidth: true,
      children: {
        GlobalSearchScope.all: tab(tr('全部')),
        GlobalSearchScope.library: tab(tr('书库')),
        GlobalSearchScope.notes: tab(tr('笔记')),
        if (widget.contentSearch != null ||
            controller.scope == GlobalSearchScope.content)
          GlobalSearchScope.content: tab(tr('正文')),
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
              padding: narrow
                  ? const EdgeInsets.fromLTRB(16, 12, 16, 12)
                  : widget.embedded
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
          Expanded(child: _content(narrow: narrow)),
        ],
      ),
    );
  }

  Widget _content({required bool narrow}) {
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
        (!showContent ||
            (_contentResults.total == 0 && _contentError == null)) &&
        !onlyContent) {
      return _message(
        CupertinoIcons.search,
        tr('没有找到匹配的内容'),
        detail: showContent
            ? tr('试试其他关键词。正文仅搜索已收录的章节和识别页面，可在“正文”查看范围。')
            : tr('试试其他关键词，或切换搜索范围。'),
      );
    }
    final inset = narrow ? 8.0 : 24.0;
    Widget box(Widget child) => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: child,
      ),
    );

    // A group header stays mounted even when all of its rows have scrolled
    // out of view. It is the anchor for both directions of pagination.
    List<Widget> section<T>({
      required Key anchor,
      required String title,
      required String count,
      required String label,
      required List<T> items,
      int? pagedTotal,
      required int requestedPage,
      required ValueChanged<int> changePage,
      required Widget Function(T item) row,
      required String empty,
    }) {
      // Book matches live in memory. The two stores return just one page.
      final total = pagedTotal ?? items.length;
      final pages = total == 0 ? 1 : (total + _pageSize - 1) ~/ _pageSize;
      final page = requestedPage.clamp(0, pages - 1);
      final first = pagedTotal == null ? page * _pageSize : 0;
      return [
        box(_heading(anchor, title, count)),
        if (total == 0)
          box(_groupEmpty(empty))
        else
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            sliver: SliverList.builder(
              itemCount: (items.length - first).clamp(0, _pageSize),
              itemBuilder: (_, index) => row(items[first + index]),
            ),
          ),
        if (pages > 1) box(_pagination(label, page, pages, changePage)),
      ];
    }

    return CustomScrollView(
      key: const PageStorageKey('global-search-results'),
      controller: _scroll,
      slivers: [
        if (onlyContent) box(_contentControls()),
        if (showContent && _contentError != null)
          box(_indexWarning(_contentError!)),
        if (showBooks)
          ...section(
            anchor: _bookHeading,
            title: tr('书库'),
            count: trf('{count} 本漫画', {'count': _books.length}),
            label: tr('漫画'),
            items: _books,
            requestedPage: controller.bookPage,
            changePage: controller.setBookPage,
            row: _book,
            empty: tr('没有匹配的漫画'),
          ),
        if (showNotes)
          ...section(
            anchor: _noteHeading,
            title: tr('笔记'),
            count: trf('{count} 则笔记', {'count': _noteCount}),
            label: tr('笔记'),
            items: _notes,
            pagedTotal: _noteCount,
            requestedPage: controller.notePage,
            changePage: controller.setNotePage,
            row: _note,
            empty: tr('没有匹配的笔记'),
          ),
        if (showContent &&
            (_contentResults.total > 0 ||
                (onlyContent && _contentError == null)))
          ...section(
            anchor: _contentHeading,
            title: tr('已收录正文'),
            count: trf('{count} 处结果', {'count': _contentResults.total}),
            label: tr('正文'),
            items: _contentResults.hits,
            pagedTotal: _contentResults.total,
            requestedPage: controller.contentPage,
            changePage: controller.setContentPage,
            row: _contentHit,
            empty: _loadedQuery.isEmpty
                ? tr('输入原文关键词，查找已收录的章节或 OCR 页面。')
                : tr('已收录范围内没有匹配；未收录内容尚未搜索。'),
          ),
        box(const SizedBox(height: 28)),
      ],
    );
  }

  Widget _indexWarning(String message) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            CupertinoIcons.exclamationmark_triangle,
            size: 18,
            color: CNPalette.of(context).warning,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    ),
  );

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
    return SearchResultRow(
      query: _loadedQuery.replaceAll(RegExp(r'\s+'), ' '),
      tapKey: ValueKey('search-content-${hit.id}'),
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

  Widget _heading(Key anchor, String title, String count) => Padding(
    key: anchor,
    padding: const EdgeInsets.fromLTRB(8, 16, 8, 10),
    child: Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        Text(count, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  Widget _groupEmpty(String text) => Padding(
    padding: const EdgeInsets.all(12),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );

  Widget _book(BookSearchHit hit) {
    final entry = hit.entry;
    return SearchResultRow(
      query: _loadedQuery,
      tapKey: ValueKey('search-book-${entry.document.id.value}'),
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
      detail: hit.detail,
      editionLabels: editionLabelsForEntry(entry),
      onTap: _opening == null
          ? () => _open('book:${entry.document.id.value}', () async {
              if (widget.privacy?.isPrivate(entry.series.id) != true) {
                await widget.onOpenBook(entry);
              }
            })
          : null,
    );
  }

  Widget _note(Annotation note) {
    final entry = _entries[note.documentId];
    final source = entry == null
        ? trf('{tr} · {documentIdValue}', {
            'tr': note.source?.seriesTitle ?? tr('原作不可用'),
            'documentIdValue':
                note.source?.publicationTitle ?? note.documentId.value,
          })
        : '${entry.series.title} · ${entry.publication.title}';
    final query = _loadedQuery.toLowerCase();
    final tag = note.tags
        .where((tag) => tag.toLowerCase().contains(query))
        .firstOrNull;
    return SearchResultRow(
      query: _loadedQuery,
      tapKey: ValueKey('search-note-${note.id.value}'),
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
        ?notePageLabel(note),
        if (entry == null) tr('原作不可用'),
      ].join(' · '),
      detail:
          tag ??
          (note.title.trim().isNotEmpty && note.body.trim().isNotEmpty
              ? note.body
              : note.tags.join('、')),
      onTap: _opening == null
          ? () {
              if (_noteVisibility.includes(note)) {
                _open('note:${note.id.value}', () => widget.onOpenNote(note));
              }
            }
          : null,
    );
  }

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
