import '../features/discovery/comic_discovery.dart';
import '../features/discovery/bangumi_account.dart';
import '../features/discovery/discovery_store.dart';
import '../features/discovery/series_metadata.dart';
import '../features/discovery/wikipedia_publication_service.dart';
import '../features/sources/remote_preparation_controller.dart';
import '../features/accounts/cloud_accounts.dart';
import '../features/sync/reading_progress_sync.dart';
import '../features/sync/notes_sync_data.dart';
import '../features/sync/nutstore_sync.dart';
import '../features/notes/note_attachments.dart';
import '../features/upload/baidu_import_upload.dart';
import '../features/offline/download_queue.dart';
import '../features/offline/download_queue_store.dart';
import '../features/backup/library_backup.dart';
import '../features/covers/cover_cache.dart';
import '../features/documents/local_document_factory.dart';
import '../features/library/series_link_icons.dart';
import '../features/library/series_related_links_store.dart';
import 'dart:ui' as ui;
import 'dart:io';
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
import 'package:flutter/foundation.dart';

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
    required this.readingProgressSync,
    required this.baiduImportUpload,
    required this.nutstoreSync,
    required this.seriesRelatedLinks,
    required this.seriesLinkIcons,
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
  final ReadingProgressSyncController readingProgressSync;
  final BaiduImportUploadController baiduImportUpload;
  final NutstoreSyncController nutstoreSync;
  final SeriesRelatedLinksStore seriesRelatedLinks;
  final SeriesLinkIcons seriesLinkIcons;
}

Future<AppDependencies> openAppDependencies() async {
  final directory = await getApplicationSupportDirectory();
  await LibraryBackup(directory.path).applyPendingRestore();
  final database = sqlite3.open(p.join(directory.path, 'comicnotes.sqlite'));
  final catalog = SqliteLibraryCatalog(database);
  final annotationStore = SqliteAnnotationStore(database);
  final documents = SqliteDocumentStore(database);
  final documentsDirectory = p.join(directory.path, 'documents');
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
  final baiduImportUpload = BaiduImportUploadController(
    database: database,
    catalog: catalog,
    replicas: documents,
    accounts: accounts.accounts.records,
    registry: sources,
    documentsDirectory: documentsDirectory,
  );
  final readingProgressSync = ReadingProgressSyncController(
    catalog: catalog,
    onLibraryMerged: baiduImportUpload.reconcile,
  );
  final nutstoreSync = NutstoreSyncController(
    settings: File(p.join(directory.path, 'nutstore-sync.json')),
    notes: NotesSyncData(
      store: annotationStore,
      attachments: NoteAttachments(p.join(directory.path, 'note-attachments')),
    ),
    catalog: catalog,
    accounts: accounts.accounts.records,
    registry: sources,
    onLibraryMerged: baiduImportUpload.reconcile,
  );
  final progressChanged = catalog.onLocalProgressChanged;
  final libraryChanged = catalog.onLocalLibraryChanged;
  catalog.onLocalProgressChanged = () {
    progressChanged?.call();
    nutstoreSync.schedule();
  };
  catalog.onLocalLibraryChanged = () {
    libraryChanged?.call();
    nutstoreSync.schedule();
  };
  nutstoreSync.addListener(
    () => readingProgressSync.setNutstoreActive(nutstoreSync.wasConfigured),
  );
  var iCloudRevision = readingProgressSync.revision;
  readingProgressSync.addListener(() {
    if (iCloudRevision == readingProgressSync.revision) return;
    iCloudRevision = readingProgressSync.revision;
    nutstoreSync.schedule();
  });
  accounts.addListener(nutstoreSync.schedule);
  await nutstoreSync.restore();
  final accountActivity = Listenable.merge([accounts, accounts.cloud]);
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
    accountActivity: accountActivity,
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
    wikipedia: WikipediaPublicationService(database),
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
    accountChanges: accountActivity,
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
          )
        else if (CloudSourceKind.of(row.provider) case final kind?)
          BrowseSourceInfo(
            row.id,
            row.displayName.trim().isEmpty ? kind.label : row.displayName,
            kind.root,
            accounts.restoring ? '正在恢复来源' : accounts.cloud.rowStatus(row),
            providerLabel: kind.label,
          ),
    ],
  );
  unawaited(accounts.restore());
  unawaited(bangumiAccount.restore());
  unawaited(readingProgressSync.restore());
  return AppDependencies(
    preparations: preparations,
    accounts: accounts,
    offline: offline,
    downloadQueue: downloadQueue,
    sources: browsing,
    catalog: catalog,
    annotationStore: annotationStore,
    documentsDirectory: documentsDirectory,
    database: database,
    openDocument: opener,
    readingProgressSync: readingProgressSync,
    baiduImportUpload: baiduImportUpload,
    nutstoreSync: nutstoreSync,
    seriesRelatedLinks: SeriesRelatedLinksStore(database),
    seriesLinkIcons: SeriesLinkIcons(
      Directory(p.join(directory.path, 'series-link-icons')),
    ),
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
