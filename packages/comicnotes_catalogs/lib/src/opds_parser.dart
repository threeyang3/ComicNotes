import 'dart:convert';
import 'dart:math';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import 'catalog_exception.dart';
import 'catalog_models.dart';

/// Bounded OPDS 1.2 parsing. XML trees are built only after a streaming preflight.
final class OpdsParser {
  const OpdsParser({
    this.maxBytes = 2 * 1024 * 1024,
    this.maxEvents = 30000,
    this.maxDepth = 48,
    this.maxEntries = 500,
    this.maxPageCount = 50000,
  });

  final int maxBytes;
  final int maxEvents;
  final int maxDepth;
  final int maxEntries;
  final int maxPageCount;

  CatalogFeed parse(String xml, {required Uri baseUri}) {
    final document = _document(xml);
    final root = document.rootElement;
    if (root.namespaceUri != atomNamespace ||
        !const {'feed', 'entry'}.contains(root.localName)) {
      throw CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: tr('当前仅支持 OPDS 1.2 Atom 目录'),
      );
    }
    final base = _base(root, baseUri);
    if (root.localName == 'entry') {
      final entry = _entry(root, base, baseUri);
      return CatalogFeed(
        uri: baseUri,
        title: entry.title,
        entries: [entry],
        isEntry: true,
      );
    }
    final entries = <CatalogEntry>[];
    final seen = <String>{};
    for (final element in _children(root, 'entry')) {
      if (entries.length >= maxEntries) throw _invalid(tr('目录单页条目超过限制'));
      final entry = _entry(element, _base(element, base), baseUri);
      if (!entry.identityIsStable || seen.add(entry.id)) entries.add(entry);
    }
    final links = _links(root, base);
    return CatalogFeed(
      uri: baseUri,
      title: _textChild(root, 'title') ?? '',
      entries: List.unmodifiable(entries),
      nextUri: _firstLink(links, (link) => link.rel == 'next')?.uri,
      searchUri: _firstLink(
        links,
        (link) =>
            link.rel == 'search' &&
            link.mimeType == 'application/opensearchdescription+xml',
      )?.uri,
    );
  }

  /// Returns an absolute declared OpenSearch template; no guessed endpoint.
  String parseSearchTemplate(String xml, {required Uri baseUri}) {
    final root = _document(xml).rootElement;
    if (root.localName != 'OpenSearchDescription' ||
        root.namespaceUri != openSearchNamespace) {
      throw _invalid(tr('服务器返回的搜索描述无效'));
    }
    final base = _base(root, baseUri);
    for (final child in root.childElements) {
      if (child.localName != 'Url' ||
          child.namespaceUri != openSearchNamespace) {
        continue;
      }
      final type = child
          .getAttribute('type')
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (type != 'application/atom+xml') continue;
      final method = child.getAttribute('method')?.toUpperCase();
      if (method != null && method != 'GET') continue;
      final template = child.getAttribute('template');
      if (template == null ||
          !(template.contains('{searchTerms}') ||
              template.contains('{searchTerms?}')))
        continue;
      var resolved = _resolveTemplate(_base(child, base), template);
      for (final offset in const {
        'startIndex': 'indexOffset',
        'startPage': 'pageOffset',
      }.entries) {
        final value = int.tryParse(child.getAttribute(offset.value) ?? '1');
        if (value == null || value < 0 || value > 1000000) continue;
        resolved = resolved
            .replaceAll('{${offset.key}}', '$value')
            .replaceAll('{${offset.key}?}', '$value');
      }
      try {
        searchUri(resolved, '');
        return resolved;
      } on CatalogException {
        // A later template may provide the supported basic search interface.
        continue;
      }
    }
    throw CatalogException(
      kind: CatalogErrorKind.unsupported,
      message: tr('服务器未提供可用的 OPDS 搜索模板'),
    );
  }

  /// Unknown required OpenSearch variables fail clearly, not silently misquery.
  Uri searchUri(String template, String query) {
    if (query.length > 1024) throw ArgumentError('Search query is too long');
    final expanded = template.replaceAllMapped(RegExp(r'\{([^{}]+)\}'), (
      match,
    ) {
      final parameter = match.group(1)!;
      final optional = parameter.endsWith('?');
      final name = optional
          ? parameter.substring(0, parameter.length - 1)
          : parameter;
      final value = switch (name) {
        'searchTerms' => query,
        'count' => '50',
        'startIndex' || 'startPage' => '1',
        'language' => '*',
        'inputEncoding' || 'outputEncoding' => 'UTF-8',
        _ => null,
      };
      if (value == null && !optional) {
        throw CatalogException(
          kind: CatalogErrorKind.unsupported,
          message: tr('搜索模板需要当前不支持的参数'),
        );
      }
      return Uri.encodeComponent(value ?? '');
    });
    return Uri.parse(expanded);
  }

  XmlDocument _document(String xml) {
    if (xml.length > maxBytes || utf8.encode(xml).length > maxBytes) {
      throw _invalid(tr('目录响应超过大小限制'));
    }
    if (RegExp(
      r'<!\s*(DOCTYPE|ENTITY)\b',
      caseSensitive: false,
    ).hasMatch(xml)) {
      throw _invalid(tr('不接受包含 DTD 或实体声明的目录'));
    }
    try {
      var events = 0;
      var depth = 0;
      for (final event in parseEvents(
        xml,
        validateDocument: true,
        validateNesting: true,
      )) {
        if (++events > maxEvents) throw _invalid(tr('目录节点超过限制'));
        if (event is XmlStartElementEvent) {
          if (depth + 1 > maxDepth) throw _invalid(tr('目录层级超过限制'));
          if (!event.isSelfClosing) depth++;
        } else if (event is XmlEndElementEvent) {
          depth--;
        } else if (event is XmlDoctypeEvent) {
          throw _invalid(tr('不接受包含 DTD 的目录'));
        }
      }
      return XmlDocument.parse(xml);
    } on CatalogException {
      rethrow;
    } catch (_) {
      throw _invalid(tr('目录 XML 无法解析'));
    }
  }

  CatalogEntry _entry(XmlElement element, Uri base, Uri sourceUri) {
    final declaredId = _textChild(element, 'id');
    final hasId = declaredId != null && declaredId.isNotEmpty;
    final links = _links(element, base);
    CatalogPseLink? pse;
    for (final child in _children(element, 'link')) {
      if (child.getAttribute('rel')?.trim() != pseStreamRelation) continue;
      final type = child
          .getAttribute('type')
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (!const {'image/jpeg', 'image/gif', 'image/png'}.contains(type))
        continue;
      final count = int.tryParse(
        child.getAttribute('count', namespace: pseNamespace) ?? '',
      );
      final href = child.getAttribute('href');
      if (count == null || count < 1 || count > maxPageCount) {
        throw _invalid(tr('按页资源的页数无效或超过限制'));
      }
      if (href == null || !href.contains('{pageNumber}')) continue;
      final template = _resolveTemplate(_base(child, base), href);
      final unknownTemplate = template
          .replaceAll('{pageNumber}', '')
          .replaceAll('{maxWidth}', '');
      if (unknownTemplate.contains('{') || unknownTemplate.contains('}'))
        continue;
      final lastRead = int.tryParse(
        child.getAttribute('lastRead', namespace: pseNamespace) ?? '',
      );
      pse = CatalogPseLink(
        template: template,
        count: count,
        mediaType: type!,
        lastRead: lastRead != null && lastRead >= 1 && lastRead <= count
            ? lastRead
            : null,
        lastReadDate: DateTime.tryParse(
          child.getAttribute('lastReadDate', namespace: pseNamespace) ?? '',
        ),
      );
      break;
    }
    final authors = <String>[];
    for (final author in _children(element, 'author')) {
      final name = _textChild(author, 'name');
      if (name != null && name.isNotEmpty) authors.add(name);
    }
    final content = _textChild(element, 'content');
    return CatalogEntry(
      id: hasId ? declaredId : _temporaryId(),
      title: _textChild(element, 'title') ?? '',
      sourceUri: sourceUri,
      authors: List.unmodifiable(authors),
      summary: content?.isNotEmpty == true
          ? content
          : _textChild(element, 'summary'),
      links: List.unmodifiable(links),
      pse: pse,
      detailUri: _firstLink(
        links,
        (link) =>
            link.rel == 'alternate' &&
            link.mimeType == 'application/atom+xml' &&
            RegExp(
              r'(?:^|;)\s*type\s*=\s*"?entry"?(?:;|$)',
              caseSensitive: false,
            ).hasMatch(link.mediaType ?? ''),
      )?.uri,
      navigationUri: _firstLink(
        links,
        (link) =>
            link.mimeType == 'application/atom+xml' &&
            !RegExp(
              r'(?:^|;)\s*type\s*=\s*"?entry"?(?:;|$)',
              caseSensitive: false,
            ).hasMatch(link.mediaType ?? '') &&
            (const {
                  'subsection',
                  'collection',
                  'alternate',
                }.contains(link.rel) ||
                link.rel.startsWith('http://opds-spec.org/sort/')),
      )?.uri,
      imageUri: _firstLink(
        links,
        (link) => const {
          'http://opds-spec.org/image',
          'http://opds-spec.org/cover',
        }.contains(link.rel),
      )?.uri,
      thumbnailUri: _firstLink(
        links,
        (link) => const {
          'http://opds-spec.org/image/thumbnail',
          'http://opds-spec.org/cover/thumbnail',
        }.contains(link.rel),
      )?.uri,
      updated: _textChild(element, 'updated'),
      published: _textChild(element, 'published'),
      identityIsStable: hasId,
    );
  }

  List<CatalogLink> _links(XmlElement element, Uri base) {
    final result = <CatalogLink>[];
    for (final child in _children(element, 'link')) {
      final href = child.getAttribute('href');
      if (href == null || href.isEmpty || href.length > 8192) continue;
      Uri uri;
      try {
        uri = _base(child, base).resolve(href);
      } on FormatException {
        continue;
      }
      if (!_isHttpUri(uri)) continue;
      result.add(
        CatalogLink(
          uri: uri,
          rel: child.getAttribute('rel')?.trim() ?? 'alternate',
          mediaType: child.getAttribute('type'),
          title: child.getAttribute('title'),
          indirect: child.childElements.any(
            (element) =>
                element.namespaceUri == opdsNamespace &&
                element.localName == 'indirectAcquisition',
          ),
        ),
      );
    }
    return result;
  }

  Uri _base(XmlElement element, Uri inherited) {
    final value =
        element.getAttribute(
          'base',
          namespace: 'http://www.w3.org/XML/1998/namespace',
        ) ??
        element.getAttribute('xml:base');
    if (value == null) return inherited;
    try {
      final resolved = inherited.resolve(value);
      if (!_isHttpUri(resolved)) throw _invalid(tr('目录 xml:base 地址无效'));
      return resolved;
    } on FormatException {
      throw _invalid(tr('目录 xml:base 地址无效'));
    }
  }

  String _resolveTemplate(Uri base, String template) {
    if (template.length > 8192) throw _invalid(tr('目录地址模板超过限制'));
    try {
      final uri = base.resolve(template);
      if (!_isHttpUri(uri)) throw _invalid(tr('目录地址模板无效'));
      return uri
          .toString()
          .replaceAll(RegExp('%7B', caseSensitive: false), '{')
          .replaceAll(RegExp('%7D', caseSensitive: false), '}');
    } on FormatException {
      throw _invalid(tr('目录地址模板无效'));
    }
  }

  bool _isHttpUri(Uri uri) =>
      const {'http', 'https'}.contains(uri.scheme) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  Iterable<XmlElement> _children(XmlElement element, String name) =>
      element.childElements.where(
        (child) =>
            child.namespaceUri == atomNamespace && child.localName == name,
      );

  String? _textChild(XmlElement element, String name) {
    final children = _children(element, name);
    if (children.isEmpty) return null;
    final child = children.first;
    // Atom external content is not fetched implicitly.
    if (child.getAttribute('src') != null) return null;
    final type = child.getAttribute('type');
    var text = child.innerText;
    if (type == 'html' || type == 'xhtml') {
      final source = type == 'xhtml' ? child.innerXml : text;
      // Escaped HTML lives in one XML text node; it needs its own resource
      // budget before parsing and an iterative traversal to avoid deep trees.
      final fragment = html.parseFragment(
        source.length > 32768 ? source.substring(0, 32768) : source,
      );
      final pending = <({dom.Node? node, int depth})>[
        for (final node in fragment.nodes.reversed) (node: node, depth: 1),
      ];
      final plain = StringBuffer();
      var nodes = 0;
      while (pending.isNotEmpty) {
        final item = pending.removeLast();
        final node = item.node;
        if (node == null) {
          plain.writeln();
          continue;
        }
        if (++nodes > 4096 || item.depth > maxDepth) {
          throw _invalid(tr('目录简介的 HTML 超过处理限制'));
        }
        if (node is dom.Text) {
          plain.write(node.data);
        } else if (node is dom.Element &&
            !const {
              'script',
              'style',
              'noscript',
              'template',
              'iframe',
              'object',
            }.contains(node.localName)) {
          final block = const {
            'address',
            'article',
            'aside',
            'blockquote',
            'dd',
            'div',
            'dl',
            'dt',
            'figcaption',
            'figure',
            'footer',
            'h1',
            'h2',
            'h3',
            'h4',
            'h5',
            'h6',
            'header',
            'hr',
            'li',
            'main',
            'nav',
            'ol',
            'p',
            'pre',
            'section',
            'table',
            'tbody',
            'td',
            'th',
            'thead',
            'tr',
            'ul',
          }.contains(node.localName);
          if (block || node.localName == 'br') plain.writeln();
          if (block) pending.add((node: null, depth: 0));
          for (final child in node.nodes.reversed) {
            pending.add((node: child, depth: item.depth + 1));
          }
        }
      }
      // Keep the server's readable paragraph structure without rendering HTML.
      text = plain.toString().replaceAll(RegExp(r'\n{3,}'), '\n\n');
    }
    final clean = text.trim();
    return clean.length <= 32768 ? clean : clean.substring(0, 32768);
  }

  CatalogLink? _firstLink(
    List<CatalogLink> links,
    bool Function(CatalogLink) test,
  ) {
    for (final link in links) {
      if (test(link)) return link;
    }
    return null;
  }

  String _temporaryId() {
    final random = Random.secure();
    return 'missing-id:${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  CatalogException _invalid(String message) => CatalogException(
    kind: CatalogErrorKind.invalidResponse,
    message: message,
  );
}
