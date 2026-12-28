import 'dart:convert';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'catalog_exception.dart';
import 'catalog_http_client.dart';
import 'catalog_models.dart';
import 'opds_parser.dart';

/// No global index, polling, or recursive crawling. Each call fetches one page.
final class OpdsCatalogClient {
  OpdsCatalogClient(this.http, {this.parser = const OpdsParser()});

  final CatalogHttpClient http;
  final OpdsParser parser;
  final Map<Uri, String> _searchTemplates = {};

  Future<CatalogFeed> browse({
    Uri? uri,
    CancellationToken? cancellation,
    bool revalidate = false,
  }) async {
    final response = await http.get(
      uri ?? http.connection.uri,
      maxBytes: parser.maxBytes,
      headers: {
        'Accept': 'application/atom+xml, application/xml;q=0.9, text/xml;q=0.8',
        if (revalidate) 'Cache-Control': 'no-cache',
      },
      cancellation: cancellation,
    );
    cancellation?.throwIfCancelled();
    return parser.parse(_xml(response), baseUri: response.uri);
  }

  Future<CatalogEntry> details(
    CatalogEntry entry, {
    CancellationToken? cancellation,
  }) async {
    final uri = entry.detailUri;
    if (uri == null) return entry;
    final feed = await browse(uri: uri, cancellation: cancellation);
    if (!feed.isEntry || feed.entries.length != 1) {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('服务器未返回独立的完整条目'),
      );
    }
    return entry.mergeDetails(feed.entries.single);
  }

  Future<CatalogFeed> search(
    CatalogFeed feed,
    String query, {
    CancellationToken? cancellation,
  }) async {
    final searchUri = feed.searchUri;
    if (searchUri == null) {
      throw CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: tr('此目录没有声明服务器搜索，请使用当前目录筛选'),
      );
    }
    var template = _searchTemplates[searchUri];
    if (template == null) {
      final response = await http.get(
        searchUri,
        maxBytes: 256 * 1024,
        headers: const {
          'Accept':
              'application/opensearchdescription+xml, application/xml;q=0.9',
        },
        cancellation: cancellation,
      );
      cancellation?.throwIfCancelled();
      template = parser.parseSearchTemplate(
        _xml(response),
        baseUri: response.uri,
      );
      // Small, session-only metadata cache. No server traversal or hidden fetch.
      if (_searchTemplates.length >= 8)
        _searchTemplates.remove(_searchTemplates.keys.first);
      _searchTemplates[searchUri] = template;
    }
    return browse(
      uri: parser.searchUri(template, query),
      cancellation: cancellation,
    );
  }

  String _xml(CatalogHttpResponse response) {
    final type = response
        .header('content-type')
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (type == 'text/html') {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('服务器返回网页，可能需要登录或目录地址不正确'),
      );
    }
    if (type == 'application/opds+json' || type == 'application/json') {
      throw CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: tr('当前版本支持 OPDS 1.2，请使用服务器的 v1 目录地址'),
      );
    }
    try {
      return utf8.decode(response.body);
    } on FormatException {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('目录必须使用有效的 UTF-8 编码'),
      );
    }
  }

  void dispose() {
    _searchTemplates.clear();
    http.dispose();
  }
}

/// A bounded paging accumulator. It does not fetch anything on its own.
/// Create a new instance when navigating or changing sources; late results are
/// rejected through the caller's CancellationToken and page session identity.
final class CatalogPageAccumulator {
  CatalogPageAccumulator({this.maxPages = 100, this.maxEntries = 5000});

  final int maxPages;
  final int maxEntries;
  final Set<Uri> _visited = {};
  final Set<String> _entryIds = {};
  final List<CatalogEntry> _entries = [];
  Uri? _nextUri;

  List<CatalogEntry> get entries => List.unmodifiable(_entries);
  Uri? get nextUri => _nextUri;

  void add(CatalogFeed feed) {
    if (_visited.contains(feed.uri) || _visited.length >= maxPages) {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('目录分页重复或超过本次浏览限制'),
      );
    }
    _visited.add(feed.uri);
    var added = 0;
    for (final entry in feed.entries) {
      if (entry.identityIsStable && !_entryIds.add(entry.id)) continue;
      if (_entries.length >= maxEntries) {
        _nextUri = null;
        throw CatalogException(
          kind: CatalogErrorKind.invalidResponse,
          message: tr('本次目录结果已达到显示限制，请缩小搜索范围'),
        );
      }
      _entries.add(entry);
      added++;
    }
    // Duplicate-only pages must not trigger an unbounded "load more" cycle.
    _nextUri = added == 0 || _visited.contains(feed.nextUri)
        ? null
        : feed.nextUri;
  }
}
