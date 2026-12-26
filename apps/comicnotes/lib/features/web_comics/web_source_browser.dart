import 'dart:async';
import 'dart:convert';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CancellationController, CancellationToken;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import 'official_comic_reader.dart';
import 'official_comic_site.dart';
import 'web_source_session.dart';
import 'web_comic_document.dart';
import 'web_comic_download.dart';
import 'web_comic_download_dialog.dart';
import 'web_comic_http.dart';
import 'web_comic_reader_route.dart';
import 'web_comic_store.dart';
import 'web_comic_ui.dart';
import 'web_cover_image.dart';
import 'web_favorites.dart';
import 'web_reading_history.dart';
import 'web_source_catalog.dart';
import 'web_work_directory.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'web_source_chapters.dart';
part 'web_source_results.dart';

class WebSourceEntry extends StatefulWidget {
  const WebSourceEntry({
    super.key,
    required this.title,
    required this.openSession,
    required this.browseCatalog,
    required this.store,
    required this.preferences,
    required this.appPreferences,
    this.resume,
    this.favorite,
  });
  final String title;
  final Future<WebSourceSession> Function() openSession;
  final bool browseCatalog;
  final WebComicStore store;
  final ReaderPreferencesStore preferences;
  final AppPreferences appPreferences;
  final WebHistoryEntry? resume;
  final WebFavorite? favorite;
  @override
  State<WebSourceEntry> createState() => _WebSourceEntryState();
}

class _WebSourceEntryState extends State<WebSourceEntry> {
  WebSourceSession? _session;
  bool _ready = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final session = await widget.openSession();
      if (!mounted) {
        session.close();
        return;
      }
      _session = session;
      await session.call('settings', [
        widget.store.settings(session.metadata['key']),
      ]);
      if (!mounted) return;
      await session.call('init');
      if (!mounted) return;
      setState(() => _ready = true);
    } catch (e) {
      _session?.close();
      _session = null;
      if (mounted) setState(() => _error = webComicError(e));
    }
  }

  @override
  void dispose() {
    _session?.close();
    _session = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return Scaffold(
        backgroundColor: CNPalette.of(context).canvas,
        appBar: webComicBar(context, widget.title),
        body: _error == null
            ? const Center(child: CircularProgressIndicator())
            : CNEmptyState(
                title: tr('无法打开书源'),
                description: _error,
                primaryAction: TextButton(
                  onPressed: () {
                    setState(() => _error = null);
                    _start();
                  },
                  child: Text(tr('重试')),
                ),
              ),
      );
    }
    final entry = widget.resume, favorite = widget.favorite;
    if (entry != null || favorite != null) {
      return _ChapterList(
        preferences: widget.preferences,
        appPreferences: widget.appPreferences,
        session: _session!,
        comic: entry?.comic ?? favorite!.comic,
        store: widget.store,
        title: entry?.title ?? favorite!.title,
        cover: favorite?.cover,
        resume: entry == null
            ? null
            : _SourceChapter(
                entry.episode.isEmpty ? null : entry.episode,
                entry.chapter,
              ),
      );
    }
    return WebSourceBrowser(
      session: _session!,
      browseCatalog: widget.browseCatalog,
      store: widget.store,
      preferences: widget.preferences,
      appPreferences: widget.appPreferences,
    );
  }
}

class _SourceBook {
  const _SourceBook(
    this.id,
    this.title,
    this.subtitle, {
    this.cover,
    this.note,
    this.resume,
  });
  final String id, title, subtitle;
  final Uri? cover;
  final String? note;
  final _SourceChapter? resume;

  factory _SourceBook.fromSearch(Object? row) {
    if (row is! Map) throw FormatException(tr('书源返回的数据格式无效。'));
    final id = row['id'], title = row['title'];
    if (id is! String ||
        id.trim().isEmpty ||
        title is! String ||
        title.trim().isEmpty) {
      throw FormatException(tr('书源返回的数据格式无效。'));
    }
    return _SourceBook(
      id,
      title,
      row['subtitle'] is String ? row['subtitle'] : '',
      note: row['catalogNote'] is String ? row['catalogNote'] : null,
      cover: parseWebSourceUri(row['cover']),
    );
  }

  factory _SourceBook.fromHistory(Map row) => _SourceBook(
    row['comic'],
    row['title'],
    trf('{chapter} · 第 {page} 页', {
      'chapter': row['chapter'],
      'page': row['page'] + 1,
    }),
    resume: _SourceChapter(
      row['episode'] == '' ? null : row['episode'],
      row['chapter'],
    ),
  );
}

class WebSourceBrowser extends StatefulWidget {
  const WebSourceBrowser({
    super.key,
    required this.session,
    required this.browseCatalog,
    required this.store,
    required this.preferences,
    required this.appPreferences,
  });
  final WebSourceSession session;
  final bool browseCatalog;
  final WebComicStore store;
  final ReaderPreferencesStore preferences;
  final AppPreferences appPreferences;
  @override
  State<WebSourceBrowser> createState() => _WebSourceBrowserState();
}

class _WebSourceBrowserState extends State<WebSourceBrowser> {
  final _search = TextEditingController();
  final _results = <_SourceBook>[];
  final _resultIds = <String>{};
  final _cursors = <String>{};
  bool _busy = false, _searched = false, _more = false;
  bool _gallery = false, _saving = false, _retryNext = false;
  int _request = 0;
  Future<void>? _serialSearch;
  CancellationController? _searching;
  ({
    List<_SourceBook> books,
    bool more,
    Object? cursor,
    String? cursorKey,
    String locale,
    DateTime fetched,
  })?
  _home;
  final _directories = <String, _DirectoryData>{};
  int _page = 0;
  String _query = '';
  Object? _cursor;
  String? _error;
  String get _source => widget.session.metadata['key'];

  @override
  void initState() {
    super.initState();
    if (widget.browseCatalog && widget.store.recent(_source).isEmpty) {
      unawaited(_find());
    }
  }

  @override
  void dispose() {
    _searching?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _settings() async {
    final choices = widget.store.settings(_source);
    final fields = widget.session.metadata['settings'] as List;
    for (final field in fields) {
      final key = field['key'] as String;
      final options = field['options'] as List;
      bool supports(String? value) => options.any((o) => o['value'] == value);
      if (supports(choices[key])) continue;
      choices.remove(key);
      if (field['defaultValue'] case String value when supports(value)) {
        choices[key] = value;
      }
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(tr('书源设置')),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final field in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: CNDropdownButtonFormField<String>(
                      decoration: InputDecoration(labelText: field['title']),
                      initialValue: choices[field['key']],
                      isExpanded: true,
                      items: [
                        for (final o in field['options'])
                          DropdownMenuItem(
                            value: o['value'] as String,
                            child: Text(
                              o['label'],
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) choices[field['key'] as String] = v;
                      },
                    ),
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
    );
    if (saved != true || !mounted) return;
    setState(() => _saving = true);
    try {
      final session = widget.session;
      final before = session is CancellableWebCatalogSession
          ? session.catalogSettings
          : null;
      await session.call('settings', [choices]);
      if (!mounted) return;
      widget.store.saveSettings(_source, choices);
      // Changing image quality does not affect a work or its directory.
      if (session is CancellableWebCatalogSession &&
          before == session.catalogSettings) {
        return;
      }
      _request++;
      _searching?.cancel();
      _busy = false;
      _home = null;
      _directories.clear();
      // Never present the previous language's pagination cursor under
      // the new settings if the refresh fails.
      _more = false;
      _results.clear();
      _resultIds.clear();
      _cursors.clear();
      _cursor = null;
    } catch (e) {
      if (mounted) {
        cnShowNotice(context, CNNotice(title: webComicError(e)));
      }
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (_searched) await _find(refreshQuery: _query);
  }

  void _resetSearch() {
    if (_query.isEmpty || _saving) return;
    if (widget.browseCatalog) {
      _find();
    } else {
      // Restore local history and ignore any outstanding network response.
      _searching?.cancel();
      setState(() {
        _request++;
        _busy = _searched = _more = false;
        _query = '';
        _error = null;
        _results.clear();
        _resultIds.clear();
        _cursors.clear();
        _cursor = null;
      });
    }
  }

  Future<void> _find({bool next = false, String? refreshQuery}) async {
    if (_saving || (next && (_busy || !_more))) return;
    final page = next ? _page + 1 : 1;
    final query = next ? _query : refreshQuery ?? _search.text.trim();
    if (query.isEmpty && !widget.browseCatalog) return;
    // Ignore duplicate submissions, but let a new search supersede a
    // slow response, including an outstanding "more" request.
    if (_busy && query == _query) return;
    final request = ++_request;
    final previous = _searching;
    final source = widget.session;
    // Clearing a filter restores the first validated page, including its
    // cursor. Explicit refresh and retry always consult the source.
    final home = _home;
    if (!next &&
        query.isEmpty &&
        _query.isNotEmpty &&
        refreshQuery == null &&
        home != null &&
        home.locale == AppLocale.current.code &&
        DateTime.now().difference(home.fetched) < const Duration(minutes: 1)) {
      previous?.cancel();
      _searching = null;
      setState(() {
        _busy = false;
        _error = null;
        _page = 1;
        _query = '';
        _more = home.more;
        _cursor = home.cursor;
        _cursors.clear();
        if (home.cursorKey case final key?) _cursors.add(key);
        _results
          ..clear()
          ..addAll(home.books);
        _resultIds
          ..clear()
          ..addAll(home.books.map((book) => book.id));
      });
      return;
    }
    final operation = _searching = source is CancellableWebCatalogSession
        ? CancellationController()
        : null;
    setState(() {
      _busy = true;
      _error = null;
      _retryNext = next;
      if (!next && (!_searched || query != _query)) {
        _query = query;
        _searched = true;
        _more = false;
        _cursor = null;
        _results.clear();
        _resultIds.clear();
        _cursors.clear();
      }
    });
    Completer<void>? running;
    try {
      if (widget.session is SerialWebSourceSession) {
        if (_serialSearch case final previous?) {
          await previous;
          if (!mounted || request != _request) return;
        }
        running = Completer<void>();
        _serialSearch = running.future;
      }
      final cursorIn = next ? _cursor : null;
      final result = source is CancellableWebCatalogSession
          ? source.searchWorks(
              query,
              page,
              cursor: cursorIn,
              cancellation: operation!.token,
              refresh: !next && refreshQuery != null,
            )
          : source.call('search', [query, page, cursorIn]);
      // Join first: Twi4 searches across the same index as the homepage.
      // Other native sites can immediately abort the superseded transfer.
      previous?.cancel();
      final r = await (running == null
          ? result.timeout(const Duration(seconds: 40))
          : result);
      if (!mounted || request != _request) return;
      if (r is! Map || r['comics'] is! List || r['more'] is! bool?) {
        throw FormatException(tr('书源返回的数据格式无效。'));
      }
      // Validate the entire page before advancing the cursor. On failure,
      // retry must use exactly the same page number and cursor.
      final additions = <String, _SourceBook>{};
      for (final row in r['comics'] as List) {
        final book = _SourceBook.fromSearch(row);
        if (!next || !_resultIds.contains(book.id)) {
          additions.putIfAbsent(book.id, () => book);
        }
      }
      final cursor = r['next'];
      // Imported sources can return JSON objects. Their identities change
      // on each round trip through the worker.
      final cursorKey = cursor == null ? null : jsonEncode(cursor);
      final more = r['more'] as bool? ?? cursor != null;
      setState(() {
        if (!next) {
          _cursors.clear();
          _results.clear();
          _resultIds.clear();
        }
        _page = page;
        _cursor = cursor;
        _more =
            more &&
            (cursorKey == null
                ? additions.isNotEmpty
                : _cursors.add(cursorKey));
        _resultIds.addAll(additions.keys);
        _results.addAll(additions.values);
        if (!next && query.isEmpty && source is CancellableWebCatalogSession) {
          _home = _results.isEmpty || _results.length > 100
              ? null
              : (
                  books: List.of(_results, growable: false),
                  more: _more,
                  cursor: cursor,
                  cursorKey: cursorKey,
                  locale: AppLocale.current.code,
                  fetched: DateTime.now(),
                );
        }
      });
    } catch (e) {
      if (mounted && request == _request) {
        setState(() => _error = webComicError(e));
      }
    } finally {
      previous?.cancel();
      operation?.cancel();
      if (identical(_searching, operation)) _searching = null;
      if (running != null) {
        _serialSearch = null;
        running.complete();
      }
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  Future<void> _details(
    String comic,
    String title, {
    _SourceChapter? resume,
    BuildContext? from,
    Uri? cover,
  }) async {
    await Navigator.push(
      from ?? context,
      MaterialPageRoute<void>(
        settings: webComicRouteSettings,
        builder: (_) => _ChapterList(
          preferences: widget.preferences,
          appPreferences: widget.appPreferences,
          session: widget.session,
          store: widget.store,
          comic: comic,
          directories: _directories,
          title: title,
          cover: cover,
          resume: resume,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _emptyResults(String title, [String? description]) => Center(
    child: SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: CNEmptyState(title: title, description: description),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final limitedHeight =
        keyboard > 0 && MediaQuery.sizeOf(context).height - keyboard < 420;
    final books = _searched
        ? _results
        : widget.store
              .recent(_source)
              .map(_SourceBook.fromHistory)
              .toList(growable: false);
    final heading = !_searched && books.isNotEmpty
        ? tr('最近阅读')
        : _query.isNotEmpty || !widget.browseCatalog
        ? tr('搜索结果')
        : tr('作品目录');
    return Scaffold(
      backgroundColor: CNPalette.of(context).canvas,
      appBar: webComicBar(context, widget.session.metadata['name'], [
        IconButton(
          tooltip: tr('阅读历史'),
          icon: const Icon(CupertinoIcons.clock),
          onPressed: () async {
            await showWebReadingHistory(
              context,
              store: widget.store,
              source: _source,
              sourceNames: {_source: widget.session.metadata['name']},
              resume: (from, entry) => _details(
                entry.comic,
                entry.title,
                from: from,
                resume: _SourceChapter(
                  entry.episode.isEmpty ? null : entry.episode,
                  entry.chapter,
                ),
              ),
            );
            if (mounted) setState(() {});
          },
        ),
        if (_searched)
          IconButton(
            onPressed: _busy || _saving
                ? null
                : () => _find(refreshQuery: _query),
            tooltip: tr('刷新'),
            icon: const Icon(CupertinoIcons.refresh),
          ),
        if ((widget.session.metadata['settings'] as List).isNotEmpty)
          IconButton(
            onPressed:
                _saving ||
                    (_busy && widget.session is! CancellableWebCatalogSession)
                ? null
                : _settings,
            tooltip: tr('书源设置'),
            icon: const Icon(CupertinoIcons.slider_horizontal_3),
          ),
      ]),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CatalogHeader(
                heading: heading,
                count: books.length,
                more: _more,
                search: _search,
                submit: _saving ? null : _find,
                reset: _resetSearch,
                gallery: _gallery,
                toggle: _searched && books.isNotEmpty
                    ? () => setState(() => _gallery = !_gallery)
                    : null,
              ),
              if (_busy || _saving)
                LinearProgressIndicator(
                  minHeight: 2,
                  semanticsLabel: tr('正在加载'),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            _find(next: _retryNext, refreshQuery: _query),
                        child: Text(tr('重试')),
                      ),
                    ],
                  ),
                ),
              // Keep Retry visible while a phone's keyboard is closing.
              // Secondary actions return when there is room for them.
              if (_error != null && !limitedHeight)
                if (OfficialComicSite.forSource(_source) case final site?)
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        settings: webComicRouteSettings,
                        builder: (_) => OfficialComicReader(
                          site: site,
                          store: widget.store,
                          preferences: widget.preferences,
                          appPreferences: widget.appPreferences,
                        ),
                      ),
                    ),
                    child: Text(tr('打开网站目录')),
                  ),
              if (!limitedHeight &&
                  widget.browseCatalog &&
                  (!_searched || _query.isNotEmpty))
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _saving
                        ? null
                        : () {
                            _search.clear();
                            _find();
                          },
                    icon: const Icon(CupertinoIcons.book, size: 16),
                    label: Text(tr('浏览作品')),
                  ),
                ),
              Expanded(
                child: books.isEmpty && (_busy || _error != null)
                    ? const SizedBox.shrink()
                    : !_searched && books.isEmpty
                    ? (widget.browseCatalog
                          ? const SizedBox.shrink()
                          : _emptyResults(tr('输入作品名称搜索此网站')))
                    : _searched && _results.isEmpty && !_more
                    ? _emptyResults(tr('没有找到作品'), tr('可以换用原名或其他译名再试。'))
                    : _CatalogResults(
                        key: ValueKey((_query, _searched)),
                        books: books,
                        gallery: _searched && _gallery,
                        more: _more,
                        next: _busy ? null : () => _find(next: true),
                        open: (book) => _details(
                          book.id,
                          book.title,
                          cover: book.cover,
                          resume: book.resume,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
