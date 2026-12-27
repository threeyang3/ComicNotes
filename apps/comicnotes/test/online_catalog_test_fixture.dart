import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/catalogs/online_catalog_service.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

/// Every byte and database in this harness belongs to the current test run.
/// Vault hooks simulate delayed platform operations without using Keychain.
class CatalogTestFixture {
  CatalogTestFixture._();

  static Future<CatalogTestFixture> create() async {
    final fixture = CatalogTestFixture._();
    fixture.dir = await Directory.systemTemp.createTemp('opds-service-test-');
    final root = await fixture.dir.resolveSymbolicLinks();
    fixture.db = sqlite3.openInMemory();
    fixture.catalog = SqliteLibraryCatalog(fixture.db);
    fixture.documents = SqliteDocumentStore(fixture.db);
    fixture.registry = SourceRegistry([const LocalStorageSource()]);
    fixture.files = OfflineFiles('$root/offline');
    fixture.offlineStore = SqliteOfflineStore(fixture.db);
    fixture.offline = OfflineCoordinator(
      store: fixture.offlineStore,
      documents: fixture.documents,
      replicas: fixture.documents,
      registry: fixture.registry,
      files: fixture.files,
      usage: ReplicaUsage(),
      validateImage: (bytes) async {
        inspectCatalogImage(bytes);
      },
      catalog: fixture.catalog,
    );
    fixture.opener = OpenDocumentUseCase(
      documents: fixture.documents,
      replicas: fixture.documents,
      pageMaps: fixture.catalog,
      sources: fixture.registry,
      offline: fixture.offlineStore,
      offlineFiles: fixture.files,
    );
    fixture.queue = DownloadQueue(
      store: SqliteDownloadQueueStore(fixture.db),
      offline: fixture.offline,
      readingActivity: fixture.activity,
      isReading: () => false,
      inspect: (_, _, _) async => throw StateError(
        'Deferred catalogs use the existing full-file preparation path',
      ),
    )..recover();
    fixture.service = fixture.newService();
    return fixture;
  }

  late final Directory dir;
  late final Database db;
  late final SqliteLibraryCatalog catalog;
  late final SqliteDocumentStore documents;
  late final SourceRegistry registry;
  late final OfflineFiles files;
  late final SqliteOfflineStore offlineStore;
  late final OfflineCoordinator offline;
  late final OpenDocumentUseCase opener;
  late final DownloadQueue queue;
  late OnlineCatalogService service;
  final activity = ValueNotifier(false);
  final vault = <String, String>{};
  final secretReads = <String>[];
  final secretWrites = <String>[];
  final secretDeletes = <String>[];
  Future<void> Function(String)? beforeRead;
  Future<void> Function(String, String)? beforeWrite;
  Future<void> Function(String)? beforeDelete;

  OnlineCatalogService newService({
    DownloadQueue? downloadQueue,
    FutureOr<String?> Function()? readManjianBearerToken,
    DateTime Function()? now,
  }) => OnlineCatalogService(
    catalog: catalog,
    documents: documents,
    registry: registry,
    opener: opener,
    downloadQueue: downloadQueue ?? queue,
    readManjianBearerToken: readManjianBearerToken,
    now: now,
    readSecret: (key) async {
      secretReads.add(key);
      final result = vault[key];
      await beforeRead?.call(key);
      return result;
    },
    writeSecret: (key, value) async {
      secretWrites.add(key);
      await beforeWrite?.call(key, value);
      vault[key] = value;
    },
    deleteSecret: (key) async {
      secretDeletes.add(key);
      await beforeDelete?.call(key);
      vault.remove(key);
    },
  );

  Future<void> close() async {
    service.dispose();
    queue.dispose();
    activity.dispose();
    catalog.close();
    await dir.delete(recursive: true);
  }
}
