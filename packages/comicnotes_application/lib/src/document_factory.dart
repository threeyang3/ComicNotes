import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

abstract interface class DocumentFactory {
  /// Opens [document] from [source].
  ///
  /// Ownership transfers when this method is called. On success the returned
  /// [ComicDocument] owns [source]; implementations must close it before
  /// throwing if opening fails.
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  });
}

final class DefaultDocumentFactory implements DocumentFactory {
  const DefaultDocumentFactory();

  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) async {
    switch (document.format) {
      case DocumentFormat.cbz:
        return CbzDocument.openSource(
          source,
          id: document.id,
          pageMap: pageMap,
          expectedFingerprint: document.fingerprint,
        );
      case DocumentFormat.cbr:
      case DocumentFormat.pdf:
      case DocumentFormat.epub:
      case DocumentFormat.folder:
      case DocumentFormat.imageSequence:
      case DocumentFormat.remotePages:
        try {
          await source.close();
        } catch (_) {}
        throw UnsupportedDocumentFormatException(document.format);
    }
  }
}

final class UnsupportedDocumentFormatException implements Exception {
  const UnsupportedDocumentFormatException(this.format);

  final DocumentFormat format;

  @override
  String toString() => 'Unsupported document format: ${format.name}';
}
