import '../features/sync/organization_cover_assets.dart';
import '../features/manjian_cloud/cloud_library.dart';
import '../features/discovery/comic_discovery.dart';
import '../features/reading_stats/reading_statistics_store.dart';
import '../features/reviews/personal_review_store.dart';
import '../features/automation/agent_library_service.dart';
import '../features/automation/agent_credential_store.dart';
import '../features/automation/agent_server.dart';
import '../features/automation/agent_settings.dart';
import '../features/discovery/bangumi_account.dart';
import '../features/discovery/discovery_store.dart';
import '../features/discovery/japanese_metadata_provider.dart';
import '../features/discovery/series_metadata.dart';
import '../features/discovery/wikipedia_publication_service.dart';
import '../features/sources/remote_preparation_controller.dart';
import '../features/accounts/cloud_accounts.dart';
import '../features/manjian_cloud/cloud_account.dart';
import '../features/sync/reading_progress_sync.dart';
import '../features/sync/notes_sync_data.dart';
import '../features/sync/personal_data_sync_data.dart';
import '../features/search/content_search_store.dart';
import '../features/sync/icloud_drive_sync.dart';
import '../features/sync/portable_library_archive.dart';
import '../features/sync/nutstore_sync.dart';
import '../features/notes/note_attachments.dart';
import '../features/upload/baidu_import_upload.dart';
import '../features/offline/download_queue.dart';
import '../features/offline/download_queue_store.dart';
import '../features/backup/library_backup.dart';
import '../features/companions/companion_service.dart';
import '../features/covers/cover_cache.dart';
import '../features/documents/local_document_factory.dart';
import '../features/documents/mobi_content_versions.dart';
import '../features/documents/document_capabilities.dart';
import '../features/documents/quark_reader_preview.dart';
import '../features/editorial/editorial_session.dart'
    show fillComicSourceMetadata;
import '../features/library/local_comic_import.dart';
import '../features/library/series_link_icons.dart';
import '../features/library/series_related_links_store.dart';
import '../features/settings/account_settings_status.dart';
import '../features/settings/local_storage_service.dart';
import '../features/settings/app_preferences.dart';
import '../features/reader/reader_preferences_store.dart';
import 'dart:ui' as ui;
import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:comicnotes_core/comicnotes_core.dart' show PublicationType;
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import '../features/sources/sources_controller.dart';
import 'dart:async';
import 'account_controller.dart';
import 'ipad_managed_imports.dart';
import 'library_startup.dart';
import 'startup_progress.dart';
import 'personal_data_stores.dart';
import '../platform/personal_baidu_configuration.dart';
import '../platform/ipad_original_files.dart';
import '../platform/keychain_credential_store.dart';
import '../platform/library_folder_locations.dart';
import '../platform/openlist_web_authorization.dart';
import '../features/privacy/privacy_space_controller.dart';
import '../features/privacy/private_library_store.dart';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter/services.dart';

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
    this.manjianAccount,
    required this.baiduImportUpload,
    required this.nutstoreSync,
    this.icloudDriveSync,
    this.libraryFolders,
    this.portableArchive,
    this.personalData,
    this.contentSearch,
    required this.privacy,
    required this.seriesRelatedLinks,
    required this.seriesLinkIcons,
    required this.agent,
    required this.agentSettings,
    required this.agentResourceLinks,
    required this.localStorage,
    required this.readingStatistics,
    required this.personalReviews,
    required this.appPreferences,
    required this.readerPreferences,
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
  final CloudAccount? manjianAccount;
  final BaiduImportUploadController baiduImportUpload;
  final NutstoreSyncController nutstoreSync;
  final ICloudDriveSyncController? icloudDriveSync;
  final LibraryFolderLocations? libraryFolders;
  final PortableLibraryArchive? portableArchive;
  final PersonalDataSyncData? personalData;
  final ContentSearchStore? contentSearch;
  final PrivacySpaceController privacy;
  final SeriesRelatedLinksStore seriesRelatedLinks;
  final SeriesLinkIcons seriesLinkIcons;
  final AgentLibraryService agent;
  final AgentSettings agentSettings;
  final Stream<Uri> agentResourceLinks;
  final LocalStorageService localStorage;
  final ReadingStatisticsStore readingStatistics;
  final PersonalReviewStore personalReviews;
  final AppPreferencesStore appPreferences;
  final ReaderPreferencesStore readerPreferences;
}

/// A pending restore replaces the entire directory. Preference stores and
/// cache budgets must only observe the directory that will actually be used.
Future<AppPreferencesStore> openStartupPreferences(
  Directory directory, {
  required bool applyPendingRestore,
  bool iPhone = false,
  ValueChanged<StartupProgress>? onProgress,
}) async {
  if (applyPendingRestore) {
    final backup = LibraryBackup(directory.path);
    if (onProgress != null && backup.hasPendingRestore) {
      onProgress(const StartupProgress(StartupStage.restoring));
    }
    await backup.applyPendingRestore();
  }
  return AppPreferencesStore(
    file: File(p.join(directory.path, 'app-preferences.json')),
    defaultLiquidGlass: iPhone,
  );
}

Future<AppDependencies> openAppDependencies({
  Directory? isolatedTestDirectory,
  bool enableICloudDriveSyncForTesting = false,
  bool iPhone = false,
  ValueChanged<OfflineRecoveryProgress>? onOfflineRecovery,
  ValueChanged<StartupProgress>? onProgress,
}) async {
  final cloudPreview = OpenListWebAuthorization.enabled;
  if (cloudPreview && quarkExperimentEnabled) {
    throw StateError('Choose one isolated preview.');
  }
  final directory =
      isolatedTestDirectory ??
      (quarkExperimentEnabled
          ? await _quarkExperimentDirectory()
          : cloudPreview && Platform.isMacOS
          ? await _cloudPreviewDirectory()
          : Platform.isWindows
          ? await _windowsLibraryDirectory()
          : await getApplicationSupportDirectory());
  final isolated =
      cloudPreview || quarkExperimentEnabled || isolatedTestDirectory != null;
  final appPreferences = await openStartupPreferences(
    directory,
    onProgress: onProgress,
    // The historical iPad cloud preview also supports explicit restores.
    applyPendingRestore:
        !isolated || (Platform.isIOS && isolatedTestDirectory == null),
    iPhone: iPhone,
  );
  AppLocale.current = appPreferences.value.language.resolve(
    WidgetsBinding.instance.platformDispatcher.locales.map(
      (locale) => locale.toLanguageTag(),
    ),
  );
  final webAuthorization = cloudPreview
      ? const OpenListWebAuthorization()
      : isolated
      ? null
      : await OpenListWebAuthorization.forMacInstall();
  final cacheActivities = {
    for (final kind in StorageCacheKind.values) kind: DiskCacheActivity(),
  };
  String cachePath(StorageCacheKind kind) =>
      p.join(directory.path, kind.directoryName);
  final cacheBudget = DiskCacheBudget(
    directory: directory,
    cacheDirectories: StorageCacheKind.values.map((kind) => kind.directoryName),
    maxBytes: appPreferences.value.automaticCacheLimitMiB * 1024 * 1024,
  );
  final localStorage = LocalStorageService(
    supportDirectory: directory,
    applicationBundle: _applicationBundle(),
    activities: cacheActivities,
    cacheBudget: cacheBudget,
    readCacheLimitMiB: () => appPreferences.value.automaticCacheLimitMiB,
    writeCacheLimitMiB: appPreferences.setAutomaticCacheLimitMiB,
  );
  final rangeActivity = cacheActivities[StorageCacheKind.remoteRanges]!;
  final persistentCache = PersistentRangeCache(
    Directory(cachePath(StorageCacheKind.remoteRanges)),
    maxBytes: 1024 * 1024 * 1024,
    maxEntries: 16384,
    maxPendingBytes: 24 * 1024 * 1024,
    acquire: rangeActivity.acquire,
    generation: () => rangeActivity.generation,
    budget: cacheBudget,
    onReadSummary: (sample) => debugPrint(
      'Remote range cache versioned=${sample.versioned} '
      'disk_hit_bytes=${sample.diskHitBytes} '
      'source_read_ranges=${sample.sourceReadRanges} '
      'source_read_bytes=${sample.sourceReadBytes}',
    ),
  );
  final privateLibrary = PrivateLibraryStore(
    file: File(p.join(directory.path, PrivateLibraryStore.fileName)),
  );
  final privacy = PrivacySpaceController(store: privateLibrary);
  final Database database;
  if (!isolated && Platform.isMacOS) {
    database = await openLibraryDatabase(directory, onProgress: onProgress);
  } else {
    onProgress?.call(const StartupProgress(StartupStage.openingLibrary));
    database = sqlite3.open(p.join(directory.path, 'comicnotes.sqlite'));
  }
  _configureDatabasePragmas(database);
  unawaited(cacheBudget.trim());
  final personalStores = PersonalDataStores.open(
    database,
    readingRecoveryFile: File(
      p.join(directory.path, 'reading-time-recovery.json'),
    ),
  );
  final catalog = personalStores.catalog;
  final readingStatistics = personalStores.readingStatistics;
  final personalReviews = personalStores.personalReviews;
  final personalData = personalStores.syncData;
  ContentSearchStore? contentSearch;
  try {
    contentSearch = ContentSearchStore.open(
      p.join(directory.path, 'content-search.sqlite'),
    );
  } catch (error) {
    // A disposable index must never prevent opening the user's library.
    debugPrint('Content search index unavailable: $error');
  }
  final annotationStore = SqliteAnnotationStore(
    database,
    isSeriesPublic: (id) =>
        !privateLibrary.unavailable &&
        !privateLibrary.hiddenSeriesIds.contains(id),
  );
  final documents = SqliteDocumentStore(database);
  final documentsDirectory = p.join(directory.path, 'documents');
  if (Platform.isIOS) {
    relocateIPadManagedImports(database, catalog, documentsDirectory);
  }
  final sources = SourceRegistry([
    if (Platform.isIOS || Platform.isMacOS)
      const IPadReferencedLocalSource()
    else
      const LocalStorageSource(),
  ]);
  PersonalBaiduConfiguration? personalConfiguration;
  AccountProblem? configurationProblem;
  onProgress?.call(const StartupProgress(StartupStage.loadingAccounts));
  try {
    if (!isolated && Platform.isMacOS) {
      personalConfiguration = await PersonalBaiduConfiguration.load();
    }
  } on AccountException catch (e) {
    configurationProblem = e.problem;
  }
  final accounts = AccountController(
    records: SqliteSourceAccountStore(database),
    credentials: const KeychainCredentialStore(),
    registry: sources,
    personalConfiguration: personalConfiguration,
    configurationProblem: configurationProblem,
    webAuthorization: webAuthorization,
    allowDevelopmentAuthorization: !isolated && Platform.isMacOS,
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
    enabled: !isolated && Platform.isMacOS,
    onLibraryMerged: baiduImportUpload.reconcile,
  );
  // A temporary library must never restore a real device session.
  final manjianAccount = isolated
      ? null
      : CloudAccount.configured(catalog: catalog, privacy: privateLibrary);
  final noteAttachments = NoteAttachments(
    p.join(directory.path, 'note-attachments'),
  );
  final discoveryStore = DiscoveryStore(
    database,
    onOrganizationChanged: catalog.organizationDidChange,
  );
  final seriesRelatedLinks = SeriesRelatedLinksStore(
    database,
    onChanged: catalog.organizationDidChange,
  );
  final libraryFolders = isolated
      ? null
      : Platform.isWindows
      ? LibraryFolderLocations(
          desktopPreferences: File(
            p.join(directory.path, 'library-folders.json'),
          ),
        )
      : Platform.isMacOS || Platform.isIOS
      ? LibraryFolderLocations()
      : null;
  if (libraryFolders != null) {
    onProgress?.call(const StartupProgress(StartupStage.restoringFolders));
    await libraryFolders.restore();
  }
  final portableArchive = libraryFolders == null
      ? null
      : PortableLibraryArchive(
          localDirectory: Directory(p.join(directory.path, 'portable-library')),
          catalog: catalog,
          notes: annotationStore,
          attachments: noteAttachments,
          links: seriesRelatedLinks,
          discovery: discoveryStore,
          folders: libraryFolders,
          privacy: privacy,
        );
  if (portableArchive != null) {
    libraryFolders!.addListener(() {
      if (!libraryFolders.busy) portableArchive.scheduleLocal();
    });
    portableArchive.scheduleLocal();
    privateLibrary.addListener(portableArchive.scheduleLocal);
  }
  final notesSync = NotesSyncData(
    store: annotationStore,
    attachments: noteAttachments,
  );
  ICloudDriveSyncController? icloudDriveSync;
  final nutstoreSync = NutstoreSyncController(
    settings: File(p.join(directory.path, 'nutstore-sync.json')),
    reviewPrivacy: privacy,
    notes: notesSync,
    canUseBackend: () => icloudDriveSync?.blocksNutstore != true,
    catalog: catalog,
    accounts: accounts.accounts.records,
    registry: sources,
    onLibraryMerged: baiduImportUpload.reconcile,
    onAccountsMerged: accounts.cloud.runtimeChanged,
    quarkAccountSyncEnabled: quarkEnabled,
  );
  if ((!isolated || enableICloudDriveSyncForTesting) &&
      (Platform.isMacOS || Platform.isIOS)) {
    icloudDriveSync = ICloudDriveSyncController(
      settings: File(
        p.join(directory.path, ICloudDriveSyncController.settingsFileName),
      ),
      notes: notesSync,
      catalog: catalog,
      accounts: accounts.accounts.records,
      registry: sources,
      nutstore: nutstoreSync,
      onLibraryMerged: baiduImportUpload.reconcile,
      onAccountsMerged: accounts.cloud.runtimeChanged,
      quarkAccountSyncEnabled: quarkEnabled,
      portableArchive: portableArchive,
    );
  }
  void scheduleSync({bool readingOnly = false}) {
    nutstoreSync.schedule();
    icloudDriveSync?.schedule();
    portableArchive?.scheduleLocal(readingOnly: readingOnly);
  }

  nutstoreSync.attachPersonalData(personalData);
  icloudDriveSync?.attachPersonalData(personalData);
  nutstoreSync.attachPrivateLibrary(privateLibrary);
  icloudDriveSync?.attachPrivateLibrary(privateLibrary);

  if (icloudDriveSync != null ||
      portableArchive != null ||
      manjianAccount != null) {
    annotationStore.onChanged = () {
      scheduleSync();
      manjianAccount?.localLibraryChanged();
    };
  }
  if (portableArchive != null) {
    catalog.chapterDirectoryChanges.listen(
      (_) => portableArchive.scheduleLocal(),
    );
  }
  annotationStore.onCatalogChanged = annotationStore.onChanged;
  catalog.onCatalogProgressChanged = () {
    nutstoreSync.schedule();
    icloudDriveSync?.schedule();
    manjianAccount?.localProgressChanged();
    manjianAccount?.localLibraryChanged();
  };
  final progressChanged = catalog.onLocalProgressChanged;
  final libraryChanged = catalog.onLocalLibraryChanged;
  catalog.onLocalProgressChanged = () {
    progressChanged?.call();
    scheduleSync(readingOnly: true);
    manjianAccount?.localProgressChanged();
  };
  catalog.onLocalLibraryChanged = () {
    libraryChanged?.call();
    manjianAccount?.localLibraryChanged();
    scheduleSync();
  };
  void protectLegacySync() => readingProgressSync.setNutstoreActive(
    nutstoreSync.wasConfigured || icloudDriveSync?.enabled == true,
  );
  nutstoreSync.addListener(protectLegacySync);
  icloudDriveSync?.addListener(protectLegacySync);
  var iCloudRevision = readingProgressSync.revision;
  readingProgressSync.addListener(() {
    if (iCloudRevision == readingProgressSync.revision) return;
    iCloudRevision = readingProgressSync.revision;
    scheduleSync();
  });
  accounts.addListener(scheduleSync);
  onProgress?.call(const StartupProgress(StartupStage.checkingSync));
  await nutstoreSync.restore();
  await icloudDriveSync?.restore();
  final accountActivity = Listenable.merge([accounts, accounts.cloud]);
  bool requiresReauthorization(SourceAccount row) =>
      row.provider == '115' &&
      row.enabled &&
      row.lifecycle == SourceLifecycle.repairRequired &&
      !sources.contains(row.id);
  const capabilities = DocumentCapabilities.all;
  final factory = LocalDocumentFactory(
    capabilities: capabilities,
    pdfCacheDirectory: cachePath(StorageCacheKind.remoteDocuments),
    localFingerprints: LocalFileFingerprintCache(
      Directory(p.join(directory.path, 'local-file-fingerprints')),
    ),
    remoteCacheActivity: cacheActivities[StorageCacheKind.remoteDocuments],
    cacheBudget: cacheBudget,
    mobiContentVersions: MobiContentVersions(
      Directory(p.join(directory.path, 'mobi-content-versions')),
    ),
  );
  final usage = ReplicaUsage();
  // Mobile app containers may use system aliases (including /data/user/0).
  // Resolve only the trusted root. OfflineFiles still rejects links inside it.
  final offlineRoot = Platform.isIOS || Platform.isAndroid
      ? await directory.resolveSymbolicLinks()
      : directory.path;
  final offline = OfflineCoordinator(
    store: SqliteOfflineStore(database),
    catalog: catalog,
    documents: documents,
    replicas: documents,
    registry: sources,
    files: OfflineFiles(
      p.join(offlineRoot, 'offline'),
      resolveLocation: libraryFolders?.resolveDownload,
    ),
    activeLocationId: () => libraryFolders?.activeDownloadId,
    accounts: accounts.accounts.records,
    usage: usage,
    validateImage: validatePageImage,
    inspector: factory,
    validateFormat: capabilities.requireSupported,
  );
  onProgress?.call(const StartupProgress(StartupStage.offline));
  await offline.recover(
    onProgress: onProgress == null
        ? onOfflineRecovery
        : (files) {
            onOfflineRecovery?.call(files);
            onProgress(StartupProgress(StartupStage.offline, offline: files));
          },
  );
  final opener = OpenDocumentUseCase(
    factory: factory,
    documents: documents,
    replicas: documents,
    pageMaps: catalog,
    sources: sources,
    usage: usage,
    offline: offline.store,
    offlineFiles: offline.files,
    persistentCache: persistentCache,
  );
  final companions = CompanionEnvironment(
    database: database,
    catalog: catalog,
    registry: sources,
    documents: documents,
    factory: factory,
  );
  CompanionEnvironment.attach(companions);
  final importer = AddRemotePublication(
    catalog: catalog,
    validateFirstPage: validatePageImage,
    inspector: factory,
    persistentCache: persistentCache,
    onPreparedCompanion: companions.restoreOnImport,
    onPreparedMetadata: (id, fingerprint, info) {
      fillComicSourceMetadata(catalog, id, fingerprint, info);
    },
  );
  late final RemotePreparationController preparations;
  final covers = CoverCache(
    directory: cachePath(StorageCacheKind.covers),
    cacheActivity: cacheActivities[StorageCacheKind.covers],
    cacheBudget: cacheBudget,
    openDocument: (id) => opener.execute(id, includeSidecar: false),
    prepareDocument: (id) => preparations.prepareForCover(id),
  );
  preparations = RemotePreparationController(
    capabilities: capabilities,
    usage: usage,
    catalog: catalog,
    registry: sources,
    importer: importer,
    openRaw: opener.execute,
    openRawCancellable: opener.execute,
    openReadyForReading: opener.openForReading,
    readMangaTagMetadata: opener.readMangaTagMetadata,
    openPreview: quarkEnabled
        ? (id, {cancellation, required readMobiByPage}) =>
              openLibraryQuarkPreview(
                opener,
                id,
                cancellation: cancellation,
                readMobiByPage: readMobiByPage,
              )
        : null,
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
    sourceNeedsReauthorization: (id) => accounts.accounts.records.all().any(
      (row) => row.id == id && requiresReauthorization(row),
    ),
  )..recover();
  final bangumiAccount = BangumiAccount(
    credentials: const KeychainCredentialStore(),
  );
  final discovery = ComicDiscovery(
    store: discoveryStore,
    registry: sources,
    catalog: catalog,
    importer: importer,
    bangumiAccount: bangumiAccount,
    wikipedia: WikipediaPublicationService(
      database,
      onOrganizationChanged: catalog.organizationDidChange,
    ),
    metadata: LocaleAwareMetadataProvider(
      bangumi: BangumiMetadataProvider(
        discoveryStore,
        p.join(directory.path, 'metadata-covers'),
      ),
      japanese: JapaneseWikipediaMetadataProvider(
        discoveryStore,
        p.join(directory.path, 'metadata-covers'),
      ),
    ),
    onRegistered: preparations.schedule,
    isReading: () => preparations.isReading,
  );
  if (!isolated) {
    catalog.onNewSeriesImported = (series) {
      // A standalone artbook or reference collection has its own metadata.
      if (catalog
          .summariesForSeries(series.id)
          .any(
            (entry) =>
                localImportTypeUsesNumber(entry.publication.type) ||
                entry.publication.type == PublicationType.special,
          )) {
        unawaited(discovery.matchOnFirstImport(series));
      }
    };
  }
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
            row.displayName.trim().isEmpty ? tr('百度网盘') : row.displayName,
            BaiduLocator.directory('/'),
            accounts.restoring
                ? tr('正在恢复来源')
                : accounts.rows.firstWhere((r) => r.id == row.id.value).status,
            providerId: row.provider,
            accountId: row.accountId,
            authProfileId: row.authProfileId,
            providerLabel: tr('百度网盘'),
            accountName: savedCloudAccountName(row),
            disconnected: row.lifecycle == SourceLifecycle.disconnected,
            connectionNeedsAttention:
                accounts.connectionProblemFor(row.id) != null,
          )
        else if (CloudSourceKind.of(row.provider) case final kind?
            when kind.available)
          BrowseSourceInfo(
            row.id,
            row.displayName.trim().isEmpty
                ? (kind == CloudSourceKind.quark ? tr('夸克网盘') : kind.label)
                : row.displayName,
            kind.root,
            accounts.restoring ? tr('正在恢复来源') : accounts.cloud.rowStatus(row),
            providerId: row.provider,
            accountId: row.accountId,
            authProfileId: row.authProfileId,
            providerLabel: kind == CloudSourceKind.quark
                ? tr('夸克网盘')
                : kind.label,
            accountName: savedCloudAccountName(row),
            disconnected: row.lifecycle == SourceLifecycle.disconnected,
            requiresReauthorization: requiresReauthorization(row),
            connectionNeedsAttention:
                accounts.connectionProblemFor(row.id) != null ||
                (isLocalQuarkSource(row) &&
                    row.quarkPinVerifier == quarkLegacyPinVerifier &&
                    row.quarkLoginKey == null),
          ),
    ],
  );
  unawaited(accounts.restore());
  if (!isolated) unawaited(bangumiAccount.restore());
  unawaited(readingProgressSync.restore());
  unawaited(manjianAccount?.restore());
  final agentLinks = StreamController<Uri>.broadcast();
  final readerPreferences = ReaderPreferencesStore(
    file: File(p.join(directory.path, 'reader-preferences.json')),
    database: database,
    defaultSplitWide: iPhone,
  );
  if (manjianAccount != null) {
    for (final source in <Listenable>[
      readingStatistics,
      personalReviews,
      appPreferences,
      readerPreferences,
    ]) {
      source.addListener(manjianAccount.localLibraryChanged);
    }
    readerPreferences.epub.addListener(manjianAccount.localLibraryChanged);
    accounts.addListener(manjianAccount.localLibraryChanged);
    catalog.chapterDirectoryChanges.listen(
      (_) => manjianAccount.localLibraryChanged(),
    );
    manjianAccount.library = CloudLibrary(
      accounts: accounts.accounts.records,
      registry: sources,
      refreshSources: accounts.cloud.runtimeChanged,
      catalog: catalog,
      privacy: privateLibrary,
      notes: notesSync,
      personal: personalData,
      reader: readerPreferences,
      app: appPreferences,
      covers: OrganizationCoverAssets(directory),
      webPath: p.join(directory.path, 'web-comics.sqlite'),
    );
  }
  Future<void> dispatchAgentLink(Uri uri) async {
    if (!agentLinks.hasListener) {
      throw const AgentToolException(
        'ui_not_ready',
        'Wait for the Manjian library window to open, then retry.',
        statusCode: 503,
      );
    }
    if (Platform.isMacOS || Platform.isWindows) {
      await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<void>('showLibraryWindow');
    }
    agentLinks.add(uri);
  }

  final agent = AgentLibraryService(
    privacy: privacy,
    personalReviews: personalReviews,
    readingStatistics: readingStatistics,
    catalog: catalog,
    annotations: annotationStore,
    database: database,
    registry: sources,
    accounts: accounts.accounts.records,
    importer: importer,
    preparations: preparations,
    downloadQueue: downloadQueue,
    links: seriesRelatedLinks,
    syncConfigured: () => nutstoreSync.wasConfigured,
    lastSyncSnapshotAt: () => nutstoreSync.lastPublishedSnapshotAt,
    nutstoreSync: nutstoreSync,
    browseSources: () => browsing.sources,
    appPreferences: appPreferences,
    readerPreferences: readerPreferences,
    localStorage: localStorage,
    fileWorkflows: AgentFileWorkflows(
      inbox: Directory(p.join(directory.path, 'agent-inbox')),
      output: Directory(
        p.join(
          directory.parent.path,
          '${p.basename(directory.path)} Agent Exports',
        ),
      ),
      attachments: noteAttachments,
      libraryBackup: LibraryBackup(
        directory.path,
        beforeCreate: readerPreferences.flush,
      ),
      localImporter: () => LocalComicImporter(
        catalog: catalog,
        directory: documentsDirectory,
        capabilities: capabilities,
        covers: covers,
      ),
    ),
    onAnnotationsChanged: () => agentLinks.add(
      Uri(scheme: 'manjian-agent', host: 'annotations-changed'),
    ),
    openResource: dispatchAgentLink,
    openWorkflow: (workflow, documentId) => dispatchAgentLink(
      Uri(
        scheme: 'manjian-agent',
        host: 'workflow',
        path: '/${workflow.name}',
        queryParameters: documentId == null
            ? null
            : {'document': documentId.value},
      ),
    ),
  );
  const credentials = KeychainCredentialStore();
  final agentKey =
      'comicnotes/agent/v1/${sha256.convert(utf8.encode(directory.path))}';
  final agentCredentials = AgentCredentialStore(
    reference: File(
      p.join(directory.path, AgentCredentialStore.referenceFileName),
    ),
    legacyKey: agentKey,
    readSecret: credentials.readSecret,
    writeSecret: credentials.writeSecret,
  );
  final agentSettings = AgentSettings(
    handle: agent.call,
    flag: File(p.join(directory.path, 'agent-enabled')),
    readToken: agentCredentials.readToken,
    saveToken: agentCredentials.saveToken,
  );
  unawaited(agentSettings.restore());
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
    manjianAccount: manjianAccount,
    baiduImportUpload: baiduImportUpload,
    nutstoreSync: nutstoreSync,
    icloudDriveSync: icloudDriveSync,
    libraryFolders: libraryFolders,
    portableArchive: portableArchive,
    personalData: personalData,
    contentSearch: contentSearch,
    privacy: privacy,
    seriesRelatedLinks: seriesRelatedLinks,
    seriesLinkIcons: SeriesLinkIcons(
      Directory(cachePath(StorageCacheKind.linkIcons)),
      cacheActivity: cacheActivities[StorageCacheKind.linkIcons],
      cacheBudget: cacheBudget,
    ),
    agent: agent,
    agentSettings: agentSettings,
    agentResourceLinks: agentLinks.stream,
    localStorage: localStorage,
    readingStatistics: readingStatistics,
    personalReviews: personalReviews,
    appPreferences: appPreferences,
    readerPreferences: readerPreferences,
  );
}

Future<Directory> _windowsLibraryDirectory() async {
  final local = Platform.environment['LOCALAPPDATA'];
  if (local == null || !p.isAbsolute(local)) {
    throw StateError('Windows Local AppData directory is unavailable.');
  }
  // Comic originals and large caches must stay off roaming profiles.
  return Directory(p.join(local, 'Manjian', 'Library')).create(recursive: true);
}

Future<Directory> _quarkExperimentDirectory() async {
  final workspace = Platform.environment['MANJIAN_QUARK_WORKSPACE'];
  if (!Platform.isMacOS ||
      Platform.environment['MANJIAN_QUARK_EXPERIMENT'] != '1' ||
      workspace == null ||
      !p.isAbsolute(workspace) ||
      !p.basename(workspace).startsWith('manjian-quark.') ||
      await FileSystemEntity.type(workspace, followLinks: false) !=
          FileSystemEntityType.directory) {
    throw StateError('Start the Quark experiment with quark-preview.');
  }
  final directory = Directory(
    await Directory(workspace).resolveSymbolicLinks(),
  );
  final sandbox = directory.parent;
  if (directory.path != workspace ||
      p.basename(sandbox.path) != 'tmp' ||
      p.basename(sandbox.parent.path) != 'Data' ||
      p.basename(sandbox.parent.parent.path) !=
          'com.example.comicnotes.quark-experiment' ||
      p.basename(sandbox.parent.parent.parent.path) != 'Containers') {
    throw StateError('Invalid Quark experiment workspace.');
  }
  return directory;
}

Future<Directory> _cloudPreviewDirectory() async {
  final storage = await const MethodChannel(
    'comicnotes/platform',
  ).invokeMapMethod<String, String>('cloudAuthPreviewStorage');
  const container =
      '/Containers/com.example.comicnotes.cloud-auth-preview/Data';
  if (storage?['acceptanceWorkspace'] case final workspace?) {
    if (p.isAbsolute(workspace) &&
        p.basename(workspace).startsWith('manjian-cloud.') &&
        p.dirname(workspace).endsWith('$container/tmp') &&
        await FileSystemEntity.type(workspace, followLinks: false) ==
            FileSystemEntityType.directory &&
        await Directory(workspace).resolveSymbolicLinks() == workspace) {
      return Directory(workspace);
    }
  } else if (storage?['applicationSupport'] case final path?) {
    if (p.isAbsolute(path) &&
        path.endsWith('$container/Library/Application Support') &&
        await Directory(path).resolveSymbolicLinks() == path) {
      final library = Directory(p.join(path, 'ManjianCloudPreview'));
      final type = await FileSystemEntity.type(
        library.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) return library.create();
      if (type == FileSystemEntityType.directory) return library;
    }
  }
  throw StateError('Invalid cloud authorization preview storage.');
}

Directory? _applicationBundle() {
  if (!Platform.isMacOS) return null;
  final executableDirectory = File(Platform.resolvedExecutable).parent;
  final contents = executableDirectory.parent;
  final bundle = contents.parent;
  return p.basename(executableDirectory.path) == 'MacOS' &&
          p.basename(contents.path) == 'Contents' &&
          p.extension(bundle.path) == '.app'
      ? bundle
      : null;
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

void _configureDatabasePragmas(Database database) {
  database
    ..execute('PRAGMA busy_timeout = 5000')
    ..execute('PRAGMA temp_store = MEMORY');
  try {
    database
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('PRAGMA synchronous = NORMAL');
  } catch (_) {
    // In-memory or read-only databases may reject WAL mode; ignore gracefully.
  }
}
