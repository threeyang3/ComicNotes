import 'dart:convert';
import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';
import 'cbz_document.dart';
import 'comic_document.dart';
import 'epub_publication.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'epub_navigation.dart';
part 'epub_text_document.dart';
part 'epub_resource_policy.dart';

/// Image-only EPUB pages in package spine order. Text/composite layouts are
/// rejected rather than silently dropping content or relocating annotations.
class EpubComicDocument extends ComicDocument
    implements
        ComicPresentation,
        ComicInfoDocument,
        ComicReadShutdown,
        CancellableComicPageReads {
  EpubComicDocument._(
    this._archive,
    this.id,
    this.fingerprint,
    this.pages,
    this._cover,
    this.rightToLeft,
    this._packagePath,
    this._targets,
    this._navigation,
    this.embeddedComicInfo,
  );
  final ZipResourceArchive _archive;
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  @override
  final List<ComicPage> pages;
  final String? _cover;
  final String _packagePath;
  final List<_EpubPageTarget> _targets;
  final _EpubNavigation _navigation;
  List<ComicChapter> get nativeChapters => _navigation.chapters;

  @override
  final ComicInfo? embeddedComicInfo;
  @override
  final bool rightToLeft;

  static Future<EpubComicDocument> openSource(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    final archive = await ZipResourceArchive.open(source);
    return _openArchive(
      archive,
      id: id,
      pageMap: pageMap,
      expectedFingerprint: expectedFingerprint,
    );
  }

  static Future<EpubComicDocument> _openArchive(
    ZipResourceArchive archive, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
    List<_EpubSpinePage>? classifiedPages,
  }) async {
    try {
      Future<XmlDocument> xml(String path) => _epubXml(archive, path);
      final container = await xml('META-INF/container.xml');
      final rootfiles = _elements(container, 'rootfile').toList();
      if (rootfiles.isEmpty) throw ComicDocumentException(tr('EPUB 缺少内容目录。'));
      final packagePath = _resolve(
        '',
        rootfiles.first.getAttribute('full-path') ?? '',
      );
      final package = await xml(packagePath);
      if (archive.contains('META-INF/encryption.xml')) {
        final encryption = await xml('META-INF/encryption.xml');
        if (_elements(encryption, 'EncryptedData').isNotEmpty) {
          throw ComicDocumentException(tr('暂不支持含加密资源的 EPUB。'));
        }
      }
      final manifest = <String, _Item>{};
      for (final item in _elements(package, 'item')) {
        final itemId = item.getAttribute('id');
        if (itemId == null || manifest.containsKey(itemId)) {
          throw ComicDocumentException(tr('EPUB 资源目录无效。'));
        }
        manifest[itemId] = _Item(
          _resolve(packagePath, item.getAttribute('href') ?? ''),
          item.getAttribute('media-type') ?? '',
          (item.getAttribute('properties') ?? '').split(RegExp(r'\s+')),
        );
      }
      String? cover;
      for (final item in manifest.values) {
        if (item.properties.contains('cover-image') &&
            _imageTypes.contains(item.type))
          cover = item.path;
      }
      if (cover == null) {
        for (final meta in _elements(package, 'meta')) {
          if (meta.getAttribute('name') == 'cover') {
            final item = manifest[meta.getAttribute('content')];
            if (item != null && _imageTypes.contains(item.type))
              cover = item.path;
          }
        }
      }
      final spine = _elements(package, 'spine').single;
      final spineItems = <_Item>[];
      for (final ref in spine.childElements.where(
        (e) => e.name.local == 'itemref',
      )) {
        if (ref.getAttribute('linear') == 'no') continue;
        final item = manifest[ref.getAttribute('idref')];
        if (item == null)
          throw ComicDocumentException(tr('EPUB 阅读顺序引用了不存在的资源。'));
        spineItems.add(item);
      }
      final coverLocator = cover == null ? null : archive.locator(cover);
      final rtl = spine.getAttribute('page-progression-direction') == 'rtl';
      final pageSources = classifiedPages ?? <_EpubSpinePage>[];
      var usedFastReopen = false;
      if (classifiedPages == null) {
        final imageResources = {
          for (final item in manifest.values)
            if (_imageTypes.contains(item.type)) item.path,
        };
        final fastPages = _tryFastReopenPages(
          archive: archive,
          spineItems: spineItems,
          imageResources: imageResources,
          pageMap: pageMap,
          rtl: rtl,
          coverLocator: coverLocator,
          expectedFingerprint: expectedFingerprint,
        );
        if (fastPages != null) {
          usedFastReopen = true;
          pageSources.addAll(fastPages);
        } else {
          await archive.warmAdjacentResources(
            spineItems
                .where((item) => _pageMarkupTypes.contains(item.type))
                .map((item) => item.path),
            maxEntryBytes: _epubXmlLimit,
          );
          await for (final (item, markup) in _readSpineItems(
            archive,
            spineItems,
          )) {
            pageSources.addAll(
              _spinePages(archive, item, markup, imageResources),
            );
          }
        }
      }
      if (pageSources.isEmpty) {
        throw ComicDocumentException(tr('EPUB 没有可阅读的漫画页。'));
      }
      final fingerprint = _computeFingerprint(
        rtl: rtl,
        pageSources: pageSources,
        coverLocator: coverLocator,
      );
      if (expectedFingerprint != null && expectedFingerprint != fingerprint) {
        throw ComicDocumentException(tr('EPUB 内容或阅读顺序已改变，请重新导入。'));
      }
      final saved = {for (final page in pageMap) page.pageIndex: page.id};
      final pages = [
        for (final (index, page) in pageSources.indexed)
          ComicPage(
            id: saved[index] ?? PageId('${id.value}/epub/$index'),
            index: index,
            name: trf('第 {index} 页', {'index': index + 1}),
            chapterResource: page.logicalName,
            size: page.locator.uncompressedSize,
            locator: page.locator,
          ),
      ];
      final targets = [for (final page in pageSources) page.target];
      final navigation = await _readEpubNavigation(
        archive,
        package,
        packagePath,
        _EpubTargetIndex(targets),
        lazyFragments: usedFastReopen,
      );
      return EpubComicDocument._(
        archive,
        id,
        fingerprint,
        List.unmodifiable(pages),
        cover,
        rtl,
        packagePath,
        targets,
        navigation,
        _epubComicInfo(package, navigation.chapters),
      );
    } catch (error) {
      await archive.close();
      if (error is ComicDocumentException || error is SourceException) rethrow;
      throw ComicDocumentException(trf('无法解析 EPUB：{error}', {'error': error}));
    }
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
      _archive.read(pages[index].locator.entryName);

  @override
  CancellableComicPageRead get cancellablePageRead =>
      (index, cancellation) => _archive.read(
        pages[index].locator.entryName,
        cancellation: cancellation,
      );
  @override
  Future<Uint8List> readCover() =>
      _cover == null ? readPage(0) : _archive.read(_cover);
  @override
  void stopPendingReads() => _archive.stopPendingReads();
  @override
  Future<void> close() => _archive.close();

  /// Only the package/navigation XML and necessary fragment anchors are
  /// changed. The native ZIP writer preserves all other members and ordering.
  Future<EpubNavigationPlan> planNavigation(List<ComicChapter> chapters) =>
      _planEpubNavigation(_archive, _packagePath, _targets, chapters);

  bool hasMatchingNativeNavigation(List<ComicChapter> expected) {
    final variants = [_navigation.xhtml, _navigation.ncx].nonNulls;
    return variants.isNotEmpty &&
        variants.every(
          (chapters) =>
              chapters.length == expected.length &&
              chapters.indexed.every(
                (entry) =>
                    entry.$2.title == expected[entry.$1].title &&
                    entry.$2.pageIndex == expected[entry.$1].pageIndex,
              ),
        );
  }

  static String _computeFingerprint({
    required bool rtl,
    required List<_EpubSpinePage> pageSources,
    required SourcePageLocator? coverLocator,
  }) {
    final fingerprintInput = [
      rtl,
      for (final page in pageSources) [page.logicalName, page.locator.toJson()],
      if (coverLocator != null) coverLocator.toJson(),
    ];
    final digest = sha256.convert(utf8.encode(jsonEncode(fingerprintInput)));
    return 'epub-v1:$digest';
  }

  /// Cryptographically verified reopen fast path: when every spine item maps
  /// 1:1 to an already-indexed page, verify the live ZIP central directory
  /// locators against [expectedFingerprint] via SHA-256 instead of re-reading
  /// and XML-parsing every spine XHTML over the network.
  static List<_EpubSpinePage>? _tryFastReopenPages({
    required ZipResourceArchive archive,
    required List<_Item> spineItems,
    required Set<String> imageResources,
    required List<DocumentPage> pageMap,
    required bool rtl,
    required SourcePageLocator? coverLocator,
    required String? expectedFingerprint,
  }) {
    if (expectedFingerprint == null ||
        !expectedFingerprint.startsWith('epub-v1:') ||
        spineItems.isEmpty ||
        pageMap.length != spineItems.length) {
      return null;
    }
    final byIndex = List<DocumentPage?>.filled(spineItems.length, null);
    for (final page in pageMap) {
      if (page.pageIndex < 0 ||
          page.pageIndex >= spineItems.length ||
          byIndex[page.pageIndex] != null ||
          !page.locator.isArchive) {
        return null;
      }
      byIndex[page.pageIndex] = page;
    }
    final seenSpinePaths = <String>{};
    final candidate = <_EpubSpinePage>[];
    for (var i = 0; i < spineItems.length; i++) {
      final item = spineItems[i];
      if (!seenSpinePaths.add(item.path)) return null;
      final isMarkup = _pageMarkupTypes.contains(item.type);
      final isImage = _imageTypes.contains(item.type);
      if (!isMarkup && !isImage) return null;
      final imagePath = byIndex[i]!.locator.entryName;
      if (!imageResources.contains(imagePath) || !archive.contains(imagePath)) {
        return null;
      }
      final liveLocator = archive.locator(imagePath);
      candidate.add((
        logicalName: item.path,
        locator: liveLocator,
        target: _EpubPageTarget(
          path: item.path,
          contentDocument: isMarkup,
          image: null,
          fragments: const {},
        ),
      ));
    }
    final computed = _computeFingerprint(
      rtl: rtl,
      pageSources: candidate,
      coverLocator: coverLocator,
    );
    return computed == expectedFingerprint ? candidate : null;
  }

  static Iterable<XmlElement> _elements(XmlNode node, String name) => node
      .descendants
      .whereType<XmlElement>()
      .where((e) => name == '*' || e.name.local == name);

  static Stream<(_Item, XmlDocument?)> _readSpineItems(
    ZipResourceArchive archive,
    List<_Item> items,
  ) async* {
    const batchSize = 3;
    var offset = 0;
    while (offset < items.length) {
      final batch = <_Item>[];
      var markupBytes = 0;
      while (offset < items.length && batch.length < batchSize) {
        final item = items[offset];
        final bytes = _pageMarkupTypes.contains(item.type)
            ? archive.locator(item.path).uncompressedSize
            : 0;
        if (batch.isNotEmpty && markupBytes + bytes > _epubXmlLimit) break;
        batch.add(item);
        markupBytes += bytes;
        offset++;
      }
      // Interleaved XHTML/image ZIP layouts cannot be warmed as one range.
      // Keep at most three markup documents in flight, with their combined
      // declared bytes within the existing XML limit, and retain spine order.
      // Future.wait drains every read before an error closes the archive, and
      // the stream starts no later batch if validation or its consumer stops.
      final markup = await Future.wait<XmlDocument?>([
        for (final item in batch)
          if (_pageMarkupTypes.contains(item.type))
            _epubXml(archive, item.path)
          else
            Future<XmlDocument?>.value(null),
      ]);
      for (var index = 0; index < batch.length; index++) {
        yield (batch[index], markup[index]);
      }
    }
  }

  static Iterable<_EpubSpinePage> _spinePages(
    ZipResourceArchive archive,
    _Item item,
    XmlDocument? markup,
    Set<String> imageResources,
  ) sync* {
    final imagePaths = <String>[];
    List<Set<String>> fragments = const [];
    final isMarkup = _pageMarkupTypes.contains(item.type);
    if (_imageTypes.contains(item.type)) {
      imagePaths.add(item.path);
    } else if (isMarkup) {
      final content = markup!;
      final body =
          _elements(content, 'body').firstOrNull ?? content.rootElement;
      final images = _epubImages(body);
      final visibleText = body.descendants
          .whereType<XmlText>()
          .where((t) {
            final parent = t.parent;
            return parent is! XmlElement ||
                !{'style', 'title', 'desc'}.contains(parent.name.local);
          })
          .map((t) => t.value)
          .join()
          .trim();
      final composite = body.descendants.whereType<XmlElement>().any(
        (e) => {
          'script',
          'video',
          'audio',
          'canvas',
          'foreignObject',
          'text',
          'path',
          'rect',
          'polygon',
        }.contains(e.name.local),
      );
      final separateBlocks =
          images.length == 1 ||
          images.every((image) {
            final parent = image.parent;
            return image.name.local == 'img' &&
                parent is XmlElement &&
                {'p', 'div'}.contains(parent.name.local) &&
                parent.parent == body &&
                parent.descendants
                        .whereType<XmlElement>()
                        .where((e) => e.name.local == 'img')
                        .length ==
                    1;
          });
      if (images.isEmpty ||
          !separateBlocks ||
          visibleText.isNotEmpty ||
          composite) {
        throw ComicDocumentException(
          tr('此 EPUB 含文字或复合版面；当前支持每页一张图片的漫画，暂不支持文字重排。'),
        );
      }
      for (final image in images) {
        final href =
            image.getAttribute('src') ??
            image.getAttribute('href') ??
            image.getAttribute(
              'href',
              namespace: 'http://www.w3.org/1999/xlink',
            );
        final imagePath = _resolve(item.path, href ?? '');
        if (!imageResources.contains(imagePath)) {
          throw ComicDocumentException(tr('EPUB 页面引用了不支持的图片资源。'));
        }
        imagePaths.add(imagePath);
      }
      final ids = <String, int>{};
      for (final node in _elements(content, '*')) {
        final id = node.getAttribute('id');
        if (id != null && id.isNotEmpty)
          ids.update(id, (n) => n + 1, ifAbsent: () => 1);
      }
      fragments = images.length == 1
          ? [ids.keys.where((id) => ids[id] == 1).toSet()]
          : [
              for (final image in images)
                {
                  for (final node in [
                    image,
                    if (image.parent case final XmlElement block) block,
                  ])
                    if (node.getAttribute('id') case final String id
                        when ids[id] == 1)
                      id,
                },
            ];
    } else {
      throw ComicDocumentException(
        trf('暂不支持此 EPUB 页面类型：{type}', {'type': item.type}),
      );
    }

    for (final (index, path) in imagePaths.indexed) {
      final image = imagePaths.length == 1 ? null : index;
      yield (
        locator: archive.locator(path),
        logicalName: image == null ? item.path : '${item.path}#image-$image',
        target: _EpubPageTarget(
          path: item.path,
          contentDocument: isMarkup,
          image: image,
          fragments: fragments.isEmpty ? const {} : fragments[index],
        ),
      );
    }
  }

  static String _resolve(String base, String href) {
    final uri = Uri.parse(href);
    if (href.isEmpty ||
        uri.hasScheme ||
        uri.hasAuthority ||
        uri.hasQuery ||
        uri.path.startsWith('/')) {
      throw ComicDocumentException(tr('EPUB 包含不支持的外部资源路径。'));
    }
    final path = p.posix.normalize(
      p.posix.join(p.posix.dirname(base), Uri.decodeComponent(uri.path)),
    );
    if (path == '..' || path.startsWith('../') || path.contains('\\')) {
      throw ComicDocumentException(tr('EPUB 资源路径超出文档范围。'));
    }
    return path;
  }

  static const _imageTypes = {
    'image/jpeg',
    'image/png',
    'image/gif',
    'image/webp',
  };
  static const _pageMarkupTypes = {'application/xhtml+xml', 'image/svg+xml'};
}

ComicInfo? _epubComicInfo(XmlDocument package, List<ComicChapter> chapters) {
  const dc = 'http://purl.org/dc/elements/1.1/';
  const opf = 'http://www.idpf.org/2007/opf';
  final metadata = package.rootElement.childElements
      .where((element) => element.name.local == 'metadata')
      .firstOrNull;
  Iterable<XmlElement> fields(String name) =>
      metadata?.findElements(name, namespace: dc) ?? const [];
  String? value(XmlElement? element) {
    final text = element?.innerText.trim();
    return text == null || text.isEmpty ? null : text;
  }

  final titles = fields('title');
  final mainTitleIds = {
    for (final meta
        in metadata?.findElements('meta', namespace: opf) ??
            const <XmlElement>[])
      if (meta.getAttribute('property') == 'title-type' &&
          value(meta) == 'main')
        if (meta.getAttribute('refines') case final String target) target,
  };
  final title =
      titles
          .where((element) {
            final id = element.getAttribute('id');
            return id != null && mainTitleIds.contains('#$id');
          })
          .map(value)
          .nonNulls
          .firstOrNull ??
      titles.map(value).nonNulls.firstOrNull;
  final roles = {
    for (final meta in metadata?.childElements ?? const <XmlElement>[])
      if (meta.name.local == 'meta' && meta.getAttribute('property') == 'role')
        if (meta.getAttribute('refines') case final String target)
          target: meta.innerText.trim().toLowerCase(),
  };
  String? role(XmlElement creator) {
    final id = creator.getAttribute('id');
    return (id == null ? null : roles['#$id']) ??
        creator.getAttribute('role', namespace: opf)?.trim().toLowerCase();
  }

  final creators = fields('creator').where((creator) => value(creator) != null);
  final authors = creators.where((creator) => role(creator) == 'aut').toList();
  final writer =
      (authors.isNotEmpty
              ? authors
              : creators.where((creator) => role(creator) == null))
          .map((creator) => value(creator)!)
          .toSet()
          .join('、');
  final publisher = fields(
    'publisher',
  ).map(value).whereType<String>().firstOrNull;
  final language = fields(
    'language',
  ).map(value).whereType<String>().firstOrNull;
  final series = metadata == null ? null : _epubSeries(metadata);
  if (title == null &&
      writer.isEmpty &&
      publisher == null &&
      language == null &&
      series == null &&
      chapters.isEmpty) {
    return null;
  }
  return ComicInfo(
    title: title,
    series: series?.title,
    number: series?.number,
    writer: writer.isEmpty ? null : writer,
    publisher: publisher,
    languageIso: language,
    chapters: chapters,
  );
}

({String title, String? number})? _epubSeries(XmlElement metadata) {
  final collections = <({String target, String title})>[];
  final types = <String, Set<String>>{};
  final positions = <String, Set<String>>{};
  final calibreSeries = <String>{};
  final calibrePositions = <String>{};
  for (final meta in metadata.findElements(
    'meta',
    namespace: 'http://www.idpf.org/2007/opf',
  )) {
    final content = meta.getAttribute('content')?.trim();
    if (content != null && content.isNotEmpty) {
      switch (meta.getAttribute('name')) {
        case 'calibre:series':
          calibreSeries.add(content);
        case 'calibre:series_index':
          calibrePositions.add(content);
      }
    }
    final text = meta.innerText.trim();
    if (text.isEmpty) continue;
    final refines = meta.getAttribute('refines');
    switch (meta.getAttribute('property')) {
      case 'belongs-to-collection':
        final id = meta.getAttribute('id');
        if (id != null && id.isNotEmpty && refines == null) {
          collections.add((target: '#$id', title: text));
        }
      case 'collection-type':
        if (refines != null) (types[refines] ??= {}).add(text);
      case 'group-position':
        if (refines != null) (positions[refines] ??= {}).add(text);
    }
  }
  final series = collections.where((collection) {
    final labels = types[collection.target];
    return labels != null && labels.length == 1 && labels.single == 'series';
  }).toList();
  if (series.isEmpty &&
      !types.values.any((labels) => labels.contains('series')) &&
      calibreSeries.length == 1) {
    return (
      title: calibreSeries.single,
      number: _epubVolumeNumber(calibrePositions.singleOrNull),
    );
  }
  if (series.length != 1) return null;
  final book = series.single;
  final indexes = positions[book.target];
  return (title: book.title, number: _epubVolumeNumber(indexes?.singleOrNull));
}

String? _epubVolumeNumber(String? value) =>
    value?.replaceFirstMapped(_integralEpubVolume, (match) => match[1]!);

final _integralEpubVolume = RegExp(r'^(\d+)\.0+$');

typedef _EpubSpinePage = ({
  SourcePageLocator locator,
  String logicalName,
  _EpubPageTarget target,
});

class _Item {
  const _Item(this.path, this.type, this.properties);
  final String path;
  final String type;
  final List<String> properties;
}
