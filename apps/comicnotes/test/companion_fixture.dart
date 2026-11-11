import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/companions/companion_model.dart';
import 'package:comicnotes/features/companions/companion_service.dart';
import 'package:comicnotes/features/companions/companion_storage.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_sources/testing/fake_remote_storage_source.dart';
import 'package:path/path.dart' as p;

import 'editorial_fixture.dart';

class CompanionFixture {
  CompanionFixture._(
    this.root,
    this.file,
    this.fixture,
    this.remote,
    this.env,
    this.storage,
    this.session,
  );
  final Directory root;
  final File file;
  final EditorialFixture fixture;
  final FakeRemoteStorageSource remote;
  final CompanionEnvironment env;
  final MemoryCompanions storage;
  final EditorialSession session;
  final remoteLocator = SourceLocator('/books/renamed.cbz');
  CompanionTarget get remoteTarget =>
      CompanionTarget(source: remote, locator: remoteLocator, label: '模拟远端');
  CompanionTarget get localTarget => CompanionTarget(
    source: env.registry.require(const SourceId('local')),
    locator: SourceLocator(file.path),
    label: '临时本地',
  );

  static Future<CompanionFixture> create() async {
    final root = await Directory.systemTemp.createTemp(
      'manjian-companion-flow-',
    );
    try {
      final random = Random(718);
      // Incompressible non-page bytes ensure ZIP metadata + two tiny pages
      // remain a strict fraction of the source. Small-file refusal has its own test.
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('0.jpg', [1, 2, 3, 4]))
        ..addFile(ArchiveFile.bytes('1.jpg', [5, 6, 7, 8]))
        ..addFile(
          ArchiveFile.bytes(
            'unread.bin',
            List<int>.generate(1024 * 1024, (_) => random.nextInt(256)),
          ),
        );
      final bytes = ZipEncoder().encode(archive);
      final file = await File(
        p.join(root.path, 'original.cbz'),
      ).writeAsBytes(bytes);
      final doc = await CbzDocument.open(file.path, id: editorialBook);
      final fixture = EditorialFixture(document: doc);
      final store = SqliteDocumentStore(fixture.database);
      store.saveReplica(
        DocumentReplica(
          id: const DocumentReplicaId('test-local'),
          documentId: doc.id,
          sourceId: const SourceId('local'),
          locator: SourceLocator(file.path),
          kind: DocumentReplicaKind.local,
        ),
      );
      final remote = FakeRemoteStorageSource()
        ..addFile(SourceLocator('/books/renamed.cbz'), bytes);
      final registry = SourceRegistry([const LocalStorageSource(), remote]);
      final storage = MemoryCompanions();
      final env = CompanionEnvironment(
        database: fixture.database,
        catalog: fixture.catalog,
        documents: store,
        registry: registry,
        factory: const DefaultDocumentFactory(),
        storage: storage,
      );
      final session = EditorialSession(
        catalog: fixture.catalog,
        document: doc,
        native: EditorialTestNative(),
        localPath: file.path,
      );
      return CompanionFixture._(
        root,
        file,
        fixture,
        remote,
        env,
        storage,
        session,
      );
    } catch (_) {
      await root.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> close() async {
    await fixture.close();
    await root.delete(recursive: true);
  }
}

class MemoryCompanions implements CompanionStorage {
  final files = <String, Map<String, String>>{};
  int creates = 0;
  bool loseAcknowledgement = false;
  Future<void> Function(CompanionLocation, String)? beforeCreate;
  @override
  bool supports(CompanionTarget target) => true;
  @override
  Future<CompanionLocation> locate(
    CompanionTarget target,
    CancellationToken token,
  ) async {
    final stat = await target.source.stat(target.locator, cancellation: token);
    return CompanionLocation(target, stat, target.locator.value);
  }

  @override
  Future<CompanionBundle> read(
    CompanionLocation location,
    CancellationToken token,
  ) async {
    token.throwIfCancelled();
    final records = <ManjianCompanion>[];
    final names = <String, String>{};
    for (final file
        in (files[location.target.key] ?? <String, String>{}).entries) {
      final decoded = ManjianCompanion.decode(file.value);
      records.add(decoded);
      names[decoded.revision] = file.key;
    }
    return CompanionBundle(records, names: names);
  }

  @override
  Future<void> create(
    CompanionLocation location,
    String name,
    String payload,
    CancellationToken token,
  ) async {
    token.throwIfCancelled();
    await beforeCreate?.call(location, payload);
    token.throwIfCancelled();
    final target = files.putIfAbsent(location.target.key, () => {});
    if (target.containsKey(name) && target[name] != payload) {
      throw StateError('No overwrite');
    }
    creates++;
    target[name] = payload;
    if (loseAcknowledgement) {
      loseAcknowledgement = false;
      throw StateError('Simulated lost response after remote success');
    }
  }
}
