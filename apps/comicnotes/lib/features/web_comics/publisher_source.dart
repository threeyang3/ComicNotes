import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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

  Uri? local(String? raw, Uri base) {
    if (raw == null || raw.trim().isEmpty) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return null;
    final result = base.resolveUri(uri);
    return result.scheme == 'https' &&
            result.host == host &&
            result.port == 443 &&
            result.userInfo.isEmpty
        ? result
        : null;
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
final class PublisherSource implements WebSourceSession {
  PublisherSource.twi4(String id, String name, {WebComicHttp? http})
    : this._(_Site.strip, id, name, http);
  PublisherSource.comicEssay(String id, String name, {WebComicHttp? http})
    : this._(_Site.essay, id, name, http);
  PublisherSource._(this._site, String id, String name, WebComicHttp? http)
    : _http = http ?? WebComicHttp(),
      metadata = {'key': id, 'name': name, 'settings': const []};

  final _Site _site;
  final WebComicHttp _http;
  @override
  final Map<String, Object> metadata;
  Future<List<Map<String, String>>>? _index;
  bool _closed = false;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _index = null;
    _http.close();
  }

  void _ensureOpen() {
    if (_closed) throw StateError(tr('书源会话已结束。'));
  }

  Future<T> _read<T>(String path, T Function(_HtmlPage) parse) async {
    final address = Uri.parse('https://${_site.host}$path');
    final response = await _http.read(
      address.toString(),
      limit: 4 * 1024 * 1024,
    );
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
    _ensureOpen();
    return output;
  }

  Future<List<Map<String, String>>> _loadIndex() async {
    try {
      final works = await _read('/comics/twi4/', _stripIndex);
      if (works.isEmpty) throw FormatException(tr('网站搜索响应无效。'));
      return works;
    } catch (_) {
      // Only a successfully parsed index should survive a retry.
      _index = null;
      rethrow;
    }
  }

  Future<Map> _find(String keyword, int page) async {
    if (_site == _Site.strip) {
      final works = await (_index ??= _loadIndex());
      _ensureOpen();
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
    return _read(page > 1 ? '${root}page/$page/' : root, _essayIndex);
  }

  @override
  Future<Object?> call(String method, [List args = const []]) async {
    _ensureOpen();
    final strip = _site == _Site.strip;
    switch ((method, args)) {
      case ('describe', _):
        return metadata;
      case ('init', _):
      case ('settings', _):
        return null;
      case ('search', [String query, int page, ...]) when page > 0:
        return _find(query.trim(), page);
      case ('details', [final id]):
        final work = _id(id);
        return _read(
          strip ? '/comics/twi4/$work/' : '/episode/$work/',
          _directory,
        );
      case ('chapter', [final id, final episode]):
        final work = _id(id);
        final chapter = _id(episode);
        if (strip && !_stripNumber.hasMatch(chapter)) {
          throw FormatException(tr('无法读取当前作品目录，请重新打开后重试。'));
        }
        final pages = await _read(
          strip
              ? '/comics/twi4/$work/$chapter.html'
              : '/read/$work/$chapter.html',
          _pageImages,
        );
        if (pages.isEmpty || pages.length > 20000) {
          throw FormatException(tr('未能取得本章节的完整页图。可以重试或返回作品目录。'));
        }
        return pages;
      case ('image', [String url, ...]):
        return {'url': url, 'headers': const <String, String>{}};
      default:
        throw FormatException(tr('不支持此网页操作。'));
    }
  }
}

typedef _HtmlPage = ({Uint8List bytes, _Site site, Uri address});

Document _document(_HtmlPage page) =>
    html.parse(utf8.decode(page.bytes, allowMalformed: true));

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
            ?(page.site.image(link.querySelector('img'), page.address) ??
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
      final picture = link.querySelector('img');
      String text(String css) => link.querySelector(css)?.text.trim() ?? '';
      final label = text('.search-list__title');
      final title = label.isNotEmpty
          ? label
          : picture?.attributes['alt']?.trim() ?? '';
      if (title.isEmpty) continue;
      final note = [
        text('.thum-list__label--title'),
        text('.thum-list__body--head__date'),
      ].where((value) => value.isNotEmpty).join(' · ');
      works.add({
        'id': id,
        'title': title,
        'subtitle': text('.search-list__author, .thum-list__body--title'),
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
        (strip ? link : link.querySelector('.episode-list__item--title'))?.text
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
