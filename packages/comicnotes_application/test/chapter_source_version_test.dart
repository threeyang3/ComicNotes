import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'temporarily unavailable originals fall back without losing eligibility',
    () async {
      final directory = await Directory.systemTemp.createTemp('comic-replica-');
      addTearDown(() => directory.delete(recursive: true));
      final fallback = await File(
        '${directory.path}/volume.cbz',
      ).writeAsBytes(_archive(pageByte: 1));
      final original = SourceLocator('original-bookmark');
      final source = _UnavailableLocal(original);
      final document = Document(
        id: _bookId,
        format: DocumentFormat.cbz,
        pageCount: 1,
      );
      final store = MemoryDocumentStore(
        documents: [document],
        replicas: [
          for (final (locator, day) in [
            (original, 2),
            (SourceLocator(fallback.path), 1),
          ])
            DocumentReplica(
              id: DocumentReplicaId(locator.value),
              documentId: _bookId,
              sourceId: source.id,
              locator: locator,
              kind: DocumentReplicaKind.local,
              updatedAt: DateTime.utc(2026, 1, day),
            ),
        ],
      );
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: MemoryLibraryCatalog(),
        sources: SourceRegistry([source]),
      );
      final opened = await opener.execute(_bookId);
      try {
        expect(await opened.readPage(0), [1]);
      } finally {
        await opened.close();
      }
      await fallback.delete();
      await expectLater(
        opener.execute(_bookId),
        throwsA(same(_originalUnavailable)),
      );
      expect(
        store
            .replicasForDocument(_bookId)
            .firstWhere((replica) => replica.locator == original)
            .availability,
        DocumentAvailability.available,
      );
    },
  );

  test(
    'refreshes a replaced archive without replacing reader page identity',
    () async {
      final directory = await Directory.systemTemp.createTemp('comic-toc-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/volume.cbz');
      await file.writeAsBytes(_archive(pageByte: 1, title: 'Original chapter'));
      const source = LocalStorageSource();
      final locator = SourceLocator(file.path);
      final original = await CbzDocument.open(file.path, id: _bookId);
      final fingerprint = original.fingerprint;
      final pages = original.documentPages;
      await original.close();
      final document = Document(
        id: _bookId,
        format: DocumentFormat.cbz,
        pageCount: 1,
        fingerprint: fingerprint,
      );
      final useCase = _useCase(document, source, [locator], local: true);
      useCase.pageMaps.saveDocumentPages(_bookId, pages);
      final first = await useCase.readChapterSnapshot(_bookId);
      expect(first.sourceVersion, await useCase.chapterSourceVersion(_bookId));
      expect(first.chapters.single.title, 'Original chapter');

      await file.writeAsBytes(
        _archive(pageByte: 2, title: 'Replacement chapter'),
      );
      final replacement = await useCase.readChapterSnapshot(_bookId);
      expect(replacement.sourceVersion, isNot(first.sourceVersion));
      expect(replacement.chapters.single.title, 'Replacement chapter');
      expect(
        useCase.pageMaps.pagesForDocument(_bookId).single.id,
        pages.single.id,
      );
      expect(useCase.documents.documentById(_bookId)?.fingerprint, fingerprint);
      await expectLater(
        useCase.execute(_bookId),
        throwsA(isA<ComicDocumentFingerprintMismatch>()),
      );
    },
  );

  test(
    'validates a fallback archive and its revised companion without range reads',
    () async {
      final remote = _VersionedRemote();
      final locator = SourceLocator('/books/volume.cbz');
      final missing = SourceLocator('/books/stale.cbz');
      final companion = SourceLocator('${locator.value}$mangaTagSidecarSuffix');
      remote.save(locator, _archive(pageByte: 1), 'archive-a');
      final useCase = _useCase(
        Document(id: _bookId, format: DocumentFormat.cbz, pageCount: 1),
        remote,
        [missing, locator],
      );
      final absent = await useCase.chapterSourceVersion(_bookId);
      expect(absent, isNotNull);
      expect(remote.inner.requestCount, 0);
      expect(remote.opens, isEmpty);

      remote.save(companion, _sidecar('Chapter one'), 'sidecar-a');
      final first = await useCase.readChapterSnapshot(_bookId);
      expect(first.sourceVersion, isNot(absent));
      expect(first.chapters.single.title, 'Chapter one');
      expect(remote.opens, [locator, companion]);

      remote.save(companion, _sidecar('Chapter two'), 'sidecar-b');
      final ranges = remote.inner.requestCount;
      final changed = await useCase.chapterSourceVersion(_bookId);
      expect(changed, isNot(first.sourceVersion));
      expect(remote.inner.requestCount, ranges);
      expect(remote.opens, [locator, companion]);
      expect(
        (await useCase.readChapterSnapshot(_bookId)).chapters.single.title,
        'Chapter two',
      );

      remote.companionUnavailable = true;
      await expectLater(
        useCase.readChapterSnapshot(_bookId),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.notFound,
          ),
        ),
      );
      remote.revisions.remove(companion);
      expect(await useCase.chapterSourceVersion(_bookId), isNull);
    },
  );
}

const _bookId = DocumentId('volume');

const _originalUnavailable = SourceException(
  kind: SourceErrorKind.unavailable,
  message: 'The original needs to be selected again',
  retryable: true,
);

final class _UnavailableLocal extends LocalStorageSource {
  const _UnavailableLocal(this.original);

  final SourceLocator original;

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    if (locator == original) throw _originalUnavailable;
    return super.openRandomAccess(locator, cancellation: cancellation);
  }
}

OpenDocumentUseCase _useCase(
  Document document,
  StorageSource source,
  List<SourceLocator> locators, {
  bool local = false,
}) {
  final store = MemoryDocumentStore(
    documents: [document],
    replicas: [
      for (final (index, locator) in locators.indexed)
        DocumentReplica(
          id: DocumentReplicaId(locator.value),
          documentId: document.id,
          sourceId: source.id,
          locator: locator,
          kind: local
              ? DocumentReplicaKind.managedLocal
              : DocumentReplicaKind.remote,
          updatedAt: DateTime.utc(2026, 1, locators.length - index),
        ),
    ],
  );
  return OpenDocumentUseCase(
    documents: store,
    replicas: store,
    pageMaps: MemoryLibraryCatalog(),
    sources: SourceRegistry([source]),
  );
}

List<int> _archive({required int pageByte, String? title}) {
  final archive = Archive()..addFile(ArchiveFile.bytes('1.png', [pageByte]));
  if (title != null) {
    archive.addFile(
      ArchiveFile.bytes(
        'ComicInfo.xml',
        utf8.encode(
          '<ComicInfo><Pages><Page Image="0" Bookmark="$title"/></Pages></ComicInfo>',
        ),
      ),
    );
  }
  return ZipEncoder().encode(archive);
}

List<int> _sidecar(String title) => utf8.encode(
  jsonEncode({
    'version': 1,
    'format': 'cbz',
    'chapters': [
      {
        'title': title,
        'start': {'index': 0},
      },
    ],
  }),
);

class _VersionedRemote implements StorageSource, SiblingStorageSource {
  final inner = FakeRemoteStorageSource();
  final revisions = <SourceLocator, String>{};
  final opens = <SourceLocator>[];
  bool companionUnavailable = false;

  void save(SourceLocator locator, List<int> bytes, String revision) {
    inner.addFile(locator, bytes);
    revisions[locator] = revision;
  }

  @override
  SourceCapabilities get capabilities => inner.capabilities;

  @override
  String get displayName => inner.displayName;

  @override
  SourceId get id => inner.id;

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => inner.list(locator, cancellation: cancellation);

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    opens.add(locator);
    if (companionUnavailable && locator.value.endsWith(mangaTagSidecarSuffix)) {
      throw const SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Link failed',
        retryable: true,
      );
    }
    return inner.openRandomAccess(locator, cancellation: cancellation);
  }

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) => inner.siblingWithSuffix(file, suffix, cancellation: cancellation);

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final stat = await inner.stat(locator, cancellation: cancellation);
    return SourceStat(
      locator: locator,
      kind: stat.kind,
      size: stat.size,
      revision: revisions[locator],
    );
  }
}
