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

/// Allows a reader to open a registered remote MOBI by range when the factory
/// can verify that the remote version matches its saved whole-file identity.
abstract interface class RemoteMobiReadingFactory {
  /// Takes ownership of [source], just like [DocumentFactory.open].
  Future<ComicDocument> openRemoteMobiForReading({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
    required StorageSource storage,
    required Future<String?> Function()? readInitialRevision,
    CancellationToken? cancellation,
  });
}

abstract interface class DocumentInspector {
  /// Ownership transfers on invocation, as with DocumentFactory.open.
  Future<ComicDocument> inspect({
    required DocumentId id,
    required DocumentFormat format,
    required RandomAccessDataSource source,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  });
}

final class DefaultDocumentFactory
    implements DocumentFactory, DocumentInspector {
  const DefaultDocumentFactory();

  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) => inspect(
    id: document.id,
    format: document.format,
    source: source,
    pageMap: pageMap,
    expectedFingerprint: document.fingerprint,
  );

  @override
  Future<ComicDocument> inspect({
    required DocumentId id,
    required DocumentFormat format,
    required RandomAccessDataSource source,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    switch (format) {
      case DocumentFormat.cbz:
        return CbzDocument.openSource(
          source,
          id: id,
          pageMap: pageMap,
          expectedFingerprint: expectedFingerprint,
        );
      case DocumentFormat.epub:
        return EpubDocument.openSource(
          source,
          id: id,
          pageMap: pageMap,
          expectedFingerprint: expectedFingerprint,
        );
      case DocumentFormat.mobi:
        return MobiComicDocument.openSource(
          source,
          id: id,
          pageMap: pageMap,
          expectedFingerprint: expectedFingerprint,
        );
      case DocumentFormat.cbr:
      case DocumentFormat.pdf:
      case DocumentFormat.folder:
      case DocumentFormat.imageSequence:
      case DocumentFormat.remotePages:
        try {
          await source.close();
        } catch (_) {}
        throw UnsupportedDocumentFormatException(format);
    }
  }
}

final class UnsupportedDocumentFormatException implements Exception {
  const UnsupportedDocumentFormatException(this.format);

  final DocumentFormat format;

  @override
  String toString() => 'Unsupported document format: ${format.name}';
}
