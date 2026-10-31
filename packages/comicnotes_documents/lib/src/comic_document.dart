import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';

abstract class ComicDocument {
  DocumentId get id => const DocumentId('legacy-document');
  int get pageCount => pages.length;
  ComicPage pageAt(int index) => pages[index];
  List<ComicPage> get pages;
  Future<Uint8List> readPage(int index);
  FutureOr<void> close();
}

class ImportedComicDocument {
  const ImportedComicDocument({
    required this.document,
    required this.replicaLocation,
  });

  final ComicDocument document;
  final String replicaLocation;
}

class ComicPage {
  const ComicPage({
    this.id,
    required this.index,
    String? sourceName,
    String? name,
    required this.size,
  }) : sourceName = sourceName ?? name ?? 'page-$index';

  final PageId? id;
  final int index;
  final String sourceName;
  final int size;

  String get name => sourceName;
}

class ComicDocumentException implements Exception {
  const ComicDocumentException(this.message);

  final String message;

  @override
  String toString() => 'ComicDocumentException: $message';
}
