import 'dart:async';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import 'official_comic_reader.dart';
import 'official_comic_site.dart';
import 'venera_session.dart';
import 'web_comic_document.dart';
import 'web_comic_download.dart';
import 'web_comic_download_dialog.dart';
import 'web_comic_reader_route.dart';
import 'web_comic_store.dart';
import 'web_comic_ui.dart';

part 'web_source_chapters.dart';

class _SourceBook {
  const _SourceBook(
    this.id,
    this.title,
    this.subtitle, {
    this.cover,
    this.resume,
  });
  final String id, title, subtitle;
  final Uri? cover;
  final _SourceChapter? resume;

  factory _SourceBook.fromSearch(Map row) {
    final raw = row['cover'] as String?;
    final uri = raw == null ? null : Uri.tryParse(raw);
    return _SourceBook(
      row['id'],
      row['title'],
      row['subtitle'],
      cover: uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
          ? uri
          : null,
    );
  }

  factory _SourceBook.fromHistory(Map row) => _SourceBook(
    row['comic'],
    row['title'],
    '${row['chapter']} · 第 ${row['page'] + 1} 页',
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
  final VeneraSession session;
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
  bool _busy = false, _searched = false, _more = false;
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
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('书源设置'),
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
                      initialValue: (field['options'] as List)
                          .where(
                            (o) =>
                                o['value'] ==
                                (choices[field['key']] ??
                                    field['defaultValue']),
                          )
                          .firstOrNull?['value'],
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
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    try {
      await widget.session.call('settings', [choices]);
      if (!mounted) return;
      widget.store.saveSettings(_source, choices);
      if (_searched) await _find();
    } catch (e) {
      if (mounted) setState(() => _error = webComicError(e));
    }
  }

  Future<void> _find({bool next = false}) async {
    if (_busy) return;
    final page = next ? _page + 1 : 1;
    final query = next ? _query : _search.text.trim();
    if (query.isEmpty && !widget.browseCatalog) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r =
          await widget.session.call('search', [
                query,
                page,
                next ? _cursor : null,
              ])
              as Map;
      if (!mounted) return;
      setState(() {
        _page = page;
        _query = query;
        _searched = true;
        _more = r['more'] == true;
        _cursor = r['next'];
        if (!next) _results.clear();
        _results.addAll(
          (r['comics'] as List).cast<Map>().map(_SourceBook.fromSearch),
        );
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
  }) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _ChapterList(
          preferences: widget.preferences,
          appPreferences: widget.appPreferences,
          session: widget.session,
          store: widget.store,
          comic: comic,
          title: title,
          resume: resume,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final recent = _searched ? const [] : widget.store.recent(_source);
    return Scaffold(
      appBar: webComicBar(context, widget.session.metadata['name'], [
        if ((widget.session.metadata['settings'] as List).isNotEmpty)
          IconButton(
            onPressed: _busy ? null : _settings,
            tooltip: '书源设置',
            icon: const Icon(CupertinoIcons.slider_horizontal_3),
          ),
      ]),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _find(),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '搜索作品',
                  suffixIcon: IconButton(
                    tooltip: '搜索',
                    icon: const Icon(CupertinoIcons.search, size: 18),
                    onPressed: _busy ? null : _find,
                  ),
                ),
              ),
              if (_busy)
                const LinearProgressIndicator(
                  minHeight: 2,
                  semanticsLabel: '正在加载',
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
                    child: const Text('打开网站目录'),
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
                    label: const Text('浏览作品'),
                  ),
                ),
              if (recent.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Text('最近阅读'),
                ),
              Expanded(
                child: !_searched && recent.isEmpty
                    ? (widget.browseCatalog
                          ? const SizedBox.shrink()
                          : const CNEmptyState(title: '输入作品名称搜索此网站'))
                    : _searched && _results.isEmpty && !_more
                    ? const CNEmptyState(
                        title: '没有找到作品',
                        description: '可以换用原名或其他译名再试。',
                      )
                    : ListView.separated(
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemCount: _searched
                            ? _results.length + (_more ? 1 : 0)
                            : recent.length,
                        itemBuilder: (_, i) {
                          if (_searched && i == _results.length) {
                            return TextButton(
                              onPressed: _busy ? null : () => _find(next: true),
                              child: const Text('更多结果'),
                            );
                          }
                          final book = _searched
                              ? _results[i]
                              : _SourceBook.fromHistory(recent[i]);
                          final cover = book.cover;
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ),
                            leading: cover != null
                                ? SizedBox(
                                    width: 40,
                                    height: 54,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: Image.network(
                                        cover.toString(),
                                        cacheWidth:
                                            (40 *
                                                    MediaQuery.devicePixelRatioOf(
                                                      context,
                                                    ))
                                                .ceil(),
                                        fit: BoxFit.cover,
                                        excludeFromSemantics: true,
                                        errorBuilder: (_, _, _) =>
                                            CNPosterPlaceholder(
                                              title: book.title,
                                              seed: book.id,
                                              showTitle: false,
                                            ),
                                      ),
                                    ),
                                  )
                                : null,
                            title: Text(
                              book.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: book.subtitle.isEmpty
                                ? null
                                : Text(
                                    book.subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            trailing: const Icon(
                              CupertinoIcons.chevron_right,
                              size: 15,
                            ),
                            onTap: _busy
                                ? null
                                : () => _details(
                                    book.id,
                                    book.title,
                                    resume: book.resume,
                                  ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
