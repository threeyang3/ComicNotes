import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  late Uint8List bytes;
  setUpAll(() {
    final archive = Archive();
    for (var i = 0; i < 4; i++) {
      archive.addFile(ArchiveFile.bytes('$i.png', fixturePage(i)));
    }
    bytes = Uint8List.fromList(ZipEncoder().encode(archive));
  });
  OpenDocumentUseCase useCase(
    TrackingStorage storage, {
    String? fingerprint,
    DocumentFormat format = DocumentFormat.cbz,
  }) {
    const id = DocumentId('document');
    final replica = DocumentReplica(
      id: const DocumentReplicaId('replica'),
      documentId: id,
      sourceId: storage.id,
      locator: SourceLocator('fixture'),
      kind: DocumentReplicaKind.remote,
    );
    final store = MemoryDocumentStore(
      documents: [
        Document(
          id: id,
          format: format,
          pageCount: 4,
          fingerprint: fingerprint,
        ),
      ],
      replicas: [replica],
    );
    return OpenDocumentUseCase(
      documents: store,
      replicas: store,
      pageMaps: MemoryLibraryCatalog(),
      sources: SourceRegistry([storage]),
      remoteCacheBlockSize: 4096,
      remoteCacheMaxBytes: 16384,
    );
  }

  for (final kind in [
    SourceErrorKind.offline,
    SourceErrorKind.timeout,
    SourceErrorKind.cancelled,
  ]) {
    for (final stage in ['directory', 'page']) {
      test(
        '$kind survives Application factory cache CBZ $stage with original stack',
        () async {
          final raw = TrackingData(bytes);
          final storage = TrackingStorage(raw);
          final open = useCase(storage);
          final failure = SourceException(
            kind: kind,
            message: 'synthetic failure',
            retryable: false,
          );
          raw.stack = StackTrace.fromString('injected-source-stack');
          ComicDocument? document;
          if (stage == 'page')
            document = await open.execute(const DocumentId('document'));
          raw.failure = failure;
          raw.failClose = true;
          try {
            if (document == null) {
              await open.execute(const DocumentId('document'));
            } else {
              await document.readPage(0);
            }
            fail('Expected typed error');
          } catch (error, stack) {
            expect(error, same(failure));
            expect(stack.toString(), contains('injected-source-stack'));
          }
          if (document == null) {
            expect(raw.closes, 1);
          } else {
            expect(
              raw.closes,
              0,
            ); // A failed page does not destroy the session.
            raw.failure = null;
            raw.failClose = false;
            expect(await document.readPage(0), fixturePage(0));
            await document.close();
            expect(raw.closes, 1);
          }
        },
      );
    }
  }
  test(
    'bad ZIP stays a document error and cleanup failure cannot mask it',
    () async {
      final raw = TrackingData(Uint8List(100))..failClose = true;
      await expectLater(
        useCase(TrackingStorage(raw)).execute(const DocumentId('document')),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(raw.closes, 1);
    },
  );
  test('fingerprint mismatch remains distinct and closes once', () async {
    final raw = TrackingData(bytes)..failClose = true;
    await expectLater(
      useCase(
        TrackingStorage(raw),
        fingerprint: 'wrong',
      ).execute(const DocumentId('document')),
      throwsA(isA<ComicDocumentFingerprintMismatch>()),
    );
    expect(raw.closes, 1);
  });
  test('unsupported format survives cleanup failure', () async {
    final raw = TrackingData(bytes)..failClose = true;
    await expectLater(
      useCase(
        TrackingStorage(raw),
        format: DocumentFormat.pdf,
      ).execute(const DocumentId('document')),
      throwsA(isA<UnsupportedDocumentFormatException>()),
    );
    expect(raw.closes, 1);
  });
  test(
    'CRC corruption remains a document error and session retains ownership',
    () async {
      final corrupt = Uint8List.fromList(bytes);
      // Change the first central-directory CRC; local data remains decodable.
      for (var i = corrupt.length - 22; i >= 0; i--) {
        if (corrupt[i] == 0x50 &&
            corrupt[i + 1] == 0x4b &&
            corrupt[i + 2] == 1 &&
            corrupt[i + 3] == 2) {
          corrupt[i + 16] ^= 1;
          break;
        }
      }
      final raw = TrackingData(corrupt);
      final document = await useCase(
        TrackingStorage(raw),
      ).execute(const DocumentId('document'));
      await expectLater(
        document.readPage(3),
        throwsA(
          isA<ComicDocumentException>().having(
            (e) => e.toString(),
            'message',
            contains('CRC'),
          ),
        ),
      );
      expect(raw.closes, 0);
      await document.close();
      expect(raw.closes, 1);
    },
  );
}

class TrackingStorage implements StorageSource {
  TrackingStorage(this.raw);
  final TrackingData raw;
  @override
  final SourceId id = const SourceId('tracked');
  @override
  String get displayName => 'Synthetic';
  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(randomAccess: true);
  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => raw;
  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw UnimplementedError();
  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw UnimplementedError();
}

class TrackingData implements RandomAccessDataSource {
  TrackingData(this.bytes);
  final Uint8List bytes;
  SourceException? failure;
  StackTrace stack = StackTrace.current;
  bool failClose = false;
  int closes = 0;
  @override
  String get identifier => 'synthetic';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (failure != null) Error.throwWithStackTrace(failure!, stack);
    final end = offset + maxLength;
    return Uint8List.sublistView(
      bytes,
      offset,
      end > bytes.length ? bytes.length : end,
    );
  }

  @override
  Future<void> close() async {
    closes++;
    if (failClose) throw StateError('synthetic cleanup failure');
  }
}
