part of 'epub_document.dart';

/// Routes EPUBs without changing the established image-comic identity scheme.
abstract final class EpubDocument {
  static Future<ComicDocument> openSource(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    // Imported image comics must keep their exact page IDs and fingerprint.
    if (expectedFingerprint?.startsWith('epub-v1:') == true) {
      return EpubComicDocument.openSource(
        source,
        id: id,
        pageMap: pageMap,
        expectedFingerprint: expectedFingerprint,
      );
    }
    final archive = await ZipResourceArchive.open(source);
    try {
      final package = await _TextEpubPackage.read(archive);
      var isText = expectedFingerprint?.startsWith('epub-text-v1:') == true;
      // Fixed-layout image comics keep the established batched/warmed scan.
      // Prose in this route is an unsupported fixed layout, never reflowed.
      if (package.fixedLayout &&
          !isText &&
          package.spine.every((item) => item.linear)) {
        try {
          return await EpubComicDocument._openArchive(
            archive,
            id: id,
            pageMap: pageMap,
            expectedFingerprint: expectedFingerprint,
          );
        } on ComicDocumentException catch (error) {
          if (error.message.contains('文字或复合版面')) {
            // l10n-ignore
            throw ComicDocumentException(
              tr('此 EPUB 使用固定版式的文字或复合页面，当前文字阅读器仅支持可重排版式。'),
            );
          }
          rethrow;
        }
      }
      final classifiedPages = <_EpubSpinePage>[];
      if (!isText) {
        final imageResources = {
          for (final item in package.manifest.values)
            if (EpubComicDocument._imageTypes.contains(item.type)) item.path,
        };
        // Stop at the first non-image section. In particular, a cover followed
        // by prose never warms/downloads the remainder of a remote text book.
        final candidates = package.spine
            .where((item) => item.linear)
            .followedBy(package.spine.where((item) => !item.linear));
        for (final item in candidates) {
          final resource = package.manifest[item.id]!;
          final markup =
              EpubComicDocument._pageMarkupTypes.contains(resource.type)
              ? await _textEpubXml(archive, resource.path)
              : null;
          try {
            final pages = EpubComicDocument._spinePages(
              archive,
              resource,
              markup,
              imageResources,
            ).toList(growable: false);
            // A linked appendix can contain prose even when every linear
            // section is an image. Preserve it in the text reader, but keep
            // non-linear image pages out of the established comic page map.
            if (item.linear) classifiedPages.addAll(pages);
          } on ComicDocumentException {
            isText = true;
            break;
          }
        }
      }
      if (!isText) {
        return await EpubComicDocument._openArchive(
          archive,
          id: id,
          pageMap: pageMap,
          expectedFingerprint: expectedFingerprint,
          classifiedPages: classifiedPages,
        );
      }
      if (package.fixedLayout) {
        throw ComicDocumentException(
          tr('此 EPUB 使用固定版式的文字或复合页面，当前文字阅读器仅支持可重排版式。'),
        );
      }
      return await EpubTextDocument._open(
        archive,
        package,
        id: id,
        pageMap: pageMap,
        expectedFingerprint: expectedFingerprint,
      );
    } catch (error) {
      await archive.close();
      if (error is ComicDocumentException || error is SourceException) rethrow;
      throw ComicDocumentException(trf('无法解析 EPUB：{error}', {'error': error}));
    }
  }
}

/// Chapter resources stay in the original archive. No extraction, whole-book
/// byte buffer, global pagination pass or duplicate remote download is needed.
final class EpubTextDocument extends ComicDocument
    implements
        ComicPresentation,
        ComicInfoDocument,
        EpubResourceDocument,
        ComicReadShutdown {
  EpubTextDocument._({
    required ZipResourceArchive archive,
    required _TextEpubPackage package,
    required this.id,
    required this.fingerprint,
    required this.pages,
    required this.epubPublication,
    required this.embeddedComicInfo,
  }) : _archive = archive,
       _package = package;

  final ZipResourceArchive _archive;
  final _TextEpubPackage _package;
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  @override
  final List<ComicPage> pages;
  @override
  final EpubPublication epubPublication;
  @override
  final ComicInfo embeddedComicInfo;
  @override
  bool get rightToLeft => epubPublication.rightToLeft;

  static Future<EpubTextDocument> _open(
    ZipResourceArchive archive,
    _TextEpubPackage package, {
    required DocumentId id,
    required List<DocumentPage> pageMap,
    required String? expectedFingerprint,
  }) async {
    final version = package.xml.rootElement.getAttribute('version') ?? '';
    if (!version.startsWith('2.') && !version.startsWith('3.')) {
      throw ComicDocumentException(tr('当前文字阅读器支持 EPUB 2 和 EPUB 3。'));
    }
    for (final item in package.spine) {
      if (package.manifest[item.id]!.type != 'application/xhtml+xml') {
        throw ComicDocumentException(tr('文字 EPUB 的阅读顺序包含不支持的页面类型。'));
      }
    }
    final fingerprintInput = [
      package.path,
      for (final locator in archive.resourceLocators) locator.toJson(),
    ];
    final digest = sha256.convert(utf8.encode(jsonEncode(fingerprintInput)));
    final fingerprint = 'epub-text-v1:$digest';
    if (expectedFingerprint != null && expectedFingerprint != fingerprint) {
      throw ComicDocumentException(tr('EPUB 内容或阅读顺序已改变，请重新导入。'));
    }
    final navigation = await package.readNavigation(archive);
    final language = package.field('language');
    final chapters = <ComicChapter>[];
    final parentIds = <int, String>{};
    for (final item in navigation) {
      final id = 'epub-chapter-${chapters.length + 1}';
      String? fragment;
      try {
        final uri = Uri.parse(item.href);
        if (uri.hasFragment) fragment = Uri.decodeComponent(uri.fragment);
      } on FormatException {
        // Invalid optional navigation must not make the text unreadable.
      }
      chapters.add(
        ComicChapter(
          id: id,
          parentId: parentIds[item.depth - 1],
          title: item.title,
          pageIndex: item.spineIndex,
          fragment: fragment,
        ),
      );
      parentIds.removeWhere((depth, _) => depth > item.depth);
      parentIds[item.depth] = id;
    }
    final embedded = _epubComicInfo(package.xml, chapters);
    final title = embedded?.title ?? package.field('title') ?? 'EPUB';
    final titles = <int, String>{};
    for (final item in navigation) {
      titles.putIfAbsent(item.spineIndex, () => item.title);
    }
    final publication = EpubPublication(
      packagePath: package.path,
      title: title,
      language: language,
      rightToLeft: package.rightToLeft,
      spine: [
        for (final (index, item) in package.spine.indexed)
          EpubSpineItem(
            index: index,
            path: package.manifest[item.id]!.path,
            mediaType: package.manifest[item.id]!.type,
            title: titles[index] ?? trf('第 {index} 节', {'index': index + 1}),
            linear: item.linear,
          ),
      ],
      navigation: navigation,
    );
    final saved = {for (final page in pageMap) page.pageIndex: page.id};
    return EpubTextDocument._(
      archive: archive,
      package: package,
      id: id,
      fingerprint: fingerprint,
      pages: List.unmodifiable([
        for (final item in publication.spine)
          ComicPage(
            id:
                saved[item.index] ??
                PageId('${id.value}/epub-text/${item.index}'),
            index: item.index,
            locator: archive.locator(item.path),
            chapterResource: item.path,
            name: item.title,
            size: archive.locator(item.path).uncompressedSize,
          ),
      ]),
      epubPublication: publication,
      embeddedComicInfo: ComicInfo(
        title: title,
        series: embedded?.series,
        number: embedded?.number,
        writer: embedded?.writer,
        penciller: embedded?.penciller,
        translator: embedded?.translator,
        publisher: embedded?.publisher,
        gtin: embedded?.gtin,
        releaseDate: embedded?.releaseDate,
        languageIso: language,
        summary: package.field('description'),
        chapters: chapters,
      ),
    );
  }

  List<_EpubPageTarget> get _spineTargets => [
    for (final item in epubPublication.spine)
      _EpubPageTarget(
        path: item.path,
        contentDocument: true,
        image: null,
        fragments: const {},
      ),
  ];

  /// A text EPUB uses spine indices, including non-linear items. Only existing
  /// element IDs can be used for in-section links. Never add IDs to the prose.
  Future<EpubNavigationPlan> planNavigation(
    List<ComicChapter>? chapters, {
    Map<String, String?> metadata = const {},
  }) async {
    if (chapters == null) return planMetadata(metadata);
    final package = _EpubPackageNavigation(_package.xml, _package.path);
    final resources = {for (final item in epubPublication.spine) item.path};
    final xmlBase = EpubComicDocument._elements(
      _package.xml,
      '*',
    ).any((e) => e.getAttribute('xml:base') != null);
    final container = await _textEpubXml(_archive, 'META-INF/container.xml');
    Never unsafe() =>
        throw ComicDocumentException(tr('文字 EPUB 的目录与正文资源无法安全分离，未导出。'));
    if (xmlBase ||
        _archive.contains('META-INF/signatures.xml') ||
        EpubComicDocument._elements(container, 'rootfile').length != 1 ||
        resources.length != epubPublication.spine.length ||
        resources.any((path) => !_archive.contains(path)))
      unsafe();
    final allowed = {_package.path};
    for (final item in [package.nav, package.ncx].nonNulls) {
      final path = package.resource(item);
      if (resources.contains(path) ||
          !allowed.add(path) ||
          !_archive.contains(path) ||
          (item == package.nav &&
              item.getAttribute('media-type') != 'application/xhtml+xml'))
        unsafe();
    }
    final plan = await _planEpubNavigation(
      _archive,
      _package.path,
      _spineTargets,
      chapters,
      metadata,
    );
    for (final path in plan.updates.keys) {
      if (resources.contains(path) ||
          (_archive.contains(path) && !allowed.contains(path)))
        unsafe();
    }
    return plan;
  }

  Future<EpubNavigationPlan> planMetadata(Map<String, String?> metadata) =>
      _planEpubNavigation(_archive, _package.path, const [], null, metadata);

  /// Verify both navigation formats, including link fragments and parents.
  /// Rebuild from the original and compare every intended replacement. Only
  /// the generated OPF modification timestamp may differ between passes.
  Future<bool> matchesNavigationCopy(
    EpubTextDocument copy,
    List<ComicChapter>? chapters, {
    Map<String, String?> metadata = const {},
    List<EpubChapterAnchor>? anchors,
  }) async {
    if (chapters == null) {
      return (anchors == null || anchors.isEmpty) &&
          matchesMetadataCopy(copy, metadata);
    }
    if (_package.path != copy._package.path ||
        !_matchesEpubMetadata(copy.embeddedComicInfo, metadata))
      return false;
    final plan = await planNavigation(chapters, metadata: metadata);
    if (anchors != null &&
        (plan.anchors.length != anchors.length ||
            anchors.indexed.any((p) => plan.anchors[p.$1] != p.$2)))
      return false;
    final updates = plan.updates;
    final source = {
      for (final item in _archive.resourceLocators) item.entryName: item,
    };
    // The native writer compares preserved byte ranges. Here also verify
    // every unchanged ZIP directory entry, including all text and image CRCs.
    final remaining = {...source.keys, ...updates.keys};
    for (final item in copy._archive.resourceLocators) {
      final path = item.entryName;
      if (!remaining.remove(path)) return false;
      final expected = updates[path];
      if (expected == null) {
        final before = source[path];
        if (before == null ||
            before.crc32 != item.crc32 ||
            before.uncompressedSize != item.uncompressedSize ||
            before.archiveOrder != item.archiveOrder)
          return false;
      } else if (path == _package.path) {
        String normalized(XmlDocument xml) {
          for (final node in EpubComicDocument._elements(xml, 'meta')) {
            if (node.getAttribute('property') == 'dcterms:modified' &&
                node.getAttribute('refines') == null &&
                DateTime.tryParse(node.innerText)?.isUtc == true) {
              node.innerText = '';
            }
          }
          return xml.toXmlString();
        }

        if (normalized(_parseTextEpubXml(expected)) !=
            normalized(copy._package.xml.copy()))
          return false;
      } else {
        final actual = await copy._archive.read(path, maxBytes: _epubXmlLimit);
        if (sha256.convert(expected) != sha256.convert(actual)) return false;
      }
    }
    if (remaining.isNotEmpty) return false;
    final targets = copy._spineTargets;
    final native = await _readEpubNavigation(
      copy._archive,
      copy._package.xml,
      copy._package.path,
      _EpubTargetIndex(targets),
      lazyFragments: true,
    );
    final outline = _EpubOutline(chapters);
    final variants = [native.xhtml, native.ncx].nonNulls;
    return variants.isNotEmpty &&
        variants.every(
          (items) => outline.matches(items, targets, plan.anchors),
        );
  }

  /// OPF changes invalidate the text document fingerprint. Verify the OPF's
  /// non-metadata structure, package identifier and all other ZIP entries.
  bool matchesMetadataCopy(
    EpubTextDocument copy,
    Map<String, String?> metadata,
  ) {
    String structure(EpubTextDocument book) {
      final xml = book._package.xml.copy();
      final id = xml.rootElement.getAttribute('unique-identifier');
      final uid = EpubComicDocument._elements(
        xml,
        'identifier',
      ).where((e) => e.getAttribute('id') == id).firstOrNull?.innerText;
      xml.rootElement.children.removeWhere(
        (e) => e is XmlElement && e.name.local == 'metadata',
      );
      return jsonEncode([
        book._package.path,
        uid,
        xml.toXmlString(),
        for (final item in book._archive.resourceLocators)
          if (item.entryName != book._package.path) item.toJson(),
      ]);
    }

    return _matchesEpubMetadata(copy.embeddedComicInfo, metadata) &&
        structure(this) == structure(copy);
  }

  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
        fingerprint: fingerprint,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) =>
      Future.error(ComicDocumentException(tr('文字 EPUB 没有固定图片页，请使用文字阅读器。')));

  @override
  Future<Uint8List> readCover() async {
    final path = _package.cover;
    return path == null
        ? Uint8List(0)
        : _archive.read(path, maxBytes: _epubMediaLimit);
  }

  @override
  Future<EpubResource> readEpubResource(String path) async {
    _checkEpubResourcePath(path);
    final mediaType = path == _package.path
        ? 'application/oebps-package+xml'
        : _package.byPath[path]?.type;
    if (mediaType == null || !_epubAllowedMediaTypes.contains(mediaType)) {
      throw ComicDocumentException(tr('EPUB 资源不在可读取的内容目录中。'));
    }
    final markup = _epubMarkupTypes.contains(mediaType);
    final bytes = await _archive.read(
      path,
      maxBytes: markup || mediaType == 'text/css'
          ? _epubXmlLimit
          : _epubMediaLimit,
    );
    final decoded = _package.deobfuscate(path, bytes);
    return EpubResource(
      bytes:
          mediaType == 'application/xhtml+xml' || mediaType == 'image/svg+xml'
          ? _sanitizeEpubMarkup(decoded, svg: mediaType == 'image/svg+xml')
          : markup
          ? _encodeTextEpubXml(_parseTextEpubXml(decoded))
          : decoded,
      mediaType: mediaType == 'application/font-sfnt'
          ? _sfntMediaType(decoded)
          : mediaType,
    );
  }

  @override
  void stopPendingReads() => _archive.stopPendingReads();

  @override
  Future<void> close() => _archive.close();
}

const _epubMediaLimit = 32 * 1024 * 1024;
const _epubMarkupTypes = {
  'application/oebps-package+xml',
  'application/xhtml+xml',
  'application/x-dtbncx+xml',
  'image/svg+xml',
};
const _epubFontTypes = {
  'font/ttf',
  'font/otf',
  'font/woff',
  'font/woff2',
  'application/font-sfnt',
};

// EPUB 2 generators commonly predate the registered font/* media types.
// Normalize only known aliases; an arbitrary manifest type remains blocked.
String _epubMediaType(String value) {
  final type = value.split(';').first.trim().toLowerCase();
  return switch (type) {
    'application/x-font-ttf' ||
    'application/x-font-truetype' ||
    'application/font-ttf' ||
    'font/truetype' => 'font/ttf',
    'application/x-font-otf' ||
    'application/x-font-opentype' ||
    'application/font-otf' ||
    'application/vnd.ms-opentype' ||
    'font/opentype' => 'font/otf',
    'application/font-woff' || 'application/x-font-woff' => 'font/woff',
    'application/font-woff2' || 'application/x-font-woff2' => 'font/woff2',
    'font/sfnt' => 'application/font-sfnt',
    _ => type,
  };
}

String _sfntMediaType(Uint8List bytes) =>
    bytes.length >= 4 &&
        bytes[0] == 0x4f &&
        bytes[1] == 0x54 &&
        bytes[2] == 0x54 &&
        bytes[3] == 0x4f
    ? 'font/otf'
    : 'font/ttf';
const _epubAllowedMediaTypes = {
  ..._epubMarkupTypes,
  ..._epubFontTypes,
  'text/css',
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
};

String _stylesheetAliasKey(
  XmlElement element,
  String href,
  List<String> properties,
) {
  // Keep the raw MIME and other item attributes consistent for OPF readers.
  final attributes =
      element.attributes
          .where(
            (attribute) => !const {
              'id',
              'href',
              'properties',
            }.contains(attribute.name.qualified),
          )
          .toList()
        ..sort((a, b) => a.name.qualified.compareTo(b.name.qualified));
  return jsonEncode([
    Uri.parse(href).fragment,
    properties.where((property) => property.isNotEmpty).toSet().toList()
      ..sort(),
    for (final attribute in attributes)
      [attribute.name.qualified, attribute.value],
  ]);
}

typedef _TextEpubSpine = ({String id, bool linear});

final class _TextEpubPackage {
  _TextEpubPackage({
    required this.path,
    required this.xml,
    required this.manifest,
    required this.spine,
    required this.fixedLayout,
    required this.rightToLeft,
    required this.cover,
    required this.obfuscatedFonts,
    required this.fontKey,
  }) : byPath = {for (final item in manifest.values) item.path: item};

  final String path;
  final XmlDocument xml;
  final Map<String, _Item> manifest, byPath;
  final List<_TextEpubSpine> spine;
  final bool fixedLayout, rightToLeft;
  final String? cover;
  final Set<String> obfuscatedFonts;
  final List<int> fontKey;

  String? field(String name) {
    final value = xml
        .findAllElements(name, namespace: 'http://purl.org/dc/elements/1.1/')
        .firstOrNull
        ?.innerText
        .trim();
    return value == null || value.isEmpty ? null : value;
  }

  static Future<_TextEpubPackage> read(ZipResourceArchive archive) async {
    final container = await _textEpubXml(archive, 'META-INF/container.xml');
    final rootfile = EpubComicDocument._elements(
      container,
      'rootfile',
    ).firstOrNull;
    if (rootfile == null) throw ComicDocumentException(tr('EPUB 缺少内容目录。'));
    final path = EpubComicDocument._resolve(
      '',
      rootfile.getAttribute('full-path') ?? '',
    );
    final xml = await _textEpubXml(archive, path);
    final manifest = <String, _Item>{};
    final stylesheetAliases = <String, String?>{};
    final manifestElement = EpubComicDocument._elements(xml, 'manifest').single;
    for (final element in manifestElement.childElements.where(
      (e) => e.name.local == 'item',
    )) {
      final id = element.getAttribute('id') ?? '';
      final href = element.getAttribute('href') ?? '';
      final resource = EpubComicDocument._resolve(path, href);
      _checkEpubResourcePath(resource);
      if (id.isEmpty || manifest.containsKey(id) || manifest.length >= 50000) {
        throw ComicDocumentException(tr('EPUB 资源目录无效或过大。'));
      }
      final item = _Item(
        resource,
        _epubMediaType(element.getAttribute('media-type') ?? ''),
        (element.getAttribute('properties') ?? '').split(RegExp(r'\s+')),
      );
      final alias = item.type == 'text/css'
          ? _stylesheetAliasKey(element, href, item.properties)
          : null;
      if (stylesheetAliases.containsKey(resource) &&
          (alias == null || stylesheetAliases[resource] != alias)) {
        throw ComicDocumentException(tr('EPUB 资源目录无效或过大。'));
      }
      stylesheetAliases[resource] = alias;
      manifest[id] = item;
    }
    final spineElement = EpubComicDocument._elements(xml, 'spine').single;
    final spine = <_TextEpubSpine>[];
    final fixedByDefault = EpubComicDocument._elements(xml, 'meta').any(
      (e) =>
          e.getAttribute('property') == 'rendition:layout' &&
              e.innerText.trim() == 'pre-paginated' ||
          e.getAttribute('name') == 'fixed-layout' &&
              e.getAttribute('content') == 'true',
    );
    var fixed = false;
    for (final element in spineElement.childElements.where(
      (e) => e.name.local == 'itemref',
    )) {
      final id = element.getAttribute('idref') ?? '';
      if (!manifest.containsKey(id) || spine.length >= 50000) {
        throw ComicDocumentException(tr('EPUB 阅读顺序引用了不存在的资源或章节过多。'));
      }
      final properties = (element.getAttribute('properties') ?? '').split(
        RegExp(r'\s+'),
      );
      fixed |=
          properties.contains('rendition:layout-pre-paginated') ||
          fixedByDefault && !properties.contains('rendition:layout-reflowable');
      spine.add((id: id, linear: element.getAttribute('linear') != 'no'));
    }
    if (!spine.any((item) => item.linear)) {
      throw ComicDocumentException(tr('EPUB 没有可阅读的正文。'));
    }
    String? cover;
    for (final item in manifest.values) {
      if (item.properties.contains('cover-image') &&
          EpubComicDocument._imageTypes.contains(item.type)) {
        cover = item.path;
        break;
      }
    }
    for (final element in EpubComicDocument._elements(xml, 'meta')) {
      if (cover == null && element.getAttribute('name') == 'cover') {
        final item = manifest[element.getAttribute('content')];
        if (item != null && EpubComicDocument._imageTypes.contains(item.type))
          cover = item.path;
      }
    }
    final obfuscatedFonts = <String>{};
    var fontKey = <int>[];
    if (archive.contains('META-INF/encryption.xml')) {
      final encryption = await _textEpubXml(archive, 'META-INF/encryption.xml');
      for (final encrypted in EpubComicDocument._elements(
        encryption,
        'EncryptedData',
      )) {
        final algorithm = EpubComicDocument._elements(
          encrypted,
          'EncryptionMethod',
        ).firstOrNull?.getAttribute('Algorithm');
        final uri =
            EpubComicDocument._elements(
              encrypted,
              'CipherReference',
            ).firstOrNull?.getAttribute('URI') ??
            '';
        final resource = EpubComicDocument._resolve('', uri);
        final item = manifest.values
            .where((item) => item.path == resource)
            .firstOrNull;
        if (algorithm != 'http://www.idpf.org/2008/embedding' ||
            item == null ||
            !_epubFontTypes.contains(item.type)) {
          throw ComicDocumentException(tr('此 EPUB 含不支持的加密资源或字体混淆方式。'));
        }
        obfuscatedFonts.add(resource);
      }
      if (obfuscatedFonts.isNotEmpty) {
        final identifier = xml.rootElement.getAttribute('unique-identifier');
        final uid = EpubComicDocument._elements(xml, 'identifier')
            .where((e) => e.getAttribute('id') == identifier)
            .firstOrNull
            ?.innerText
            .replaceAll(RegExp(r'[\x09\x0a\x0d\x20]'), '');
        if (uid == null || uid.isEmpty)
          throw ComicDocumentException(tr('EPUB 缺少还原内嵌字体的书籍标识。'));
        fontKey = sha1.convert(utf8.encode(uid)).bytes;
      }
    }
    return _TextEpubPackage(
      path: path,
      xml: xml,
      manifest: manifest,
      spine: spine,
      fixedLayout: fixed,
      rightToLeft:
          spineElement.getAttribute('page-progression-direction') == 'rtl',
      cover: cover,
      obfuscatedFonts: obfuscatedFonts,
      fontKey: fontKey,
    );
  }

  Uint8List deobfuscate(String path, Uint8List bytes) {
    if (!obfuscatedFonts.contains(path)) return bytes;
    final result = Uint8List.fromList(bytes);
    // EPUB 3.3 §4.4: SHA-1 of the whitespace-stripped unique identifier,
    // repeated XOR over the first 1040 bytes after ZIP decompression.
    for (var index = 0; index < result.length && index < 1040; index++) {
      result[index] ^= fontKey[index % fontKey.length];
    }
    return result;
  }

  Future<List<EpubNavigationItem>> readNavigation(
    ZipResourceArchive archive,
  ) async {
    final byResource = <String, int>{};
    for (final (index, item) in spine.indexed) {
      byResource.putIfAbsent(manifest[item.id]!.path, () => index);
    }
    List<EpubNavigationItem> parse(
      XmlDocument document,
      String base,
      bool xhtml,
    ) {
      final root = xhtml
          ? _tocNav(document)
          : EpubComicDocument._elements(document, 'navMap').firstOrNull;
      if (root == null) return const [];
      final entries = <EpubNavigationItem>[];
      for (final element in EpubComicDocument._elements(
        root,
        xhtml ? 'a' : 'navPoint',
      ).take(4096)) {
        final href = xhtml
            ? element.getAttribute('href')
            : element.childElements
                  .where((e) => e.name.local == 'content')
                  .firstOrNull
                  ?.getAttribute('src');
        final title =
            (xhtml
                    ? element.innerText
                    : element.childElements
                          .where((e) => e.name.local == 'navLabel')
                          .firstOrNull
                          ?.innerText)
                ?.trim();
        if (href == null ||
            title == null ||
            title.isEmpty ||
            title.length > 4096)
          continue;
        try {
          final uri = Uri.parse(href);
          final resource = uri.path.isEmpty && uri.hasFragment
              ? base
              : EpubComicDocument._resolve(base, href);
          final index = byResource[resource];
          if (index == null) continue;
          var depth = 0;
          XmlNode? ancestor = element.parent;
          while (ancestor != null && ancestor != root) {
            if (ancestor is XmlElement &&
                ancestor.name.local == (xhtml ? 'ol' : 'navPoint'))
              depth++;
            ancestor = ancestor.parent;
          }
          if (xhtml && depth > 0) depth--;
          entries.add(
            EpubNavigationItem(
              title: title,
              href:
                  resource.split('/').map(Uri.encodeComponent).join('/') +
                  (uri.hasFragment ? '#${uri.fragment}' : ''),
              spineIndex: index,
              depth: depth.clamp(0, 8),
            ),
          );
        } on Exception {
          /* Invalid optional links do not prevent reading. */
        }
      }
      return entries;
    }

    for (final isNav in [true, false]) {
      final item = manifest.values
          .where(
            (item) => isNav
                ? item.properties.contains('nav')
                : item.type == _ncxMedia,
          )
          .firstOrNull;
      if (item == null) continue;
      try {
        final entries = parse(
          await _textEpubXml(archive, item.path),
          item.path,
          isNav,
        );
        if (entries.isNotEmpty) return entries;
      } on Exception {
        /* A missing/broken optional outline is recoverable. */
      }
    }
    return [
      for (final (index, item) in spine.indexed)
        if (item.linear)
          EpubNavigationItem(
            title: trf('第 {index} 节', {'index': index + 1}),
            href: manifest[item.id]!.path
                .split('/')
                .map(Uri.encodeComponent)
                .join('/'),
            spineIndex: index,
          ),
    ];
  }
}
