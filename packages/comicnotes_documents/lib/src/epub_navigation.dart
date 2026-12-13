part of 'epub_document.dart';

const _epubXmlLimit = 8 * 1024 * 1024;
const _epubOps = 'http://www.idpf.org/2007/ops';
const _ncxMedia = 'application/x-dtbncx+xml';

Future<XmlDocument> _epubXml(ZipResourceArchive archive, String path) async =>
    XmlDocument.parse(
      utf8.decode(await archive.read(path, maxBytes: _epubXmlLimit)),
    );

List<XmlElement> _epubImages(XmlElement body) => body.descendants
    .whereType<XmlElement>()
    .where(
      (element) => element.name.local == 'img' || element.name.local == 'image',
    )
    .toList();

class _EpubPageTarget {
  const _EpubPageTarget({
    required this.path,
    required this.contentDocument,
    required this.image,
    required this.fragments,
  });

  final String path;
  final bool contentDocument;
  final int? image;
  final Set<String> fragments;
}

Set<String> _uniqueEpubIds(XmlDocument xml) {
  final ids = <String, int>{};
  for (final node in EpubComicDocument._elements(xml, '*')) {
    final id = node.getAttribute('id');
    if (id != null && id.isNotEmpty) {
      ids.update(id, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  return ids.keys.where((id) => ids[id] == 1).toSet();
}

class _EpubTargetIndex {
  _EpubTargetIndex(List<_EpubPageTarget> pages) {
    for (final (index, target) in pages.indexed) {
      if (target.image == null || target.image == 0) {
        _add((target.path, null), index);
      }
      if (target.contentDocument && target.image == null) {
        _markupPaths.add(target.path);
      }
      for (final id in target.fragments) {
        _add((target.path, id), index);
      }
    }
  }

  final _lookup = <(String, String?), int?>{};
  final _markupPaths = <String>{};

  void _add((String, String?) target, int index) {
    _lookup[target] = _lookup.containsKey(target) ? null : index;
  }

  int? at(String path, String? fragment) => _lookup[(path, fragment)];

  bool canLazyLoadFragments(String path) => _markupPaths.contains(path);

  (String path, String? fragment)? parseHref(String base, String href) {
    try {
      final uri = Uri.parse(href);
      final path = uri.path.isEmpty && uri.hasFragment
          ? base
          : EpubComicDocument._resolve(base, href);
      final id = uri.hasFragment ? Uri.decodeComponent(uri.fragment) : null;
      return (path, id == '' ? null : id);
    } on FormatException {
      return null;
    } on ComicDocumentException {
      return null;
    }
  }
}

class _EpubNavigation {
  const _EpubNavigation({this.xhtml, this.ncx});
  final List<ComicChapter>? xhtml, ncx;
  List<ComicChapter> get chapters {
    // Some generators label every page and put those links in navMap. This
    // is a page index, so fall back to the printed TOC or manual review.
    bool hasChapters(List<ComicChapter>? entries) {
      if (entries == null || entries.isEmpty) return false;
      final pages = entries
          .where((entry) => _pageOnly.hasMatch(entry.title))
          .length;
      return pages < entries.length &&
          !(pages >= 8 && pages * 10 >= entries.length * 9);
    }

    if (hasChapters(xhtml)) return xhtml!;
    if (hasChapters(ncx)) return ncx!;
    return const [];
  }

  static final _pageOnly = RegExp(
    r'^(?:第\s*[0-9]+\s*(?:頁|页|ページ)|(?:page\s*)?[0-9]+)$', // l10n-ignore
    caseSensitive: false,
  );
}

class _EpubPackageNavigation {
  _EpubPackageNavigation(this.document, this.path)
    : manifest = EpubComicDocument._elements(document, 'manifest').single,
      spine = EpubComicDocument._elements(document, 'spine').single;

  final XmlDocument document;
  final String path;
  final XmlElement manifest, spine;
  Iterable<XmlElement> get items =>
      manifest.childElements.where((e) => e.name.local == 'item');
  bool get epub3 =>
      document.rootElement.getAttribute('version')?.startsWith('3.') == true;
  bool get epub2 =>
      document.rootElement.getAttribute('version')?.startsWith('2.') == true;
  XmlElement? get nav => _one(
    items.where(
      (e) => (e.getAttribute('properties') ?? '')
          .split(RegExp(r'\s+'))
          .contains('nav'),
    ),
  );
  XmlElement? get ncx {
    final toc = spine.getAttribute('toc');
    if (toc == null)
      return _one(
        items.where((e) => e.getAttribute('media-type') == _ncxMedia),
      );
    final item = _one(items.where((e) => e.getAttribute('id') == toc));
    if (item == null || item.getAttribute('media-type') != _ncxMedia) {
      throw ComicDocumentException(tr('EPUB 的 spine toc 没有指向有效的 NCX。'));
    }
    return item;
  }

  String resource(XmlElement item) =>
      EpubComicDocument._resolve(path, item.getAttribute('href') ?? '');
}

XmlElement? _one(Iterable<XmlElement> entries) {
  final iterator = entries.iterator;
  if (!iterator.moveNext()) return null;
  final value = iterator.current;
  if (iterator.moveNext()) {
    throw ComicDocumentException(tr('EPUB 存在多个同类目录，无法安全确定要修改哪一个。'));
  }
  return value;
}

XmlElement? _tocNav(XmlDocument xml) => _one(
  EpubComicDocument._elements(xml, 'nav').where(
    (nav) => (nav.getAttribute('type', namespace: _epubOps) ?? '')
        .split(RegExp(r'\s+'))
        .contains('toc'),
  ),
);

Future<_EpubNavigation> _readEpubNavigation(
  ZipResourceArchive archive,
  XmlDocument package,
  String packagePath,
  _EpubTargetIndex index, {
  bool lazyFragments = false,
}) async {
  final layout = _EpubPackageNavigation(package, packagePath);
  final fragmentCache = <String, Future<Set<String>>>{};

  Future<Set<String>> loadFragments(String targetPath) =>
      fragmentCache.putIfAbsent(targetPath, () async {
        final xml = await _textEpubXml(archive, targetPath);
        return _uniqueEpubIds(xml);
      });

  Future<int?> resolveHref(String base, String href) async {
    final parsed = index.parseHref(base, href);
    if (parsed == null) return null;
    final (targetPath, fragment) = parsed;
    final direct = index.at(targetPath, fragment);
    if (direct != null ||
        !lazyFragments ||
        fragment == null ||
        !index.canLazyLoadFragments(targetPath)) {
      return direct;
    }
    final page = index.at(targetPath, null);
    if (page == null) return null;
    final ids = await loadFragments(targetPath);
    return ids.contains(fragment) ? page : null;
  }

  Future<List<ComicChapter>?> read({required bool xhtml}) async {
    try {
      final item = xhtml ? layout.nav : layout.ncx;
      if (item == null) return null;
      final path = layout.resource(item);
      final xml = await _epubXml(archive, path);
      final root = xhtml
          ? _tocNav(xml)
          : _one(EpubComicDocument._elements(xml, 'navMap'));
      if (root == null) return const [];
      final chapters = <ComicChapter>[];
      final owners = <XmlNode, String>{};
      for (final node in EpubComicDocument._elements(
        root,
        xhtml ? 'a' : 'navPoint',
      ).take(4096)) {
        final href = xhtml
            ? node.getAttribute('href')
            : node.childElements
                  .where((c) => c.name.local == 'content')
                  .firstOrNull
                  ?.getAttribute('src');
        final label = xhtml
            ? node.innerText
            : node.childElements
                  .where((c) => c.name.local == 'navLabel')
                  .firstOrNull
                  ?.innerText;
        final title = label?.trim() ?? '';
        final page = href == null ? null : await resolveHref(path, href);
        if (page != null && title.isNotEmpty && title.length <= 4096) {
          final id = 'epub-chapter-${chapters.length + 1}';
          final owner = xhtml
              ? node.ancestors
                    .whereType<XmlElement>()
                    .where((e) => e.name.local == 'li')
                    .firstOrNull
              : node;
          final parentId = owner?.ancestors
              .map((e) => owners[e])
              .nonNulls
              .firstOrNull;
          if (owner != null) owners[owner] = id;
          chapters.add(
            ComicChapter(
              id: id,
              parentId: parentId,
              title: title,
              pageIndex: page,
              fragment: index.parseHref(path, href!)?.$2,
            ),
          );
        }
      }
      return List.unmodifiable(chapters);
    } on Exception {
      // A broken optional outline must not prevent reading the original pages.
      return const [];
    }
  }

  final (xhtml, ncx) = await (read(xhtml: true), read(xhtml: false)).wait;
  return _EpubNavigation(xhtml: xhtml, ncx: ncx);
}

XmlElement _epubElement(
  String name, {
  String? prefix,
  Map<String, String> attributes = const {},
  List<XmlNode> children = const [],
}) => XmlElement(XmlName(name, prefix), [
  for (final entry in attributes.entries)
    XmlAttribute(XmlName.fromString(entry.key), entry.value),
], children);

String _epubHref(String from, String path, [String? fragment]) {
  final relative = p.posix.relative(path, from: p.posix.dirname(from));
  return "${relative.split('/').map(Uri.encodeComponent).join('/')}${fragment == null ? '' : '#${Uri.encodeComponent(fragment)}'}";
}

typedef EpubChapterAnchor = ({String resource, String? fragment});
typedef EpubNavigationPlan = ({
  Map<String, Uint8List> updates,
  List<EpubChapterAnchor> anchors,
});

/// Validate the parent graph before creating any XML. Each parent retains its
/// children in caller order. Both exported formats use the same traversal.
final class _EpubOutline {
  _EpubOutline(List<ComicChapter> chapters) : chapters = chapters {
    final ids = <String, int>{};
    for (final (i, chapter) in chapters.indexed) {
      final id = chapter.id;
      if (id != null) {
        if (id.trim().isEmpty || ids.containsKey(id)) _invalid();
        ids[id] = i;
      }
    }
    final children = <int?, List<int>>{};
    for (final (i, chapter) in chapters.indexed) {
      final id = chapter.parentId;
      final parent = ids[id];
      if (id != null && parent == null) _invalid();
      parents.add(parent);
      (children[parent] ??= []).add(i);
    }
    final pending = [
      for (final i in (children[null] ?? const <int>[]).reversed) (i, 1),
    ];
    while (pending.isNotEmpty) {
      final (i, depth) = pending.removeLast();
      // Bound the recursion used internally by the XML serializer.
      if (depth > 64) _invalid();
      if (depth > maxDepth) maxDepth = depth;
      order.add(i);
      for (final child in (children[i] ?? const <int>[]).reversed) {
        pending.add((child, depth + 1));
      }
    }
    if (order.length != chapters.length) _invalid();
  }

  final List<ComicChapter> chapters;
  final parents = <int?>[];
  final order = <int>[];
  int maxDepth = 0;

  Never _invalid() =>
      throw ComicDocumentException(tr('EPUB 目录的章节标识重复、父章节缺失、存在循环或层级超过 64 层。'));

  bool matches(
    List<ComicChapter> actual,
    List<_EpubPageTarget> pages,
    List<EpubChapterAnchor>? anchors,
  ) {
    if (actual.length != chapters.length ||
        (anchors != null && anchors.length != chapters.length))
      return false;
    final ids = <int, String?>{};
    for (final (position, i) in order.indexed) {
      final got = actual[position];
      final expected = chapters[i];
      final parent = parents[i];
      final anchor = anchors?[i];
      if (got.title != expected.title.trim() ||
          got.pageIndex != expected.pageIndex ||
          got.parentId != (parent == null ? null : ids[parent]) ||
          (anchor != null &&
              (anchor.fragment != got.fragment ||
                  anchor.resource != pages[got.pageIndex].path)) ||
          (expected.fragment != null && expected.fragment != got.fragment)) {
        return false;
      }
      ids[i] = got.id;
    }
    return true;
  }
}

Future<EpubNavigationPlan> _planEpubNavigation(
  ZipResourceArchive archive,
  String packagePath,
  List<_EpubPageTarget> pages,
  List<ComicChapter>? chapters,
  Map<String, String?> metadata,
) async {
  if ((chapters == null && metadata.isEmpty) ||
      (chapters != null &&
          (chapters.isEmpty ||
              chapters.length > 4096 ||
              chapters.any(
                (c) =>
                    c.pageIndex < 0 ||
                    c.pageIndex >= pages.length ||
                    c.title.trim().isEmpty ||
                    c.title.length > 4096 ||
                    c.title.runes.any(
                      (r) => r < 32 && r != 9 && r != 10 && r != 13,
                    ),
              )))) {
    throw ComicDocumentException(tr('EPUB 导出需要有效且已核对的章节。'));
  }
  final package = _EpubPackageNavigation(
    await _epubXml(archive, packagePath),
    packagePath,
  );
  if (!package.epub2 && !package.epub3) {
    throw ComicDocumentException(tr('当前只导出 EPUB 2 或 EPUB 3 的原生目录。'));
  }
  final updates = <String, Uint8List>{};
  void write(String path, XmlDocument document) {
    final bytes = Uint8List.fromList(utf8.encode(document.toXmlString()));
    if (bytes.length > _epubXmlLimit) {
      throw ComicDocumentException(tr('EPUB 目录资源过大。'));
    }
    updates[path] = bytes;
  }

  if (metadata.isNotEmpty || package.epub3) {
    _editEpubMetadata(package, metadata);
  }
  if (chapters == null) {
    write(packagePath, package.document);
    return (updates: updates, anchors: const <EpubChapterAnchor>[]);
  }
  final outline = _EpubOutline(chapters);
  final anchors = _EpubTargetIndex(pages);
  final loadedFragments = <String>{};
  final targets = <({ComicChapter chapter, String path, String? id})>[];
  final editedMarkup = <String, XmlDocument>{};
  final addedAnchors = <int, String>{};
  for (final chapter in chapters) {
    final page = pages[chapter.pageIndex];
    if (!page.contentDocument) {
      throw ComicDocumentException(tr('此章节直接指向图片资源，缺少 EPUB 阅读页，不能写入原生目录。'));
    }
    String? fragment = chapter.fragment;
    if (fragment != null) {
      // A fast reopen only indexed the spine. Load IDs from the referenced
      // resource on demand, and never silently retarget an explicit fragment.
      if (anchors.at(page.path, fragment) == null &&
          anchors.canLazyLoadFragments(page.path) &&
          anchors.at(page.path, null) == chapter.pageIndex &&
          loadedFragments.add(page.path)) {
        final ids = _uniqueEpubIds(await _textEpubXml(archive, page.path));
        for (final id in ids) {
          if (!anchors._lookup.containsKey((page.path, id))) {
            anchors._add((page.path, id), chapter.pageIndex);
          }
        }
      }
      if (anchors.at(page.path, fragment) != chapter.pageIndex) {
        throw ComicDocumentException(tr('EPUB 章节指定的元素 ID 不存在、重复或与目标页不符。'));
      }
    } else if (anchors.at(page.path, null) != chapter.pageIndex) {
      fragment =
          addedAnchors[chapter.pageIndex] ??
          page.fragments
              .where((id) => anchors.at(page.path, id) == chapter.pageIndex)
              .firstOrNull;
      if (fragment == null && page.image != null) {
        // For multiple images in a single content document, add an anchor
        // to the corresponding image block without changing its layout.
        if (pages
                .where((p) => p.path == page.path && p.image == page.image)
                .length !=
            1) {
          throw ComicDocumentException(
            tr('EPUB 的同一阅读页重复出现在 spine 中，无法区分章节落点。'),
          );
        }
        final xml = editedMarkup[page.path] ??= await _epubXml(
          archive,
          page.path,
        );
        final body =
            EpubComicDocument._elements(xml, 'body').firstOrNull ??
            xml.rootElement;
        final images = _epubImages(body);
        final block = images[page.image!].parent;
        if (block is! XmlElement || block.getAttribute('id') != null) {
          throw ComicDocumentException(tr('EPUB 一页多图的现有锚点无法区分，未生成错误目录。'));
        }
        final ids = EpubComicDocument._elements(
          xml,
          '*',
        ).map((n) => n.getAttribute('id')).toSet();
        var id = 'manjian-page-${chapter.pageIndex + 1}';
        while (ids.contains(id)) {
          id = '$id-anchor';
        }
        block.setAttribute('id', id);
        fragment = id;
        addedAnchors[chapter.pageIndex] = id;
        anchors._add((page.path, fragment), chapter.pageIndex);
      }
      if (fragment == null) {
        throw ComicDocumentException(tr('EPUB 的章节落点无法用唯一的阅读页链接表示。'));
      }
    }
    targets.add((chapter: chapter, path: page.path, id: fragment));
  }
  for (final entry in editedMarkup.entries) {
    write(entry.key, entry.value);
  }

  var packageChanged = metadata.isNotEmpty || package.epub3;
  XmlElement addManifest(String name, String media, {bool nav = false}) {
    final ids = EpubComicDocument._elements(
      package.document,
      '*',
    ).map((node) => node.getAttribute('id')).toSet();
    var id = nav ? 'manjian-nav' : 'manjian-ncx';
    var suffix = 1;
    final extension = p.posix.extension(name);
    final stem = p.posix.basenameWithoutExtension(name);
    var href = name;
    while (archive.contains(p.posix.join(p.posix.dirname(packagePath), href)) ||
        package.items.any((item) => item.getAttribute('href') == href)) {
      href = '$stem-${suffix++}$extension';
    }
    while (ids.contains(id)) {
      id = '$id-${suffix++}';
    }
    final item = _epubElement(
      'item',
      prefix: package.manifest.name.prefix,
      attributes: {
        'id': id,
        'href': href,
        'media-type': media,
        if (nav) 'properties': 'nav',
      },
    );
    package.manifest.children.add(item);
    packageChanged = true;
    return item;
  }

  if (package.epub3) {
    final existing = package.nav;
    final item =
        existing ??
        addManifest('manjian-nav.xhtml', 'application/xhtml+xml', nav: true);
    final path = package.resource(item);
    final xml = existing == null
        ? XmlDocument.parse(
            tr(
              '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>目录</title></head><body/></html>',
            ),
          )
        : await _epubXml(archive, path);
    final body = EpubComicDocument._elements(xml, 'body').single;
    final toc =
        _tocNav(xml) ??
        _epubElement(
          'nav',
          prefix: body.name.prefix,
          attributes: {'xmlns:epub': _epubOps, 'epub:type': 'toc'},
          children: [
            _epubElement(
              'h1',
              prefix: body.name.prefix,
              children: [XmlText(tr('目录'))],
            ),
          ],
        );
    if (toc.parent == null) body.children.add(toc);
    for (final old
        in toc.childElements.where((e) => e.name.local == 'ol').toList()) {
      old.parent!.children.remove(old);
    }
    final prefix = toc.name.prefix;
    final items = <int, XmlElement>{};
    final lists = <int?, XmlElement>{};
    for (final i in outline.order) {
      final target = targets[i];
      final parent = outline.parents[i];
      final list = lists.putIfAbsent(parent, () {
        final ol = _epubElement('ol', prefix: prefix);
        (parent == null ? toc : items[parent]!).children.add(ol);
        return ol;
      });
      final li = _epubElement(
        'li',
        prefix: prefix,
        children: [
          _epubElement(
            'a',
            prefix: prefix,
            attributes: {'href': _epubHref(path, target.path, target.id)},
            children: [XmlText(target.chapter.title.trim())],
          ),
        ],
      );
      list.children.add(li);
      items[i] = li;
    }
    write(path, xml);
  }

  final existingNcx = package.ncx;
  if (package.epub2 || existingNcx != null) {
    final item = existingNcx ?? addManifest('manjian-toc.ncx', _ncxMedia);
    final path = package.resource(item);
    final xml = existingNcx == null
        ? _newNcx(package.document)
        : await _epubXml(archive, path);
    final navMap = _one(EpubComicDocument._elements(xml, 'navMap'));
    if (navMap == null) throw ComicDocumentException(tr('NCX 缺少 navMap。'));
    final wantsPlayOrder =
        package.epub2 ||
        EpubComicDocument._elements(
          xml,
          'navPoint',
        ).any((e) => e.getAttribute('playOrder') != null);
    final ids = EpubComicDocument._elements(
      xml,
      '*',
    ).map((e) => e.getAttribute('id')).toSet();
    final prefix = navMap.name.prefix;
    navMap.children.removeWhere(
      (n) => n is XmlElement && n.name.local == 'navPoint',
    );
    final points = <int, XmlElement>{};
    for (final i in outline.order) {
      final target = targets[i];
      var id = 'manjian-chapter-${i + 1}';
      while (!ids.add(id)) {
        id = '$id-new';
      }
      final point = _epubElement(
        'navPoint',
        prefix: prefix,
        attributes: {'id': id},
        children: [
          _epubElement(
            'navLabel',
            prefix: prefix,
            children: [
              _epubElement(
                'text',
                prefix: prefix,
                children: [XmlText(target.chapter.title.trim())],
              ),
            ],
          ),
          _epubElement(
            'content',
            prefix: prefix,
            attributes: {'src': _epubHref(path, target.path, target.id)},
          ),
        ],
      );
      final parent = outline.parents[i];
      (parent == null ? navMap : points[parent]!).children.add(point);
      points[i] = point;
    }
    if (wantsPlayOrder) _ncxPlayOrder(xml, path, anchors);
    final head = EpubComicDocument._elements(xml, 'head').firstOrNull;
    final depth = EpubComicDocument._elements(
      xml,
      'meta',
    ).where((e) => e.getAttribute('name') == 'dtb:depth').firstOrNull;
    if (depth != null) {
      depth.setAttribute('content', '${outline.maxDepth}');
    } else if (head != null) {
      head.children.add(
        _epubElement(
          'meta',
          prefix: head.name.prefix,
          attributes: {'name': 'dtb:depth', 'content': '${outline.maxDepth}'},
        ),
      );
    }
    write(path, xml);
    if (package.spine.getAttribute('toc') != item.getAttribute('id')) {
      package.spine.setAttribute('toc', item.getAttribute('id'));
      packageChanged = true;
    }
  }
  if (packageChanged) write(packagePath, package.document);
  return (
    updates: updates,
    anchors: [
      for (final target in targets)
        (resource: target.path, fragment: target.id),
    ],
  );
}

XmlDocument _newNcx(XmlDocument opf) {
  final idRef = opf.rootElement.getAttribute('unique-identifier');
  final uid = idRef == null
      ? null
      : EpubComicDocument._elements(opf, 'identifier')
            .where((element) => element.getAttribute('id') == idRef)
            .firstOrNull
            ?.innerText
            .trim();
  if (uid == null || uid.isEmpty) {
    throw ComicDocumentException(tr('EPUB 2 缺少建立 NCX 所需的书籍标识。'));
  }
  final title =
      EpubComicDocument._elements(opf, 'title').firstOrNull?.innerText ?? '目录';
  return XmlDocument([
    _epubElement(
      'ncx',
      attributes: {
        'xmlns': 'http://www.daisy.org/z3986/2005/ncx/',
        'version': '2005-1',
      },
      children: [
        _epubElement(
          'head',
          children: [
            for (final entry in {
              'dtb:uid': uid,
              'dtb:depth': '1',
              'dtb:totalPageCount': '0',
              'dtb:maxPageNumber': '0',
            }.entries)
              _epubElement(
                'meta',
                attributes: {'name': entry.key, 'content': entry.value},
              ),
          ],
        ),
        _epubElement(
          'docTitle',
          children: [
            _epubElement('text', children: [XmlText(title)]),
          ],
        ),
        _epubElement('navMap'),
      ],
    ),
  ]);
}

void _ncxPlayOrder(XmlDocument xml, String path, _EpubTargetIndex anchors) {
  // Different text anchors can share a spine item. Reuse playOrder only
  // for identical destinations, not every destination on that XHTML page.
  final targets = <int, Map<String?, List<XmlElement>>>{};
  for (final node in EpubComicDocument._elements(xml, '*').where(
    (e) => {'navPoint', 'navTarget', 'pageTarget'}.contains(e.name.local),
  )) {
    final src = node.childElements
        .where((e) => e.name.local == 'content')
        .firstOrNull
        ?.getAttribute('src');
    final target = src == null ? null : anchors.parseHref(path, src);
    final page = target == null ? null : anchors.at(target.$1, target.$2);
    if (page == null || target == null) {
      throw ComicDocumentException(tr('NCX 包含不在漫画阅读顺序中的页码项，未重排原目录。'));
    }
    ((targets[page] ??= {})[target.$2] ??= []).add(node);
  }
  var order = 0;
  for (final index in targets.keys.toList()..sort()) {
    for (final group in targets[index]!.values) {
      order++;
      for (final node in group) {
        node.setAttribute('playOrder', '$order');
      }
    }
  }
}
