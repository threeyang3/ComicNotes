import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/library/local_import_removal.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart' show remoteArchive;

void main() {
  late _Fixture f;
  setUp(() async {
    f = _Fixture();
    await f.init();
  });

  test(
    'owned import deletion preserves original, download, notes and catalog after reopen',
    () async {
      final download = await f.addDownload();
      final originalDigest = await _digest(f.original);
      final downloadedDigest = await _digest(download);
      final noteImage = (await f.attachments.read(f.note))!.bytes;
      final before = f.preservedRows();
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 1);
      expect(result.detachedFiles, 0);
      expect(await File(f.imported.location).exists(), isFalse);
      expect(await _digest(f.original), originalDigest);
      expect(await _digest(download), downloadedDigest);
      expect(f.service.importedReplicas(f.id), isEmpty);
      f.reopen();
      expect(f.preservedRows(), before);
      expect(f.catalog.entries.single.document.id, f.id);
      expect(
        f.replicas
            .replicasForDocument(f.id)
            .any((r) => r.id.value.startsWith('offline-')),
        isTrue,
      );
      expect((await f.attachments.read(f.note))!.bytes, noteImage);
      expect(f.service.importedReplicas(f.id), isEmpty);
    },
  );

  test(
    'external legacy paths and symbolic links are detached without deleting their files',
    () async {
      final originalDigest = await _digest(f.original);
      final fileLink = Link(p.join(f.documents.path, 'linked.cbz'));
      await fileLink.create(f.original.path);
      final directoryLink = Link(p.join(f.documents.path, 'linked-directory'));
      await directoryLink.create(f.original.parent.path);
      f.addImport('legacy-external', f.original.path);
      f.addImport('file-link', fileLink.path);
      f.addImport(
        'directory-link',
        p.join(directoryLink.path, p.basename(f.original.path)),
      );
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 1);
      expect(result.detachedFiles, 3);
      expect(await _digest(f.original), originalDigest);
      expect(await fileLink.exists(), isTrue);
      expect(await directoryLink.exists(), isTrue);
      expect(f.service.importedReplicas(f.id), isEmpty);
      f.reopen();
      expect(f.catalog.entries, hasLength(1));
      expect(f.annotations.forDocument(f.id), hasLength(1));
    },
  );

  test('a symbolic managed root is never treated as file ownership', () async {
    final alias = Link(p.join(f.root.path, 'documents-alias'));
    await alias.create(f.original.parent.path);
    f.addImport(
      'legacy-root-link',
      p.join(alias.path, p.basename(f.original.path)),
    );
    final service = LocalImportRemoval(
      replicas: f.replicas,
      usage: f.usage,
      offline: f.offline,
      documentsDirectory: alias.path,
    );
    final originalDigest = await _digest(f.original);
    final importedDigest = await _digest(File(f.imported.location));
    final result = await service.remove(f.id);
    expect(result.deletedFiles, 0);
    expect(result.detachedFiles, 2);
    expect(await _digest(f.original), originalDigest);
    expect(await _digest(File(f.imported.location)), importedDigest);
    expect(await alias.exists(), isTrue);
  });

  test(
    'a referenced original inside the managed folder is detached intact',
    () async {
      final reference = await f.original.copy(
        p.join(f.documents.path, 'referenced-original.cbz'),
      );
      final digest = await _digest(reference);
      f.replicas.saveReplica(
        DocumentReplica(
          id: const DocumentReplicaId('reference-in-managed-directory'),
          documentId: f.id,
          sourceId: const SourceId('local'),
          location: reference.path,
          kind: DocumentReplicaKind.local,
        ),
      );
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 1);
      expect(result.detachedFiles, 1);
      expect(await _digest(reference), digest);
      expect(f.service.importedReplicas(f.id), isEmpty);
    },
  );

  test('every imported replica is locked before any file is deleted', () async {
    final secondFile = await f.original.copy(
      p.join(f.documents.path, 'second.cbz'),
    );
    final second = f.addImport('z-second', secondFile.path);
    final releaseReader = f.usage.acquire(second.id);
    await expectLater(
      f.service.remove(f.id),
      throwsA(
        isA<LocalImportRemovalException>().having(
          (e) => e.code,
          'code',
          'inUse',
        ),
      ),
    );
    expect(await File(f.imported.location).exists(), isTrue);
    expect(await secondFile.exists(), isTrue);
    expect(f.service.importedReplicas(f.id), hasLength(2));
    // The earlier acquired delete lease was released when the second was busy.
    f.usage.acquire(f.imported.id)();
    releaseReader();
    final result = await f.service.remove(f.id);
    expect(result.deletedFiles, 2);
    expect(result.detachedFiles, 0);
  });

  test(
    'missing imported files can clear their registration while retaining provenance',
    () async {
      final before = f.preservedRows();
      await File(f.imported.location).delete();
      expect(f.service.importedReplicas(f.id), hasLength(1));
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 0);
      expect(result.detachedFiles, 1);
      f.reopen();
      expect(f.replicas.replicasForDocument(f.id), isEmpty);
      expect(f.preservedRows(), before);
    },
  );

  test(
    'filesystem failure keeps the import registration and can be retried',
    () async {
      final before = f.preservedRows();
      final importDirectory = File(f.imported.location).parent.path;
      final chmod = await Process.run('chmod', ['500', importDirectory]);
      expect(chmod.exitCode, 0);
      try {
        await expectLater(
          f.service.remove(f.id),
          throwsA(
            isA<LocalImportRemovalException>().having(
              (e) => e.code,
              'code',
              'file',
            ),
          ),
        );
      } finally {
        final restore = await Process.run('chmod', ['700', importDirectory]);
        expect(restore.exitCode, 0);
      }
      expect(await File(f.imported.location).exists(), isTrue);
      expect(f.service.importedReplicas(f.id), hasLength(1));
      expect(f.preservedRows(), before);
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 1);
    },
  );

  test(
    'database failure reports the removed file and retry clears its stale registration',
    () async {
      final before = f.preservedRows();
      f.db.execute(
        "CREATE TRIGGER fail_import_delete BEFORE DELETE ON document_replicas WHEN OLD.id='local-import' BEGIN SELECT RAISE(ABORT,'test deletion failure'); END",
      );
      await expectLater(
        f.service.remove(f.id),
        throwsA(
          isA<LocalImportRemovalException>()
              .having((e) => e.code, 'code', 'storage')
              .having((e) => e.deletedFiles, 'deleted files', 1),
        ),
      );
      expect(await File(f.imported.location).exists(), isFalse);
      expect(f.service.importedReplicas(f.id), hasLength(1));
      f.reopen();
      expect(f.preservedRows(), before);
      f.db.execute('DROP TRIGGER fail_import_delete');
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 0);
      expect(result.detachedFiles, 1);
      f.reopen();
      expect(f.preservedRows(), before);
      expect(f.service.importedReplicas(f.id), isEmpty);
      expect(await f.original.exists(), isTrue);
    },
  );

  test(
    'failed batches report completed replicas and retry only what remains',
    () async {
      final secondFile = await f.original.copy(
        p.join(f.documents.path, 'second.cbz'),
      );
      f.addImport('z-second', secondFile.path);
      f.db.execute(
        "CREATE TRIGGER fail_second_delete BEFORE DELETE ON document_replicas WHEN OLD.id='z-second' BEGIN SELECT RAISE(ABORT,'test second deletion failure'); END",
      );
      await expectLater(
        f.service.remove(f.id),
        throwsA(
          isA<LocalImportRemovalException>()
              .having((e) => e.code, 'code', 'storage')
              .having((e) => e.deletedFiles, 'deleted files', 2),
        ),
      );
      expect(f.service.importedReplicas(f.id).single.id.value, 'z-second');
      f.db.execute('DROP TRIGGER fail_second_delete');
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 0);
      expect(result.detachedFiles, 1);
      expect(f.service.importedReplicas(f.id), isEmpty);
    },
  );

  test(
    'download identities are excluded even with historical or missing operations',
    () async {
      final download = await f.addDownload(phase: OfflinePhase.deleted);
      final orphan = await f.original.copy(
        p.join(f.documents.path, 'orphan-download.cbz'),
      );
      f.addImport('offline-orphan', orphan.path);
      expect(f.service.importedReplicas(f.id).map((r) => r.id), [
        f.imported.id,
      ]);
      final result = await f.service.remove(f.id);
      expect(result.deletedFiles, 1);
      expect(await download.exists(), isTrue);
      expect(await orphan.exists(), isTrue);
      expect(f.replicas.replicasForDocument(f.id), hasLength(2));
      await expectLater(
        f.service.remove(f.id),
        throwsA(
          isA<LocalImportRemovalException>().having(
            (e) => e.code,
            'code',
            'notImported',
          ),
        ),
      );
    },
  );
}

Future<String> _digest(File file) async =>
    sha256.convert(await file.readAsBytes()).toString();

class _Fixture {
  final id = const DocumentId('local-document');
  final usage = ReplicaUsage();
  late Directory root, documents;
  late File original;
  Database? _db;
  Database get db => _db!;
  late SqliteLibraryCatalog catalog;
  late SqliteDocumentStore replicas;
  late SqliteAnnotationStore annotations;
  late SqliteOfflineStore offline;
  late DocumentReplica imported;
  late Annotation note;
  late NoteAttachments attachments;
  LocalImportRemoval get service => LocalImportRemoval(
    replicas: replicas,
    usage: usage,
    offline: offline,
    documentsDirectory: documents.path,
  );

  Future<void> init() async {
    final temporary = await Directory.systemTemp.createTemp(
      'manjian-local-removal-',
    );
    addTearDown(() async {
      _db?.dispose();
      await temporary.delete(recursive: true);
    });
    root = Directory(await temporary.resolveSymbolicLinks());
    documents = await Directory(p.join(root.path, 'documents')).create();
    final external = await Directory(
      p.join(root.path, 'external-originals'),
    ).create();
    original = await File(
      p.join(external.path, 'Original.cbz'),
    ).writeAsBytes(remoteArchive(count: 3));
    _open();
    final copy = await LocalDocumentFactory.importCopy(
      original.path,
      documents.path,
      id,
    );
    final document = copy.document;
    imported = DocumentReplica(
      id: const DocumentReplicaId('local-import'),
      documentId: id,
      sourceId: const SourceId('local'),
      location: copy.replicaLocation,
      kind: DocumentReplicaKind.managedLocal,
    );
    final series = Series(
      id: const SeriesId('series'),
      title: 'Original series',
    );
    catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: series.id,
          title: 'Original volume',
        ),
        document: Document(
          id: id,
          format: DocumentFormat.cbz,
          pageCount: document.pageCount,
          fingerprint: document.fingerprint,
          pages: document.documentPages,
        ),
        documentPages: document.documentPages,
        replica: imported,
      ),
    );
    catalog.saveDocumentEdition(id, '台版');
    catalog.updateProgress(
      DocumentProgress(
        documentId: id,
        pageId: document.pageAt(1).id,
        pageIndex: 1,
        updatedAt: DateTime.utc(2026, 11, 3),
      ),
    );
    final shelf = Shelf(id: const ShelfId('shelf'), title: 'Keep shelf');
    catalog.saveShelf(shelf);
    catalog.setDocumentOnShelf(shelf.id, id, true);
    note = Annotation(
      id: 'preserved-note',
      documentId: id,
      publicationId: 'volume',
      pageId: document.pageAt(0).id,
      pageIndex: 0,
      kind: AnnotationKind.region,
      body: '保留的感想',
      tags: ['保留标签'],
      region: NormalizedRect(.1, .1, .8, .8),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    annotations.save(note);
    attachments = NoteAttachments(p.join(root.path, 'note-attachments'));
    await attachments.save(
      note,
      ResolvedAnnotationImage(
        bytes: await document.readPage(0),
        quality: AnnotationImageQuality.original,
      ),
    );
    await document.close();
  }

  void _open() {
    _db = sqlite3.open(p.join(root.path, 'catalog.sqlite'));
    catalog = SqliteLibraryCatalog(db);
    replicas = SqliteDocumentStore(db);
    annotations = SqliteAnnotationStore(db);
    offline = SqliteOfflineStore(db);
  }

  void reopen() {
    db.dispose();
    _db = null;
    _open();
  }

  DocumentReplica addImport(String identity, String location) {
    final replica = DocumentReplica(
      id: DocumentReplicaId(identity),
      documentId: id,
      sourceId: const SourceId('local'),
      location: location,
      kind: DocumentReplicaKind.managedLocal,
    );
    replicas.saveReplica(replica);
    return replica;
  }

  Future<File> addDownload({
    OfflinePhase phase = OfflinePhase.completed,
  }) async {
    final operation = OfflineOperation(
      id: '11111111-1111-4111-8111-111111111111',
      documentId: id,
      sourceReplicaId: const DocumentReplicaId('remote'),
      sourceId: const SourceId('account-A'),
      fingerprint: catalog.entries.single.document.fingerprint!,
      pageMap: pageMapSignature(catalog.pagesForDocument(id)),
      size: await original.length(),
      phase: phase,
      ownsFinal: phase == OfflinePhase.completed,
    );
    final file = File(p.join(root.path, 'offline', operation.target));
    await file.parent.create(recursive: true);
    await original.copy(file.path);
    offline.save(operation);
    replicas.saveReplica(
      DocumentReplica(
        id: operation.replicaId,
        documentId: id,
        sourceId: const SourceId('local'),
        location: file.path,
        kind: DocumentReplicaKind.managedLocal,
      ),
    );
    return file;
  }

  String preservedRows() => jsonEncode({
    for (final table in [
      'series',
      'publications',
      'documents',
      'publication_documents',
      'document_pages',
      'reading_progress',
      'annotations',
      'annotation_tags',
      'document_editions',
      'shelves',
      'shelf_series',
      'shelf_documents',
      'shelf_exclusions',
    ])
      table: db
          .select('SELECT * FROM $table ORDER BY rowid')
          .map((row) => Map<String, Object?>.from(row))
          .toList(),
  });
}
