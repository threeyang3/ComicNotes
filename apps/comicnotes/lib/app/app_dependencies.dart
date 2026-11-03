import '../features/discovery/comic_discovery.dart';
import '../features/discovery/bangumi_account.dart';
import '../features/discovery/discovery_store.dart';
import '../features/discovery/series_metadata.dart';
import '../features/sources/remote_preparation_controller.dart';
import '../features/offline/download_queue.dart';
import '../features/offline/download_queue_store.dart';
import '../features/backup/library_backup.dart';
import '../features/covers/cover_cache.dart';
import '../features/documents/local_document_factory.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import '../features/sources/sources_controller.dart';
import 'dart:async';
import 'account_controller.dart';
import '../platform/personal_baidu_configuration.dart';
import '../platform/keychain_credential_store.dart';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

class AppDependencies {
  const AppDependencies({
    required this.catalog,
    required this.annotationStore,
    required this.documentsDirectory,
    required this.database,
    required this.openDocument,
    required this.accounts,
    required this.sources,
    required this.offline,
    required this.downloadQueue,
    required this.preparations,
  });

  final RemotePreparationController preparations;
  final OfflineCoordinator offline;
  final DownloadQueue downloadQueue;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String documentsDirectory;
  final Database database;
  final OpenDocumentUseCase openDocument;
  final AccountController accounts;
  final SourcesController sources;
}

Future<AppDependencies> openAppDependencies() async {
  final directory = await getApplicationSupportDirectory();
  await LibraryBackup(directory.path).applyPendingRestore();
  final database = sqlite3.open(p.join(directory.path, 'comicnotes.sqlite'));
  final catalog = SqliteLibraryCatalog(database);
  final documents = SqliteDocumentStore(database);
  final sources = SourceRegistry([const LocalStorageSource()]);
  PersonalBaiduConfiguration? personalConfiguration;
  AccountProblem? configurationProblem;
  try {
    personalConfiguration = await PersonalBaiduConfiguration.load();
  } on AccountException catch (e) {
    configurationProblem = e.problem;
  }
  final accounts = AccountController(
    records: SqliteSourceAccountStore(database),
    credentials: const KeychainCredentialStore(),
    registry: sources,
    personalConfiguration: personalConfiguration,
    configurationProblem: configurationProblem,
  );
  final factory = LocalDocumentFactory(
    pdfCacheDirectory: p.join(directory.path, 'remote-pdf-cache'),
  );
  final usage = ReplicaUsage();
  final offline = OfflineCoordinator(
    store: SqliteOfflineStore(database),
    documents: documents,
    replicas: documents,
    registry: sources,
    files: OfflineFiles(p.join(directory.path, 'offline')),
    usage: usage,
    validateImage: validatePageImage,
    inspector: factory,
  );
  await offline.recover();
  final opener = OpenDocumentUseCase(
    factory: factory,
    documents: documents,
    replicas: documents,
    pageMaps: catalog,
    sources: sources,
    usage: usage,
    offline: offline.store,
  );
  final importer = AddRemotePublication(
    catalog: catalog,
    validateFirstPage: validatePageImage,
    inspector: factory,
  );
  final covers = CoverCache(
    directory: p.join(directory.path, 'covers'),
    openDocument: opener.execute,
  );
  final preparations = RemotePreparationController(
    catalog: catalog,
    registry: sources,
    importer: importer,
    openRaw: opener.execute,
    openRawCancellable: opener.execute,
    covers: covers,
  );
  final downloadQueue = DownloadQueue(
    store: SqliteDownloadQueueStore(database),
    offline: offline,
    readingActivity: preparations,
    isReading: () => preparations.isReading,
    inspect: preparations.prepareForDownload,
    accountActivity: accounts,
    accountsRestoring: () => accounts.restoring,
  )..recover();
  final discoveryStore = DiscoveryStore(database);
  final bangumiAccount = BangumiAccount(
    credentials: const KeychainCredentialStore(),
  );
  final discovery = ComicDiscovery(
    store: discoveryStore,
    registry: sources,
    catalog: catalog,
    importer: importer,
    bangumiAccount: bangumiAccount,
    metadata: BangumiMetadataProvider(
      discoveryStore,
      p.join(directory.path, 'metadata-covers'),
    ),
    onRegistered: preparations.schedule,
    isReading: () => preparations.isReading,
  );
  final browsing = SourcesController(
    discovery: discovery,
    registry: sources,
    catalog: catalog,
    importer: importer,
    onRegistered: preparations.schedule,
    deferredImport: true,
    accountChanges: accounts,
    isRestoring: () => accounts.restoring,
    describeSources: () => [
      for (final row in accounts.accounts.records.all())
        if (row.provider == 'baidu')
          BrowseSourceInfo(
            row.id,
            row.displayName.trim().isEmpty ? '百度网盘' : row.displayName,
            BaiduLocator.directory('/'),
            accounts.restoring
                ? '正在恢复来源'
                : accounts.rows.firstWhere((r) => r.id == row.id.value).status,
          ),
    ],
  );
  unawaited(accounts.restore());
  unawaited(bangumiAccount.restore());
  return AppDependencies(
    preparations: preparations,
    accounts: accounts,
    offline: offline,
    downloadQueue: downloadQueue,
    sources: browsing,
    catalog: catalog,
    annotationStore: SqliteAnnotationStore(database),
    documentsDirectory: p.join(directory.path, 'documents'),
    database: database,
    openDocument: opener,
  );
}

Future<void> validatePageImage(Uint8List bytes) async {
  ui.Codec? codec;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    frame.image.dispose();
  } catch (_) {
    throw const ComicDocumentException('First image cannot be decoded');
  } finally {
    codec?.dispose();
  }
}
