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
  bool _gallery = false;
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
    setState(() => _busy = true);
    try {
      await widget.session.call('settings', [choices]);
      if (!mounted) return;
      widget.store.saveSettings(_source, choices);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = webComicError(e);
          _more = false;
        });
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (_searched) await _find(refreshQuery: _query);
  }

  Future<void> _find({bool next = false, String? refreshQuery}) async {
    if (_busy || (next && !_more)) return;
    final page = next ? _page + 1 : 1;
    final query = next ? _query : refreshQuery ?? _search.text.trim();
    if (query.isEmpty && !widget.browseCatalog) return;
    setState(() {
      _busy = true;
      _error = null;
      if (!next) {
        _query = query;
        _searched = true;
        _more = false;
        _cursor = null;
        _results.clear();
        _resultIds.clear();
        _cursors.clear();
      }
    });
    try {
      final r = await widget.session.call('search', [query, page, _cursor]);
      if (!mounted) return;
      if (r is! Map || r['comics'] is! List || r['more'] is! bool?) {
        throw FormatException(tr('书源返回的数据格式无效。'));
      }
      // Validate the entire page before advancing the cursor. On failure,
      // retry must use exactly the same page number and cursor.
      final additions = <String, _SourceBook>{};
      for (final row in r['comics'] as List) {
        final book = _SourceBook.fromSearch(row);
        if (!_resultIds.contains(book.id)) {
          additions.putIfAbsent(book.id, () => book);
        }
      }
      final cursor = r['next'];
      // Imported sources can return JSON objects. Their identities change
      // on each round trip through the worker.
      final cursorKey = cursor == null ? null : jsonEncode(cursor);
      final more = r['more'] as bool? ?? cursor != null;
      setState(() {
        _page = page;
        _cursor = cursor;
        _more =
            more &&
            (cursorKey == null
                ? additions.isNotEmpty
                : _cursors.add(cursorKey));
        _resultIds.addAll(additions.keys);
        _results.addAll(additions.values);
      });
    } catch (e) {
      if (mounted) setState(() => _error = webComicError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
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
        builder: (_) => _ChapterList(
          preferences: widget.preferences,
          appPreferences: widget.appPreferences,
          session: widget.session,
          store: widget.store,
          comic: comic,
          title: title,
          cover: cover,
          resume: resume,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final books = _searched
        ? _results
        : widget.store
              .recent(_source)
              .map(_SourceBook.fromHistory)
              .toList(growable: false);
    final heading = !_searched && books.isNotEmpty
        ? '最近阅读'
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
        if ((widget.session.metadata['settings'] as List).isNotEmpty)
          IconButton(
            onPressed: _busy ? null : _settings,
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
                submit: _busy ? null : _find,
                gallery: _gallery,
                toggle: _searched && books.isNotEmpty
                    ? () => setState(() => _gallery = !_gallery)
                    : null,
              ),
              if (_busy)
                LinearProgressIndicator(
                  minHeight: 2,
                  semanticsLabel: tr('正在加载'),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_error!),
                ),
              if (_error != null)
                if (OfficialComicSite.forSource(_source) case final site?)
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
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
              if (widget.browseCatalog && (!_searched || _query.isNotEmpty))
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _busy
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
                          : CNEmptyState(title: tr('输入作品名称搜索此网站')))
                    : _searched && _results.isEmpty && !_more
                    ? CNEmptyState(
                        title: tr('没有找到作品'),
                        description: tr('可以换用原名或其他译名再试。'),
                      )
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
