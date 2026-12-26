import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationToken;
import 'package:flutter/foundation.dart' show compute;
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'web_comic_http.dart';
import 'web_source_session.dart';

enum _Site {
  essay('www.comic-essay.com', '/archives/'),
  strip('sai-zen-sen.jp', '/comics/twi4/');

  const _Site(this.host, this.imageRoot);
  final String host, imageRoot;

  bool _hosts(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == host &&
      uri.port == 443 &&
      uri.userInfo.isEmpty;

  bool allowsImage(Uri uri) => _hosts(uri) && uri.path.startsWith(imageRoot);

  Uri? local(String? raw, Uri base) {
    if (raw == null || raw.trim().isEmpty) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return null;
    final result = base.resolveUri(uri);
    return _hosts(result) ? result : null;
  }

  String? image(Element? element, Uri base) {
    final uri = local(element?.attributes['src'], base);
    return uri != null && uri.path.startsWith(imageRoot)
        ? uri.toString()
        : null;
  }
}

final _slug = RegExp(r'^[a-zA-Z0-9_-]+$');
final _stripNumber = RegExp(r'^\d+$');

String _id(Object? value) {
  if (value is String && _slug.hasMatch(value)) return value;
  throw FormatException(tr('无法读取当前作品目录，请重新打开后重试。'));
}

/// Public HTML catalogs have no JavaScript dependencies. Parse off the UI
/// isolate, returning only the requested list, work or page addresses.
final class PublisherSource
    implements
        WebChapterImageSession,
        CancellableWebChapterSession,
        CancellableWebCatalogSession {
  PublisherSource.twi4(String id, String name, {WebComicHttp? http})
    : this._(_Site.strip, id, name, http);
  PublisherSource.comicEssay(String id, String name, {WebComicHttp? http})
    : this._(_Site.essay, id, name, http);
  PublisherSource._(this._site, String id, String name, WebComicHttp? http)
    : _http = http ?? WebComicHttp(imageOnly: true),
      metadata = {'key': id, 'name': name, 'settings': const []};

  final _Site _site;
  final WebComicHttp _http;

  // Both publishers host page images on the same origin as their HTML.
  // Reuse its connection across adjacent chapters. Only close() owns it.
  @override
  WebComicHttp get chapterHttp => _http;

  @override
  final Map<String, Object> metadata;
  @override
  Object? get catalogSettings => null;
  List<Map<String, String>>? _index;
  final _indexes = WebSourceRequests<String, List<Map<String, String>>>();
  final _catalogs = WebSourceRequests<String, Map>();
  final _chapters = WebSourceRequests<String, List<String>>();
  bool _closed = false;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _index = null;
    _indexes.cancelAll();
    _catalogs.cancelAll();
    _chapters.cancelAll();
    _http.close();
  }

  void _ensureOpen() {
    if (_closed) throw StateError(tr('书源会话已结束。'));
  }

  Future<T> _share<T>(
    WebSourceRequests<String, T> pending,
    String path,
    T Function(_HtmlPage) parse, {
    CancellationToken? cancellation,
  }) => pending.run(
    path,
    (token) => _read(path, parse, cancellation: token),
    cancellation: cancellation,
  );

  Future<T> _read<T>(
    String path,
    T Function(_HtmlPage) parse, {
    CancellationToken? cancellation,
  }) async {
    final address = Uri.parse('https://${_site.host}$path');
    final response = await _http.read(
      address.toString(),
      limit: 4 * 1024 * 1024,
      cancellation: cancellation,
    );
    cancellation?.throwIfCancelled();
    _ensureOpen();
    if (response.status != 200) {
      throw FormatException(
        trf('网站返回 HTTP {statusCode}。', {'statusCode': response.status}),
      );
    }
    final output = await compute(parse, (
      bytes: response.bytes,
      site: _site,
      address: address,
    ));
    cancellation?.throwIfCancelled();
    _ensureOpen();
    return output;
  }

  @override
  Future<Map> searchWorks(
    String query,
    int page, {
    Object? cursor,
    CancellationToken? cancellation,
    bool refresh = false,
  }) async {
    _ensureOpen();
    cancellation?.throwIfCancelled();
    if (page < 1) throw FormatException(tr('网站搜索响应无效。'));
    final keyword = query.trim();
    if (_site == _Site.strip) {
      // Every keyword filters the same Twi4 index. Join an outstanding
      // download when typing, even if the initial catalog is still loading.
      var works = _index;
      if (works == null || refresh) {
        works = await _share<List<Map<String, String>>>(
          _indexes,
          '/comics/twi4/',
          _stripIndex,
          cancellation: cancellation,
        );
        cancellation?.throwIfCancelled();
        _ensureOpen();
        if (works.isEmpty) throw FormatException(tr('网站搜索响应无效。'));
        _index = works;
      }
      return {
        'more': false,
        'comics': works
            .where((book) => book['title']!.contains(keyword))
            .toList(),
      };
    }
    // Uri.encodeComponent leaves dot segments intact. Do not let a literal
    // dot query normalize to a different publisher route.
    if (keyword == '.' || keyword == '..') {
      return {'comics': const [], 'more': false};
    }
    final root = keyword.isEmpty
        ? '/comics/'
        : '/search/keyword/${Uri.encodeComponent(keyword)}/';
    return _share<Map>(
      _catalogs,
      page > 1 ? '${root}page/$page/' : root,
      _essayIndex,
      cancellation: cancellation,
    );
  }

  @override
  Future<Map> workDetails(
    String comic, {
    CancellationToken? cancellation,
    bool resuming = false,
  }) {
    _ensureOpen();
    final work = _id(comic);
    return _share<Map>(
      _catalogs,
      _site == _Site.strip ? '/comics/twi4/$work/' : '/episode/$work/',
      _directory,
      cancellation: cancellation,
    );
  }

  @override
  Future<List<String>> chapterPages(
    String comic,
    String? episode, {
    CancellationToken? cancellation,
  }) async {
    _ensureOpen();
    final strip = _site == _Site.strip;
    final work = _id(comic);
    final chapter = _id(episode);
    if (strip && !_stripNumber.hasMatch(chapter)) {
      throw FormatException(tr('无法读取当前作品目录，请重新打开后重试。'));
    }
    final pages = await _share<List<String>>(
      _chapters,
      strip ? '/comics/twi4/$work/$chapter.html' : '/read/$work/$chapter.html',
      _pageImages,
      cancellation: cancellation,
    );
    if (pages.isEmpty || pages.length > 20000) {
      throw FormatException(tr('未能取得本章节的完整页图。可以重试或返回作品目录。'));
    }
    return pages;
  }

  @override
  Future<Object?> call(String method, [List args = const []]) async {
    _ensureOpen();
    switch ((method, args)) {
      case ('describe', _):
        return metadata;
      case ('init', _):
      case ('settings', _):
        return null;
      case ('search', [String query, int page, ...]) when page > 0:
        return searchWorks(query, page);
      case ('details', [String id]):
        return workDetails(id);
      case ('chapter', [String id, String? episode]):
        return chapterPages(id, episode);
      case ('image', [String url, ...]):
        final uri = parseWebSourceUri(url);
        if (uri == null || !_site.allowsImage(uri)) {
          throw FormatException(tr('网站图片地址或响应超出阅读器支持的范围。'));
        }
        return {'url': url, 'headers': const <String, String>{}};
      default:
        throw FormatException(tr('不支持此网页操作。'));
    }
  }
}

typedef _HtmlPage = ({Uint8List bytes, _Site site, Uri address});

Document _document(_HtmlPage page) =>
    html.parse(utf8.decode(page.bytes, allowMalformed: true));

// Walk the contents of one result in document order. Parsing CSS selectors
// afresh for each field of every work dominates large publisher indexes.
Iterable<Element> _contents(Element link) sync* {
  final pending = [link];
  while (pending.isNotEmpty) {
    final element = pending.removeLast();
    if (element != link) yield element;
    for (final child in element.nodes.reversed) {
      if (child is Element) pending.add(child);
    }
  }
}

List<Map<String, String>> _stripIndex(_HtmlPage page) {
  final titles = <String, Map<String, String>>{};
  final doc = _document(page);
  for (final link in doc.querySelectorAll('figure a[title][href]')) {
    final uri = page.site.local(link.attributes['href'], page.address);
    final title = link.attributes['title']!.trim();
    if (uri?.pathSegments case [
      'comics',
      'twi4',
      final id,
      '',
    ] when _slug.hasMatch(id) && title.isNotEmpty) {
      titles[id] = {
        'id': id,
        'title': title,
        'subtitle': '',
        'cover':
            ?(page.site.image(
              _contents(link).where((e) => e.localName == 'img').firstOrNull,
              page.address,
            ) ??
            titles[id]?['cover']),
      };
    }
  }
  return titles.values.toList();
}

Map _essayIndex(_HtmlPage page) {
  final doc = _document(page);
  final works = <Map<String, String>>[];
  for (final link in doc.querySelectorAll(
    'a.thum-list__link, a.search-list__link',
  )) {
    final uri = page.site.local(link.attributes['href'], page.address);
    if (uri?.pathSegments case [
      'episode',
      final id,
      '',
    ] when _slug.hasMatch(id)) {
      Element? picture;
      String? label, subtitle, headline, date;
      for (final item in _contents(link)) {
        if (item.localName == 'img') picture ??= item;
        if (!item.attributes.containsKey('class')) continue;
        final classes = item.classes;
        if (classes.contains('search-list__title')) label ??= item.text.trim();
        if (classes.contains('search-list__author') ||
            classes.contains('thum-list__body--title')) {
          subtitle ??= item.text.trim();
        }
        if (classes.contains('thum-list__label--title')) {
          headline ??= item.text.trim();
        }
        if (classes.contains('thum-list__body--head__date')) {
          date ??= item.text.trim();
        }
      }
      final title = label != null && label.isNotEmpty
          ? label
          : picture?.attributes['alt']?.trim() ?? '';
      if (title.isEmpty) continue;
      final note = [
        ?headline,
        ?date,
      ].where((value) => value.isNotEmpty).join(' · ');
      works.add({
        'id': id,
        'title': title,
        'subtitle': subtitle ?? '',
        if (note.isNotEmpty) 'catalogNote': note,
        'cover': ?page.site.image(picture, page.address),
      });
    }
  }
  return {
    'comics': works,
    'more': doc.querySelector('.pager-btn__item._next a[href]') != null,
  };
}

Map _directory(_HtmlPage page) {
  final doc = _document(page);
  final strip = page.site == _Site.strip;
  final work = page.address.pathSegments.where((part) => part.isNotEmpty).last;
  String? field(String name, String css) => strip
      ? doc.querySelector('meta[property="og:$name"]')?.attributes['content']
      : doc.querySelector(css)?.text.trim();
  final entries = doc.querySelectorAll(
    strip ? '#backnumbers li a[href]' : '.episode-list__item--link',
  );
  final chapters = <String, String>{};
  final root = strip ? '/comics/twi4/$work/' : '/read/$work/';
  for (final link in entries.reversed) {
    final uri = page.site.local(link.attributes['href'], page.address);
    if (uri == null) continue;
    if (!uri.path.startsWith(root) || !uri.path.endsWith('.html')) continue;
    final id = uri.path.substring(root.length, uri.path.length - 5);
    final label =
        (strip
                ? link
                : _contents(link)
                      .where(
                        (item) =>
                            item.classes.contains('episode-list__item--title'),
                      )
                      .firstOrNull)
            ?.text
            .trim();
    if (!_slug.hasMatch(id) || label == null || label.isEmpty) continue;
    if (strip && !_stripNumber.hasMatch(id)) continue;
    chapters[id] = label;
  }
  return {
    'title': field('title', '.episode-info__title') ?? work,
    'description': field('description', '.episode-info__synopsis') ?? '',
    'originalLanguage': 'ja',
    'chapters': [
      for (final entry in chapters.entries)
        {'id': entry.key, 'title': entry.value, 'group': ''},
    ],
  };
}

List<String> _pageImages(_HtmlPage page) {
  final selector = page.site == _Site.strip
      ? 'article.comic .section-body img'
      : '.episode-comic__image img';
  return [
    for (final image in _document(page).querySelectorAll(selector))
      ?page.site.image(image, page.address),
  ];
}
