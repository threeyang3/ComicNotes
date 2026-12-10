import 'dart:typed_data';

import 'comic_document.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Immutable EPUB structure. Spine indices are OPF indices, not displayed pages.
/// Non-linear items retain their indices so EPUB CFI locations remain stable.
final class EpubPublication {
  EpubPublication({
    required this.packagePath,
    required this.title,
    this.language,
    required this.rightToLeft,
    required List<EpubSpineItem> spine,
    required List<EpubNavigationItem> navigation,
  }) : spine = List.unmodifiable(spine),
       navigation = List.unmodifiable(navigation);

  final String packagePath, title;
  final String? language;
  final bool rightToLeft;
  final List<EpubSpineItem> spine;
  final List<EpubNavigationItem> navigation;
  String get layout => 'reflowable';
  String get firstReadingPath => spine.firstWhere((item) => item.linear).path;
}

final class EpubSpineItem {
  const EpubSpineItem({
    required this.index,
    required this.path,
    required this.mediaType,
    required this.title,
    this.linear = true,
  });

  final int index;
  final String path, mediaType, title;
  final bool linear;
}

final class EpubNavigationItem {
  const EpubNavigationItem({
    required this.title,
    required this.href,
    required this.spineIndex,
    this.depth = 0,
  });

  final String title;

  /// Archive-relative, URI-encoded path, optionally followed by a fragment.
  final String href;
  final int spineIndex, depth;
}

final class EpubResource {
  const EpubResource({required this.bytes, required this.mediaType});
  final Uint8List bytes;
  final String mediaType;
}

/// Optional capability rather than an unsafe unwrap of source-session guards.
/// Wrappers forward the capability and protect every resource read themselves.
abstract interface class EpubResourceDocument {
  EpubPublication? get epubPublication;
  Future<EpubResource> readEpubResource(String path);
}

extension EpubPublicationAccess on ComicDocument {
  EpubPublication? get epubPublication => this is EpubResourceDocument
      ? (this as EpubResourceDocument).epubPublication
      : null;

  /// [path] is decoded exactly once by the caller and is relative to ZIP root.
  /// Resource access only accepts paths declared by the publication manifest.
  Future<EpubResource> readEpubResource(String path) {
    final document = this;
    if (document is! EpubResourceDocument || document.epubPublication == null) {
      throw ComicDocumentException(tr('此文档不提供 EPUB 文字资源。'));
    }
    return (document as EpubResourceDocument).readEpubResource(path);
  }
}
