import '../../app/local_error_log.dart';
import 'library_window_toolbar.dart';
import 'library_macos_chrome.dart';
import 'volume_card_actions.dart';
import '../../platform/ipad_original_files.dart';
import '../../platform/local_file_access.dart';
import '../folders/folder_settings.dart';
import '../folders/folder_settings_editor.dart';
import '../remarks/library_remark_card.dart';
import '../settings/file_associations.dart';
import 'local_comic_import.dart';
import 'ipad_computer_import_dialog.dart';
import '../documents/document_capabilities.dart';
import 'local_import_dialog.dart';
import 'shelf_management.dart';
import 'shelf_add_screen.dart';
import 'shelf_filter.dart';
import 'author_filter.dart';
import 'publication_status.dart';
import 'publication_editor.dart';
import 'publication_names.dart';
import '../editorial/editorial_entry.dart';
import '../editorial/editorial_quick_access.dart';
import '../translation/vocabulary_dialog.dart';
import '../catalogs/online_catalog_service.dart';
import '../catalogs/online_catalog_screen.dart';
import '../catalogs/online_catalog_dialogs.dart';
import '../covers/cover_crop.dart';
import '../covers/cover_crop_dialog.dart';
import '../covers/batch_cover_crop_dialog.dart';
import 'single_book_view.dart';
import 'library_card_hover.dart';
import 'library_book_menu.dart';
import 'library_context_menu.dart';
import 'library_resource_link.dart';
import 'library_resource_link_menu.dart';
import 'library_file_locations.dart';
import 'remote_file_relocation.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'document_edition_editor.dart';
import 'directory_edition_backfill.dart';
import 'edition_tags.dart';
import 'batch_document_edition_editor.dart';
import 'batch_publication_title_editor.dart';
import '../discovery/comic_discovery.dart';
import '../discovery/bangumi_account.dart';
import '../discovery/bangumi_account_dialog.dart';
import '../discovery/series_metadata_panel.dart'
    show
        BangumiSubjectLink,
        SeriesCredits,
        SeriesMetadataAction,
        SeriesMetadataPanel;
import '../discovery/wikipedia_publication_panel.dart';
import 'series_related_links_bar.dart';
import 'series_detail_header.dart';
import 'series_cinematic_hero.dart';
import 'series_volume_rail.dart';
import 'series_chapter_loader.dart';
import 'series_chapter_panel.dart';
import 'series_resource_overview.dart';
import 'series_resource_overview_panel.dart';
import 'series_volume_actions.dart';
import 'series_volume_count.dart';
import 'series_volume_groups.dart';
import 'series_volume_editions.dart';
import 'series_volume_selection.dart';
import 'shelf_grid.dart';
import 'series_cover.dart';
import 'series_cover_picker.dart';
import 'series_background_picker.dart';
import 'series_background_store.dart';
import 'resizable_sidebar.dart';
import 'library_sidebar.dart';
import 'genre_tags_page.dart';
import 'library_storage.dart';
import 'library_column_settings_dialog.dart';
import 'library_columns.dart';
import 'library_table.dart';
import 'library_table_filters.dart';
import 'library_home.dart';
import 'media_library_screen.dart';
import 'media_library_snapshot.dart';
import 'media_library_view_state.dart';
import 'local_import_removal.dart';
import '../settings/app_preferences.dart';
import '../settings/app_shortcuts.dart';
import '../settings/account_settings_status.dart';
import '../settings/settings_category.dart';
import '../settings/settings_page.dart';
import '../settings/native_settings.dart';
import '../kindle/kindle_mail.dart';
import '../kindle/kindle_panel.dart';
import '../settings/settings_status.dart';
import '../settings/sync_settings_status.dart';
import '../settings/local_storage_panel.dart';
import '../settings/local_storage_service.dart';
import '../automation/agent_settings.dart';
import '../automation/agent_library_service.dart' show AgentWorkflow;
import '../automation/agent_settings_panel.dart';
import '../sync/reading_progress_sync.dart';
import '../sync/reading_progress_sync_panel.dart';
import '../sync/icloud_drive_sync.dart';
import '../sync/portable_library_archive.dart';
import '../../platform/library_folder_locations.dart';
import '../settings/library_folders_panel.dart';
import '../sync/icloud_drive_sync_panel.dart';
import '../sync/nutstore_sync.dart';
import '../sync/nutstore_sync_panel.dart';
import '../upload/baidu_import_upload.dart';
import '../upload/baidu_import_upload_panel.dart';
import '../search/global_search_page.dart';
import '../notes/note_attachments.dart';
import '../sources/remote_preparation_controller.dart';
import '../sources/source_errors.dart';
import 'series_editor.dart';
import 'package:flutter/services.dart';
import 'import_title.dart';
import 'book_metadata.dart';
import 'volume_display_name.dart';
import 'dart:io';
import 'dart:math' as math;
import 'dart:async';
import '../covers/cover_cache.dart';
import '../covers/comic_cover.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../offline/offline_actions.dart';
import '../offline/download_queue.dart';
import '../offline/download_queue_panel.dart';
import '../offline/download_queue_ui.dart';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import '../reader/reader_launcher.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart'
    show ReaderOpeningIndicator;
import '../reading_stats/reading_statistics_store.dart';
import '../reading_stats/reading_statistics_page.dart';
import '../reviews/personal_review.dart';
import '../reviews/personal_review_store.dart';
import '../reviews/personal_review_card.dart';
import '../reviews/bangumi_personal_review.dart';
import '../notes/notes_gallery.dart';
import '../notes/saved_note_views.dart';
import '../notes/note_publication_store.dart';
import '../notes/note_source_link.dart';
import '../notes/note_source_links.dart';
import '../backup/backup_sheet.dart';
import '../backup/library_backup.dart';
import '../reader/reader_preferences_store.dart';
import '../sources/sources_controller.dart';
import '../sources/sources_screen.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform, kIsWeb;
import 'package:path/path.dart' as p;

class LibraryScreen extends StatefulWidget {
  LibraryScreen({
    super.key,
    required this.catalog,
    AnnotationStore? annotationStore,
    this.documentsDirectory,
    this.localStorage,
    this.selectCbzPath,
    this.importCbz,
    required this.openDocument,
    this.openVolumeDocument,
    this.chapterOpener,
    this.sources,
    this.offline,
    this.downloadQueue,
    this.preparations,
    this.onAccounts,
    this.onSettingsAccounts,
    this.onReconnectSource,
    this.appPreferences,
    this.readerPreferences,
    this.readingStatistics,
    this.personalReviews,
    this.readingProgressSync,
    this.baiduImportUpload,
    this.nutstoreSync,
    this.icloudDriveSync,
    this.libraryFolders,
    this.portableArchive,
    this.agentSettings,
    this.agentResourceLinks,
    this.buildSeriesRelatedLinks,
  }) : annotationStore = annotationStore ?? MemoryAnnotationStore();

  final VoidCallback? onAccounts;
  final Future<void> Function()? onSettingsAccounts;
  final Future<void> Function(SourceId)? onReconnectSource;
  final AppPreferencesStore? appPreferences;
  final ReaderPreferencesStore? readerPreferences;
  final ReadingStatisticsStore? readingStatistics;
  final PersonalReviewStore? personalReviews;
  final ReadingProgressSyncController? readingProgressSync;
  final BaiduImportUploadController? baiduImportUpload;
  final NutstoreSyncController? nutstoreSync;
  final ICloudDriveSyncController? icloudDriveSync;
  final LibraryFolderLocations? libraryFolders;
  final PortableLibraryArchive? portableArchive;
  final AgentSettings? agentSettings;
  final Stream<Uri>? agentResourceLinks;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String? documentsDirectory;
  final LocalStorageService? localStorage;
  final Future<String?> Function()? selectCbzPath;
  final Future<ImportedComicDocument> Function(String, String, DocumentId)?
  importCbz;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final Future<ComicDocument> Function(DocumentId, CancellationToken)?
  openVolumeDocument;
  final OpenDocumentUseCase Function()? chapterOpener;
  final SourcesController? sources;
  final OfflineCoordinator? offline;
  final DownloadQueue? downloadQueue;
  final RemotePreparationController? preparations;
  final SeriesRelatedLinksBuilder? buildSeriesRelatedLinks;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final LibraryCatalog _catalog = widget.catalog;
  late final _readingStatistics =
      widget.readingStatistics ?? ReadingStatisticsStore();
  late final _personalReviews =
      widget.personalReviews ?? PersonalReviewStore(null);
  late final _notePublications = widget.documentsDirectory == null
      ? null
      : NotePublicationStore(p.dirname(widget.documentsDirectory!));
  late final _savedNoteViews = SavedNoteViews(
    file: widget.documentsDirectory == null
        ? null
        : File(
            p.join(
              p.dirname(widget.documentsDirectory!),
              SavedNoteViews.fileName,
            ),
          ),
  );
  late final _readerPreferences =
      widget.readerPreferences ??
      ReaderPreferencesStore(
        file: widget.documentsDirectory == null
            ? null
            : File(
                p.join(
                  p.dirname(widget.documentsDirectory!),
                  'reader-preferences.json',
                ),
              ),
      );
  late final _appPreferences =
      widget.appPreferences ??
      AppPreferencesStore(
        file: widget.documentsDirectory == null
            ? null
            : File(
                p.join(
                  p.dirname(widget.documentsDirectory!),
                  'app-preferences.json',
                ),
              ),
      );
  final _globalSearch = GlobalSearchController();
  final _genreSearch = TextEditingController();
  BangumiAccount? get _bangumi => widget.sources?.discovery?.bangumiAccount;
  late final _settingsStatusChanges = Listenable.merge([
    widget.sources,
    _bangumi,
    widget.nutstoreSync,
    widget.icloudDriveSync,
  ]);

  Map<String, List<SettingsStatus>> _readSettingsStatuses() => {
    if (widget.sources != null)
      'accounts': cloudAccountSettingsStatuses(widget.sources),
    if (_bangumi case final model?) 'bangumi': [bangumiSettingsStatus(model)],
    if (widget.nutstoreSync case final model?)
      'nutstoreSync': [nutstoreSettingsStatus(model)],
    if (widget.icloudDriveSync case final model?)
      'icloudDriveSync': [iCloudDriveSyncSettingsStatus(model)],
  };

  void _openBangumi() {
    final account = _bangumi;
    if (account != null) showBangumiAccountDialog(context, account);
  }

  Future<void> Function()? _openICloudDriveSync({bool parentSettings = false}) {
    final model = widget.icloudDriveSync;
    return model == null
        ? null
        : () => _manageRemoteFolders(
            () => showICloudDriveSyncPanel(
              context,
              model,
              parentSettings: parentSettings,
            ),
            parentSettings: parentSettings,
          );
  }

  VoidCallback? get _openReadingSync {
    final model = widget.readingProgressSync;
    if (model == null || !model.supported) return null;
    return () => showReadingProgressSyncPanel(context, model);
  }

  Future<void> Function()? _openBaiduUpload({bool parentSettings = false}) {
    final model = widget.baiduImportUpload;
    final sources = widget.sources;
    if (model == null || sources == null) return null;
    return () => _manageRemoteFolders(
      () => showBaiduImportUploadPanel(
        context,
        model,
        sources: sources,
        parentSettings: parentSettings,
      ),
      parentSettings: parentSettings,
    );
  }

  Future<void> Function()? _openNutstoreSync({bool parentSettings = false}) {
    final model = widget.nutstoreSync;
    final sources = widget.sources;
    if (model == null || sources == null) return null;
    return () => _manageRemoteFolders(
      () => showNutstoreSyncPanel(
        context,
        model,
        sources: sources,
        parentSettings: parentSettings,
      ),
      parentSettings: parentSettings,
    );
  }

  VoidCallback? get _syncNutstoreNow {
    final model = widget.nutstoreSync;
    if (model == null || model.target == null || model.busy) return null;
    return () {
      if (model.target != null && !model.busy) unawaited(model.syncNow());
    };
  }

  Future<void> Function()? _openAgentSettings({bool parentSettings = false}) {
    final settings = widget.agentSettings;
    return settings == null
        ? null
        : () => showAgentSettings(
            context,
            settings,
            parentSettings: parentSettings,
          );
  }

  Future<void> Function()? _openLocalStorage({bool parentSettings = false}) {
    final storage = widget.localStorage;
    return storage == null
        ? null
        : () => showLocalStoragePanel(
            context,
            storage,
            parentSettings: parentSettings,
          );
  }

  Future<void> Function()? _openLibraryFolders({bool parentSettings = false}) {
    final folders = widget.libraryFolders;
    final archive = widget.portableArchive;
    if (folders == null || archive == null) return null;
    return () => _manageRemoteFolders(
      () => showLibraryFoldersPanel(
        context,
        folders,
        archive,
        parentSettings: parentSettings,
        iCloudFolder: widget.icloudDriveSync?.enabled == true
            ? widget.icloudDriveSync?.folderName
            : null,
        downloadLocationChanged: () async {
          if (widget.downloadQueue?.running == true) return;
          try {
            await widget.offline?.recover();
          } on OfflineException catch (error) {
            if (error.code != 'busy' && mounted) {
              _showMessage('暂时无法重新检查已有下载。');
            }
          }
          if (mounted) setState(() {});
        },
      ),
      parentSettings: parentSettings,
    );
  }

  bool _managingRemoteFolders = false;

  Future<void> _manageRemoteFolders(
    Future<void> Function() show, {
    bool parentSettings = false,
  }) async {
    if (_managingRemoteFolders) return;
    _managingRemoteFolders = true;
    try {
      await show();
    } catch (_) {
      if (parentSettings) rethrow;
      if (mounted) _showMessage('无法打开目录设置，请稍后重试。');
    } finally {
      _managingRemoteFolders = false;
    }
  }

  NativeSettingsController? _nativeSettings;
  NativeSettingsController get _settingsWindow =>
      _nativeSettings ??= NativeSettingsController(
        appPreferences: _appPreferences,
        readerPreferences: _readerPreferences,
        readStatuses: _readSettingsStatuses,
        statusChanges: _settingsStatusChanges,
        onAccounts:
            widget.onSettingsAccounts ??
            (widget.onAccounts == null
                ? null
                : () async => widget.onAccounts!()),
        onBangumi: _bangumi == null
            ? null
            : () => showBangumiAccountDialog(
                context,
                _bangumi!,
                parentSettings: true,
              ),
        onKindle: _kindleAvailable
            ? () => showKindleSettings(_kindleMail, parentSettings: true)
            : null,
        onICloudDriveSync: _openICloudDriveSync(parentSettings: true),
        onBaiduUpload: _openBaiduUpload(parentSettings: true),
        onNutstoreSync: _openNutstoreSync(parentSettings: true),
        onNutstoreSyncNow: _syncNutstoreNow,
        onAgentSettings: _openAgentSettings(parentSettings: true),
        onLocalStorage: _openLocalStorage(parentSettings: true),
        onLibraryFolders: _openLibraryFolders(parentSettings: true),
        onFileAssociations: _useNativeSettings
            ? () => showFileAssociations(context, parentSettings: true)
            : null,
        onBackup: widget.documentsDirectory == null
            ? null
            : () => showBackupPanel(
                context,
                LibraryBackup(p.dirname(widget.documentsDirectory!)),
                _downloadBusy,
                parentSettings: true,
              ),
        onNotes: () async {
          if (await _returnToLibrary('笔记') && mounted) {
            await _selectSection('笔记');
          }
        },
      );
  bool get _useNativeSettings =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  String _filter = '主页';
  SettingsCategory _initialSettingsCategory = SettingsCategory.general;
  LibraryReadingFilter _readingFilter = LibraryReadingFilter.all;
  LibraryPublicationFilter _publicationFilter = LibraryPublicationFilter.all;
  LibraryAuthorFilter _authorFilter = const LibraryAuthorFilter.all();
  final _notesKey = GlobalKey<NotesGalleryState>();
  String? _openingTitle;
  CancellationController? _openingRequest;
  bool get _opening => _openingTitle != null;
  final _seriesTable = GlobalKey<LibraryTableState<SeriesSummary>>();
  final _singleBookTable = GlobalKey<LibraryTableState<LibraryEntry>>();
  List<LibraryTableFilter> _tableFilters = const [];
  bool _listView = false;
  bool _singleBooks = false;
  Set<Object>? _batchSelection;
  CancellationController? _directoryEditionRequest;
  String _beforeSearch = '主页';
  _LibrarySort _sort = _LibrarySort.recentRead;
  int _listSortRevision = 0;
  _VolumeSort _volumeSort = _VolumeSort.numberAscending;
  final _seriesEditionFilters = <SeriesId, SeriesEditionFilter>{};
  final _volumeGroupAnchors =
      <
        (
          SeriesId,
          _VolumeSort,
          String?,
          LibraryReadingFilter?,
          SeriesEditionFilter,
        ),
        DocumentId
      >{};
  double get _coverWidth => _appPreferences.value.libraryCoverWidth;
  int _navigation = 0;
  bool _startupRestorePending = false;
  int? _startupRestoreNavigation;
  int _readingSyncRevision = 0;
  int _uploadBindingRevision = 0;
  int _nutstoreLibraryRevision = 0;
  int _nutstoreNotesRevision = 0;
  int _iCloudLibraryRevision = 0;
  int _iCloudNotesRevision = 0;
  int _agentNotesRevision = 0;
  MediaLibrarySnapshot? _mediaSnapshot;
  final _mediaViewState = MediaLibraryViewState();
  BangumiAccount? _mediaPersonalAccount;
  int _mediaPersonalRevision = 0;
  late final _mediaMetadataFor = _readMediaMetadata;
  late final _mediaPersonalRatingFor = _readMediaPersonalRating;
  late final _mediaPersonalTagsFor = _readMediaPersonalTags;

  Map<String, dynamic>? _readMediaMetadata(String id) =>
      _mediaSnapshot?.metadataFor(id);

  num? _readMediaPersonalRating(int id) =>
      _bangumi?.cachedCollection(id)?.rating;

  List<String>? _readMediaPersonalTags(int id) =>
      _bangumi?.cachedCollection(id)?.tags;

  MediaLibrarySnapshotData _readMediaSnapshot() {
    final store = widget.sources?.discovery?.store;
    if (_mediaSnapshot == null ||
        !identical(_mediaSnapshot!.catalog, _catalog) ||
        !identical(_mediaSnapshot!.metadataStore, store)) {
      _releaseMediaSnapshot();
      _mediaSnapshot = MediaLibrarySnapshot(
        catalog: _catalog,
        metadataStore: store,
        onChanged: _refreshMediaSnapshot,
      );
      _mediaPersonalAccount = _bangumi;
      _mediaPersonalAccount?.addListener(_refreshMediaPersonal);
      _mediaPersonalRevision++;
    }
    return _mediaSnapshot!.read();
  }

  void _releaseMediaSnapshot() {
    _mediaPersonalAccount?.removeListener(_refreshMediaPersonal);
    _mediaPersonalAccount = null;
    _mediaSnapshot?.dispose();
    _mediaSnapshot = null;
  }

  bool get _mediaVisible =>
      _filter == '媒体库' && ModalRoute.of(context)?.isCurrent != false;

  void _refreshMediaSnapshot() {
    if (mounted && _mediaVisible) setState(() {});
  }

  void _refreshMediaPersonal() {
    if (!mounted || _mediaPersonalAccount?.busy == true) return;
    _mediaPersonalRevision++;
    if (_mediaVisible) setState(() {});
  }

  final _storageRevision = ValueNotifier(0);
  StreamSubscription<void>? _offlineChanges;
  StreamSubscription<void>? _librarySourceChanges;
  StreamSubscription<void>? _organizationChanges;
  SourceRegistry? get _librarySourceRegistry =>
      widget.sources?.registry ?? widget.offline?.registry;
  String? _offlineActivity;
  late final LocalImportRemoval? _localRemoval =
      widget.offline == null || widget.documentsDirectory == null
      ? null
      : LocalImportRemoval(
          replicas: widget.offline!.replicas,
          usage: widget.offline!.usage,
          offline: widget.offline!.store,
          documentsDirectory: widget.documentsDirectory!,
        );
  late final CoverCache? _covers =
      widget.preparations?.covers ??
      (widget.documentsDirectory == null
          ? null
          : CoverCache(
              directory: p.join(
                p.dirname(widget.documentsDirectory!),
                'covers',
              ),
              openDocument: widget.openDocument,
            ));
  late final _bookMetadata = BookMetadataLoader(
    openDocument: (id) => widget.openDocument(id),
    localSourceVersion: (id) async {
      final entry = _catalog.browseDocument(id);
      final replica = entry?.replica;
      if (entry == null ||
          replica == null ||
          (replica.kind != DocumentReplicaKind.local &&
              replica.kind != DocumentReplicaKind.managedLocal)) {
        return null;
      }
      return chapterSourceVersionForReplica(
        const LocalStorageSource(),
        replica.locator,
        format: entry.document.format,
        origins: entry.originLocations,
      );
    },
  );

  Map<AppShortcut, String>? _publishedMenuShortcuts;

  void _publishMenuShortcuts() {
    if (!_useNativeSettings) return;
    final shortcuts = _appPreferences.value.shortcuts;
    if (identical(_publishedMenuShortcuts, shortcuts)) return;
    _publishedMenuShortcuts = shortcuts;
    unawaited(
      _menu
          .invokeMethod<void>(
            'updateShortcuts',
            AppShortcut.nativeMenu(shortcuts),
          )
          .catchError((Object _) {}),
    );
  }

  static const _menu = MethodChannel('comicnotes/menu');
  final _localFiles = LocalFileAccess();
  bool _importingLocal = false;
  late final _sourceLinks = NoteSourceLinks(onOpen: _openSourceUrl);
  StreamSubscription<Uri>? _agentLinks;
  int _sourceRequest = 0;
  ({Uri uri, int request, int navigation})? _activeSource;
  Future<bool>? _sourceDeparture;
  Future<bool> Function()? _closeReaderForSource;
  Route<({LibraryEntry entry, int? pageIndex})>? _seriesRoute;
  @override
  void initState() {
    super.initState();
    _appPreferences.addListener(_refreshDisplayPreferences);
    _appPreferences.addListener(_publishMenuShortcuts);
    _filter = switch (_appPreferences.value.startupPage) {
      AppStartupPage.home => '主页',
      AppStartupPage.library || AppStartupPage.lastRead => '全部',
      AppStartupPage.search => '搜索',
      AppStartupPage.notes => '笔记',
    };
    _startupRestorePending =
        _appPreferences.value.startupPage == AppStartupPage.lastRead;
    widget.preparations?.addListener(_refreshPreparation);
    widget.sources?.discovery?.addListener(_refreshPreparation);
    _readingSyncRevision = widget.readingProgressSync?.revision ?? 0;
    widget.readingProgressSync?.addListener(_readingProgressSynced);
    _uploadBindingRevision = widget.baiduImportUpload?.bindingRevision ?? 0;
    widget.baiduImportUpload?.addListener(_baiduBindingsChanged);
    _nutstoreLibraryRevision = widget.nutstoreSync?.libraryRevision ?? 0;
    _nutstoreNotesRevision = widget.nutstoreSync?.notesRevision ?? 0;
    widget.nutstoreSync?.addListener(_nutstoreDataChanged);
    _iCloudLibraryRevision = widget.icloudDriveSync?.libraryRevision ?? 0;
    _iCloudNotesRevision = widget.icloudDriveSync?.notesRevision ?? 0;
    widget.icloudDriveSync?.addListener(_iCloudDataChanged);
    _offlineChanges = widget.offline?.changes.listen((_) => _offlineChanged());
    _librarySourceChanges = _librarySourceRegistry?.changes.listen(
      (_) => _refreshStorage(),
    );
    if (_catalog case final SqliteLibraryCatalog catalog) {
      _organizationChanges = catalog.organizationChanges.listen(
        (_) => _refreshStorage(),
      );
    }
    _menu.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'importComic') {
        Navigator.of(context).popUntil((route) => route.isFirst);
        await _importCbz();
      } else if (call.method == 'showSettings') {
        await _openSettings();
      } else if (call.method == 'showSearch') {
        await _openSearch();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _publishMenuShortcuts();
        _agentLinks = widget.agentResourceLinks?.listen((uri) {
          if (uri.scheme != 'manjian-agent') {
            unawaited(_openSourceUrl(uri.toString()));
          } else if (uri.host == 'annotations-changed') {
            setState(() => _agentNotesRevision++);
          } else if (uri.host == 'workflow') {
            unawaited(_openAgentWorkflow(uri));
          }
        });
        unawaited(_startLinksAndRestoreReading());
        if (_filter == '搜索') _globalSearch.focusNode.requestFocus();
      }
    });
  }

  Future<void> _startLinksAndRestoreReading() async {
    // Native cold-start links take precedence over the saved startup choice.
    try {
      await _localFiles.start(_openExternalFiles);
    } on PlatformException {
      // An unavailable native link inbox must not block the library.
    }
    if (!mounted) return;
    try {
      await _sourceLinks.start();
    } on PlatformException {
      // File requests and source links have independent native inboxes.
    }
    if (!mounted ||
        !_startupRestorePending ||
        _navigation != 0 ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _startupRestorePending = false;
    final saved = _readerPreferences.lastReadDocumentId;
    LibraryEntry? entry;
    if (saved != null) {
      entry = _entryForSource(DocumentId(saved));
    } else {
      // Upgrade existing installations using their already persisted progress.
      for (final candidate in _catalog.browseEntries) {
        final progress = candidate.progress;
        if (progress != null &&
            (entry == null ||
                progress.updatedAt.isAfter(entry.progress!.updatedAt))) {
          entry = candidate;
        }
      }
    }
    if (entry == null ||
        _fileAvailability(entry) != LibraryFileAvailability.readable) {
      return;
    }
    await _openEntry(entry, restoreAtStartup: true);
  }

  void _cancelStartupRestore() {
    _startupRestorePending = false;
    if (_startupRestoreNavigation == _navigation) {
      _startupRestoreNavigation = null;
      ++_navigation;
      _cancelReaderOpening();
    }
  }

  void _cancelReaderOpening() {
    final request = _openingRequest;
    if (request == null) return;
    _openingRequest = null;
    request.cancel();
    if (_opening) setState(() => _openingTitle = null);
  }

  void _refreshPreparation() {
    if (!mounted) return;
    // Scan/preparation status alone does not alter media cards. SQLite row
    // updates invalidate their snapshot, including preparation errors/results.
    if (_filter == '媒体库' &&
        (_catalog is SqliteLibraryCatalog || !_mediaVisible)) {
      return;
    }
    setState(() {});
  }

  void _readingProgressSynced() {
    final revision = widget.readingProgressSync?.revision ?? 0;
    if (revision == _readingSyncRevision) return;
    _readingSyncRevision = revision;
    _refreshStorage();
  }

  void _baiduBindingsChanged() {
    final revision = widget.baiduImportUpload?.bindingRevision ?? 0;
    if (_uploadBindingRevision == revision) return;
    _uploadBindingRevision = revision;
    _refreshStorage();
  }

  void _nutstoreDataChanged() {
    final sync = widget.nutstoreSync;
    if (sync == null ||
        (_nutstoreLibraryRevision == sync.libraryRevision &&
            _nutstoreNotesRevision == sync.notesRevision)) {
      return;
    }
    _nutstoreLibraryRevision = sync.libraryRevision;
    _nutstoreNotesRevision = sync.notesRevision;
    _refreshStorage();
  }

  void _iCloudDataChanged() {
    final sync = widget.icloudDriveSync;
    if (sync == null ||
        (_iCloudLibraryRevision == sync.libraryRevision &&
            _iCloudNotesRevision == sync.notesRevision)) {
      return;
    }
    _iCloudLibraryRevision = sync.libraryRevision;
    _iCloudNotesRevision = sync.notesRevision;
    _refreshStorage();
  }

  void _refreshStorage() {
    if (!mounted) return;
    _storageRevision.value++;
    if (_filter == '媒体库' && !_mediaVisible) return;
    setState(() {});
  }

  void _offlineChanged() {
    final offline = widget.offline;
    final active = offline?.active;
    final activity = active == null
        ? null
        : '${active.value}:${offline!.status(active)?.phase.name}';
    // Byte progress belongs to the download control; shelf membership changes
    // with lifecycle phases, without re-querying the whole library per block.
    if (activity != null && activity == _offlineActivity) return;
    _offlineActivity = activity;
    _refreshStorage();
  }

  bool get _storageShelf => _filter == '已下载' || _filter == '本地导入';
  bool _downloadBusy() {
    final queue = widget.downloadQueue;
    return widget.offline?.active != null ||
        queue?.active != null ||
        (queue != null &&
            queue.running &&
            queue.items.any(
              (item) => item.state == DownloadQueueState.waiting,
            ));
  }

  @override
  void dispose() {
    _openingRequest?.cancel();
    _appPreferences.removeListener(_refreshDisplayPreferences);
    _appPreferences.removeListener(_publishMenuShortcuts);
    _sourceLinks.dispose();
    _localFiles.dispose();
    unawaited(_agentLinks?.cancel());
    _menu.setMethodCallHandler(null);
    widget.preparations?.removeListener(_refreshPreparation);
    widget.sources?.discovery?.removeListener(_refreshPreparation);
    _releaseMediaSnapshot();
    widget.readingProgressSync?.removeListener(_readingProgressSynced);
    widget.baiduImportUpload?.removeListener(_baiduBindingsChanged);
    widget.nutstoreSync?.removeListener(_nutstoreDataChanged);
    widget.icloudDriveSync?.removeListener(_iCloudDataChanged);
    _offlineChanges?.cancel();
    _librarySourceChanges?.cancel();
    _organizationChanges?.cancel();
    _directoryEditionRequest?.cancel();
    _storageRevision.dispose();
    if (widget.readingStatistics == null) _readingStatistics.dispose();
    if (widget.personalReviews == null) _personalReviews.dispose();
    _globalSearch.dispose();
    _genreSearch.dispose();
    _nativeSettings?.dispose();
    _kindleJob?.dispose();
    if (widget.appPreferences == null) _appPreferences.dispose();
    if (widget.readerPreferences == null) _readerPreferences.dispose();
    if (widget.preparations == null) _covers?.dispose();
    super.dispose();
  }

  Future<void> _entryFolderSettings(LibraryEntry entry) async {
    final folder = _readerPreferences.folderForEntry(entry);
    if (folder == null) {
      _showMessage('请先在网盘浏览器中打开所属目录，再设置该文件夹。');
      return;
    }
    await editFolderSettings(context, _readerPreferences, folder);
  }

  Future<void> _remarkPublication(LibraryEntry entry) async {
    if (_catalog is! LibraryRemarksStore) return;
    await showLibraryRemarkEditor(
      context,
      store: _catalog as LibraryRemarksStore,
      target: LibraryRemarkTarget.publication(entry.publication.id),
      title: volumeDisplayName(
        entry,
        includeSeries: true,
        includeVolumeTitle: true,
      ),
    );
    if (mounted) _refreshStorage();
  }

  Future<void> _reviewPublication(LibraryEntry entry) async {
    await showPersonalReviewEditor(
      context,
      store: _personalReviews,
      target: ReviewTarget.publication(entry.publication.id),
      title: volumeDisplayName(
        entry,
        includeSeries: true,
        includeVolumeTitle: true,
      ),
    );
  }

  Widget _seriesActivity(SeriesSummary summary) {
    final id = summary.series.id;
    final discovery = widget.sources?.discovery;
    final account = discovery?.bangumiAccount;
    final subjectId = discovery?.store.metadata(id.value)?['id'];
    final remarkTarget = LibraryRemarkTarget.series(id);
    final reviewTarget = ReviewTarget.series(id);
    return ListenableBuilder(
      listenable: _personalReviews,
      builder: (context, _) {
        final palette = CNPalette.of(context);
        final remarks = _catalog is LibraryRemarksStore
            ? _catalog as LibraryRemarksStore
            : null;
        final hasRemark = remarks?.remarkFor(remarkTarget).isNotEmpty == true;
        final hasReview =
            _personalReviews.get(reviewTarget)?.hasContent == true;
        final remark = remarks == null
            ? null
            : LibraryRemarkCard(
                key: ValueKey('series-remark:${id.value}'),
                store: remarks,
                target: remarkTarget,
                title: summary.series.title,
                compact: true,
                onChanged: () {
                  if (mounted) _refreshStorage();
                },
              );
        final review = PersonalReviewCard(
          key: ValueKey('series-review:${id.value}'),
          store: _personalReviews,
          target: reviewTarget,
          title: summary.series.title,
          compact: true,
          loadBangumi:
              discovery != null &&
                  account != null &&
                  subjectId is int &&
                  subjectId > 0
              ? () => loadBangumiPersonalReview(
                  account: account,
                  subjectId: subjectId,
                  isCurrent: () =>
                      mounted &&
                      discovery.store.metadata(id.value)?['id'] == subjectId,
                )
              : null,
        );
        return Padding(
          key: const ValueKey('series-personal-activity'),
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Divider(height: 1, color: palette.separator),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ListenableBuilder(
                    listenable: _readingStatistics,
                    builder: (context, _) => Tooltip(
                      message: '阅读时间 · 查看统计',
                      child: TextButton.icon(
                        key: const ValueKey('series-reading-time'),
                        icon: const Icon(CupertinoIcons.clock, size: 16),
                        label: Text(
                          formatReadingTime(
                            _readingStatistics.totalMilliseconds(
                              seriesId: id.value,
                            ),
                          ),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: palette.textSecondary,
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          textStyle: CNTypography.bodySecondary,
                        ),
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => ReadingStatisticsPage(
                              store: _readingStatistics,
                              seriesId: id.value,
                              seriesTitle: summary.series.title,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!hasRemark && remark != null) remark,
                  if (!hasReview) review,
                ],
              ),
              if (hasRemark && remark != null) remark,
              if (hasReview) review,
            ],
          ),
        );
      },
    );
  }

  Future<void> _selectSection(
    String value, {
    LibraryReadingFilter reading = LibraryReadingFilter.all,
    LibraryPublicationFilter publication = LibraryPublicationFilter.all,
    LibraryAuthorFilter author = const LibraryAuthorFilter.all(),
    _LibrarySort? sort,
    bool preferNativeSettings = true,
  }) async {
    _cancelStartupRestore();
    if (value == '设置' && preferNativeSettings && _useNativeSettings) {
      await _openSettings();
      return;
    }
    if (_filter == '笔记' && value != '笔记') {
      if (!(await _notesKey.currentState?.confirmLeave() ?? true) || !mounted) {
        return;
      }
    }
    // Navigation intent is synchronous; disposal happens in a later frame.
    ++_navigation;
    _cancelReaderOpening();
    if (_filter == '网盘来源') widget.sources?.leave();
    if (_filter == '搜索' && value != '搜索') {
      if (value == '主页') _globalSearch.clear();
      _globalSearch.focusNode.unfocus();
    }
    if (_filter != '搜索' && value == '搜索') _beforeSearch = _filter;
    if (_filter == '媒体库' && value != '媒体库') _releaseMediaSnapshot();
    setState(() {
      _filter = value;
      _readingFilter = reading;
      _publicationFilter = publication;
      _authorFilter = author;
      _tableFilters = const [];
      _batchSelection = null;
      if (sort != null) {
        _sort = sort;
        _listSortRevision++;
      }
      if (value == '欲读清单') _singleBooks = false;
      if (value == '已下载' || value == '本地导入') _singleBooks = true;
    });
    if (value == '搜索') {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _filter == '搜索') _globalSearch.focusNode.requestFocus();
    }
  }

  void _closeSearch() {
    _globalSearch.clear();
    unawaited(_selectSection(_beforeSearch));
  }

  Future<void> _openSettings({SettingsCategory? category}) async {
    _cancelStartupRestore();
    if (_managingRemoteFolders) return;
    if (_useNativeSettings) {
      try {
        if (await _settingsWindow.show(category: category)) return;
      } catch (_) {
        if (mounted) _showMessage('设置窗口未能打开，请关闭当前面板后重试。');
        return;
      }
    }
    if (!await _returnToLibrary('设置')) return;
    _initialSettingsCategory = category ?? SettingsCategory.general;
    await _selectSection('设置', preferNativeSettings: false);
  }

  Future<void> _openAuthor(String author) async {
    if (!await _returnToLibrary('作者作品')) return;
    await _selectSection('全部', author: LibraryAuthorFilter([author]));
    _noteLibraryAction('authorFromDetails');
  }

  Future<void> _openDownloadQueue() async {
    final queue = widget.downloadQueue;
    if (queue == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: CNCompactWindowToolbar(
            onBack: () => Navigator.pop(context),
            title: const Text('下载队列'),
            actions: const [],
          ),
          body: DownloadQueuePanel(
            queue: queue,
            catalog: _catalog,
            showTitle: false,
          ),
        ),
      ),
    );
  }

  Future<void> _openSearch() async {
    _cancelStartupRestore();
    if (!await _returnToLibrary('搜索')) return;
    await _selectSection('搜索');
  }

  Future<bool> _returnToLibrary(String destination) async {
    if (ModalRoute.of(context)?.isCurrent != false) return true;
    final popped = await Navigator.of(context).maybePop();
    if (!mounted) return false;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return false;
    if (!popped || ModalRoute.of(context)?.isCurrent == false) {
      _showMessage('请先保存并关闭当前编辑区，再打开$destination。');
      return false;
    }
    return true;
  }

  Future<void> _openSearchNote(Annotation note) async {
    if (note.kind == AnnotationKind.bookmark) {
      final entry = _entryForSource(note.documentId);
      if (entry == null) {
        _showMessage('这条书签的原作暂不可用。');
        return;
      }
      await _openEntry(entry, targetAnnotation: note, lookupOnly: true);
      return;
    }
    await _selectSection('笔记');
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && _filter == '笔记') {
      await _notesKey.currentState?.openAnnotation(note.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Each destination derives only the catalog data it displays in this build.
    late final allEntries = _catalog.browseEntries;
    late final media = _readMediaSnapshot();
    late final storage = LibraryStorage(allEntries, offline: widget.offline);
    late final wantToRead = _catalog.wantToReadSeriesIds;
    final navigation = _navigation;
    late final selectedShelf = _filter.startsWith('shelf:')
        ? _catalog.shelves
              .where((shelf) => 'shelf:${shelf.id.value}' == _filter)
              .lastOrNull
        : null;
    late final tagsBySeries = <String, Set<String>>{
      for (final id in {for (final entry in allEntries) entry.series.id.value})
        id: {
          for (final tag
              in (widget.sources?.discovery?.store.metadata(id)?['tags']
                      as List? ??
                  []))
            if (tag is String && tag.trim().isNotEmpty) tag.trim(),
        },
    };

    Map<String, int> countTags() {
      final counts = <String, int>{};
      for (final seriesTags in tagsBySeries.values) {
        for (final tag in seriesTags) {
          counts.update(tag, (count) => count + 1, ifAbsent: () => 1);
        }
      }
      return counts;
    }

    late final entries =
        filterLibraryEntries(
          selectedShelf == null
              ? allEntries
              : _catalog.entriesOnShelf(
                  selectedShelf.id,
                  candidates: allEntries,
                ),
          _filter,
          tagsBySeries: _filter.startsWith('tag:') ? tagsBySeries : const {},
          downloaded: _storageShelf ? storage.downloaded : const {},
          imported: _storageShelf ? storage.imported : const {},
          wantToRead: _filter == '欲读清单' ? wantToRead : const {},
          reading: _readingFilter,
          publication: _publicationFilter,
          author: _authorFilter,
        )..sort((a, b) {
          int order;
          switch (_sort) {
            case _LibrarySort.title:
              order = a.series.title.compareTo(b.series.title);
              if (order == 0) {
                order = a.publication.sortOrder.compareTo(
                  b.publication.sortOrder,
                );
              }
              if (order == 0) {
                order = a.publication.title.compareTo(b.publication.title);
              }
            case _LibrarySort.recentAdded:
              order = b.document.createdAt.compareTo(a.document.createdAt);
            case _LibrarySort.recentRead:
              final ar = a.progress?.updatedAt;
              final br = b.progress?.updatedAt;
              order = ar == null && br == null
                  ? b.document.createdAt.compareTo(a.document.createdAt)
                  : ar == null
                  ? 1
                  : br == null
                  ? -1
                  : br.compareTo(ar);
          }
          return order != 0
              ? order
              : a.document.id.value.compareTo(b.document.id.value);
        });
    late final visibleSeries = summarizeSeries(entries)
      ..sort((a, b) {
        int compared;
        switch (_sort) {
          case _LibrarySort.title:
            compared = a.series.title.toLowerCase().compareTo(
              b.series.title.toLowerCase(),
            );
          case _LibrarySort.recentAdded:
            compared = _addedAt(b).compareTo(_addedAt(a));
          case _LibrarySort.recentRead:
            final aRead = a.lastRead?.progress?.updatedAt;
            final bRead = b.lastRead?.progress?.updatedAt;
            compared = aRead == null && bRead == null
                ? _addedAt(b).compareTo(_addedAt(a))
                : aRead == null
                ? 1
                : bRead == null
                ? -1
                : bRead.compareTo(aRead);
        }
        return compared != 0
            ? compared
            : a.series.id.value.compareTo(b.series.id.value);
      });

    Object batchId(LibraryEntry entry) =>
        _singleBooks ? entry.document.id : entry.series.id;
    late final batchCandidates = _batchSelection == null
        ? const <Object>{}
        : entries.map(batchId).toSet();
    final batchSelection = _batchSelection?.intersection(batchCandidates);
    late final selectedEntries = batchSelection == null
        ? const <LibraryEntry>[]
        : entries
              .where((entry) => batchSelection.contains(batchId(entry)))
              .toList();
    final volumeCountMode = _appPreferences.value.seriesVolumeCountMode;
    final iPad = Theme.of(context).platform == TargetPlatform.iOS;
    final collapsed = _appPreferences.value.sidebarCollapsed;
    final VoidCallback? openSources = widget.sources == null
        ? null
        : () => _selectSection('网盘来源');
    final search = _filter == '搜索'
        ? GlobalSearchField(
            controller: _globalSearch,
            compact: !iPad,
            onClear: _closeSearch,
          )
        : null;
    final LibraryPageToolsBuilder? pageTools = iPad
        ? (actions) => LibraryPageTools(
            collapsed: collapsed,
            onToggleSidebar: _toggleSidebar,
            onImport: _importCbz,
            onImportFolder: _importFolder,
            onReceiveFromComputer: widget.documentsDirectory == null
                ? null
                : _receiveFromComputer,
            onAdd: _addPublication,
            onSources: openSources,
            onSearch: _openSearch,
            search: search,
            actions: actions,
          )
        : null;

    return CallbackShortcuts(
      bindings: {
        for (final binding in AppShortcut.settings.bindings(
          _appPreferences.value.shortcuts,
        ))
          binding: _openSettings,
        for (final binding in AppShortcut.search.bindings(
          _appPreferences.value.shortcuts,
        ))
          binding: _openSearch,
        for (final binding in AppShortcut.importFiles.bindings(
          _appPreferences.value.shortcuts,
        ))
          binding: _importCbz,
        if (batchSelection != null)
          const SingleActivator(LogicalKeyboardKey.escape): _finishSelection,
        if (_filter == '搜索')
          const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
      child: Focus(
        autofocus: true,
        debugLabel: 'library-shell',
        child: Scaffold(
          appBar: iPad
              ? null
              : LibraryWindowToolbar(
                  collapsed: collapsed,
                  onToggleSidebar: _toggleSidebar,
                  onImport: _importCbz,
                  onImportFolder: _importFolder,
                  onAdd: _addPublication,
                  onSources: openSources,
                  onSearch: _openSearch,
                  search: search,
                  trailing: _kindleJob == null
                      ? null
                      : ListenableBuilder(
                          listenable: _kindleJob!,
                          builder: (context, _) {
                            final job = _kindleJob!;
                            return IconButton(
                              tooltip: 'Kindle · ${job.status}',
                              style: CNCompactWindowToolbar.buttonStyle(
                                context,
                              ),
                              onPressed: () => _showKindleJob(context, job),
                              icon: Badge(
                                isLabelVisible:
                                    job.stage == KindleSendStage.failed ||
                                    job.stage == KindleSendStage.sent,
                                child: job.running
                                    ? const SizedBox.square(
                                        dimension: 15,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.6,
                                        ),
                                      )
                                    : const Icon(
                                        CupertinoIcons.paperplane,
                                        size: 17,
                                      ),
                              ),
                            );
                          },
                        ),
                ),
          body: _LibraryOpeningRow(
            includeStatusBarInset: iPad,
            openingTitle: _openingTitle,
            onCancel: _cancelReaderOpening,
            children: [
              ResizableSidebar(
                collapsed: _appPreferences.value.sidebarCollapsed,
                iconsOnly: _appPreferences.value.sidebarIconsOnly,
                preferencesFile: widget.documentsDirectory == null
                    ? null
                    : File(
                        p.join(
                          p.dirname(widget.documentsDirectory!),
                          'sidebar-width.txt',
                        ),
                      ),
                builder: (width, iconsOnly) => LibrarySidebar(
                  width: width,
                  iconsOnly: iconsOnly,
                  selected: _filter,
                  onSelected: _selectSection,
                  onSources: widget.sources == null
                      ? null
                      : () => _selectSection('网盘来源'),
                  shelves: _catalog.shelves,
                  shelfIcons: _appPreferences.value.shelfIcons,
                  onChangeShelfIcon: _changeShelfIcon,
                  onCreateShelf: _createShelf,
                  onRenameShelf: (shelf) async {
                    await renameLibraryShelf(context, _catalog, shelf);
                    if (mounted) setState(() {});
                  },
                  onMoveShelf: (shelf, offset) {
                    _catalog.moveShelf(shelf.id, offset);
                    setState(() {});
                  },
                  onDeleteShelf: (shelf) {
                    _catalog.deleteShelf(shelf.id);
                    setState(() {
                      if (_filter == 'shelf:${shelf.id.value}') {
                        _filter = '全部';
                        _batchSelection = null;
                      }
                    });
                  },
                ),
              ),
              Expanded(
                child: _filter == '设置'
                    ? SettingsPage(
                        pageTools: pageTools,
                        initialCategory: _initialSettingsCategory,
                        appPreferences: _appPreferences,
                        readerPreferences: _readerPreferences,
                        readStatuses: _readSettingsStatuses,
                        statusChanges: _settingsStatusChanges,
                        onAccounts: widget.onAccounts,
                        onBangumi: _bangumi == null ? null : _openBangumi,
                        onICloudDriveSync: _openICloudDriveSync(),
                        onBaiduUpload: _openBaiduUpload(),
                        onNutstoreSync: _openNutstoreSync(),
                        onNutstoreSyncNow: _syncNutstoreNow,
                        onAgentSettings: _openAgentSettings(),
                        onLocalStorage: _openLocalStorage(),
                        onLibraryFolders: _openLibraryFolders(),
                        onFileAssociations:
                            defaultTargetPlatform == TargetPlatform.iOS
                            ? () => showFileAssociations(context)
                            : null,
                        onBackup: widget.documentsDirectory == null
                            ? null
                            : () => showBackupPanel(
                                context,
                                LibraryBackup(
                                  p.dirname(widget.documentsDirectory!),
                                ),
                                _downloadBusy,
                              ),
                        onNotes: () => _selectSection('笔记'),
                      )
                    : _filter == '阅读统计'
                    ? ReadingStatisticsPage(
                        store: _readingStatistics,
                        pageTools: pageTools,
                      )
                    : _filter == '媒体库'
                    ? MediaLibraryScreen(
                        key: ValueKey(_mediaViewState),
                        viewState: _mediaViewState,
                        pageTools: pageTools,
                        series: media.series,
                        wantToRead: media.wantToRead,
                        metadataFor: _mediaMetadataFor,
                        personalRatingFor: _mediaPersonalRatingFor,
                        personalTagsFor: _mediaPersonalTagsFor,
                        metadataRevision: media.metadataRevision,
                        personalRevision: _mediaPersonalRevision,
                        preferences: _appPreferences.value,
                        covers: _covers,
                        onShowSeries: _showSeries,
                        onRead: _openEntry,
                        onToggleWantToRead: (summary) =>
                            _toggleWantToRead(summary.series.id),
                        onCoverWidthChanged: _setMediaCoverWidth,
                        opening: _opening,
                      )
                    : _filter == '主页'
                    ? LibraryHome(
                        pageTools: pageTools,
                        series: summarizeSeries(allEntries),
                        layout: _appPreferences.value.homeLayout,
                        coverWidth: _appPreferences.value.homeCoverWidth,
                        showComicTitles:
                            _appPreferences.value.showHomeComicTitles,
                        progressStyle: _appPreferences.value.homeProgressStyle,
                        volumeCountMode: volumeCountMode,
                        showPublicationStatusOnCovers:
                            _appPreferences.value.showPublicationStatusOnCovers,
                        wantToRead: wantToRead,
                        covers: _covers,
                        onRead: _openEntry,
                        onShowSeries: _showSeries,
                        onToggleWantToRead: (summary) =>
                            _toggleWantToRead(summary.series.id),
                        onShowLibrary: () => _selectSection('全部'),
                        onShowWantToRead: () => _selectSection('欲读清单'),
                        onShowReading: () => _selectSection(
                          '全部',
                          reading: LibraryReadingFilter.reading,
                          sort: _LibrarySort.recentRead,
                        ),
                        onShowRecentAdded: () => _selectSection(
                          '全部',
                          sort: _LibrarySort.recentAdded,
                        ),
                        opening: _opening,
                      )
                    : _filter == '搜索'
                    ? GlobalSearchPage(
                        pageTools: pageTools,
                        catalog: _catalog,
                        store: widget.annotationStore,
                        controller: _globalSearch,
                        covers: _covers,
                        tagsBySeries: tagsBySeries,
                        onOpenBook: _openEntry,
                        onOpenNote: _openSearchNote,
                        embedded: true,
                      )
                    : _filter == '笔记'
                    ? NotesGallery(
                        onOpenVocabulary: _catalog is SqliteLibraryCatalog
                            ? () => showVocabularyDialog(
                                context,
                                store: _catalog.vocabulary,
                              )
                            : null,
                        pageTools: pageTools,
                        key: _notesKey,
                        syncRevision:
                            _nutstoreNotesRevision +
                            _nutstoreLibraryRevision +
                            _agentNotesRevision,
                        catalog: _catalog,
                        store: widget.annotationStore,
                        attachments: _noteAttachments,
                        savedViews: _savedNoteViews,
                        publications: _notePublications,
                        preferences: _appPreferences,
                        openDocument: widget.openDocument,
                        onRead: (entry, note) => _openEntry(
                          entry,
                          targetAnnotation: note,
                          lookupOnly: true,
                        ),
                      )
                    : _filter == '题材标签'
                    ? GenreTagsPage(
                        pageTools: pageTools,
                        searchController: _genreSearch,
                        tagCounts: countTags(),
                        onSelected: (tag) => _selectSection('tag:$tag'),
                      )
                    : _filter == '网盘来源' && widget.sources != null
                    ? SourcesScreen(
                        pageTools: pageTools,
                        controller: widget.sources!,
                        onOnlineCatalogs:
                            OnlineCatalogService.maybeOf(_catalog) == null
                            ? null
                            : _openOnlineCatalogs,
                        onSettings:
                            widget.onAccounts ??
                            () => _openSettings(
                              category: SettingsCategory.accounts,
                            ),
                        onOpenSeries: (id) {
                          if (!mounted) return;
                          final summary = _catalog.seriesSummaries
                              .where((series) => series.series.id.value == id)
                              .firstOrNull;
                          if (summary != null) _showSeries(summary);
                        },
                        onShow: (entry) {
                          if (!mounted ||
                              navigation != _navigation ||
                              _filter != '网盘来源') {
                            return;
                          }
                          _selectSection('全部');
                          final summary = _catalog.seriesSummaries.firstWhere(
                            (s) => s.series.id == entry.series.id,
                          );
                          _showSeries(summary);
                        },
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _LibraryHeader(
                            pageTools: pageTools,
                            onDownloadQueue:
                                _filter == '已下载' && widget.downloadQueue != null
                                ? _openDownloadQueue
                                : null,
                            onAllTags: _filter.startsWith('tag:')
                                ? () => _selectSection('题材标签')
                                : null,
                            title:
                                selectedShelf?.title ??
                                (_filter.startsWith('tag:')
                                    ? _filter.substring(4)
                                    : _filter),
                            onBatch: batchSelection != null
                                ? _finishSelection
                                : entries.isEmpty || _opening
                                ? null
                                : () => setState(() => _batchSelection = {}),
                            batchActions: batchSelection == null
                                ? null
                                : _batchActionBar(
                                    batchSelection,
                                    batchCandidates,
                                    entries: selectedEntries,
                                    onManage: () => _openBatchActions(
                                      selectedEntries,
                                      selectedShelf,
                                    ),
                                  ),
                            count: _singleBooks
                                ? entries.length
                                : visibleSeries.length,
                            filterCount:
                                libraryQuickFilterCount(_quickFilters) +
                                _tableFilters.length,
                            onFilter: _openLibraryFilters,
                            singleBooks: _singleBooks,
                            onToggleUnit: () {
                              setState(() {
                                _singleBooks = !_singleBooks;
                                _tableFilters = const [];
                              });
                              _noteLibraryAction('changeUnit');
                            },
                            listView: _listView,
                            sort: _sort,
                            coverWidth: _coverWidth,
                            onToggleView: () {
                              setState(() {
                                _listView = !_listView;
                                _tableFilters = const [];
                              });
                              _noteLibraryAction('changeView');
                            },
                            onChooseColumns: _chooseListColumns,
                            onSort: (value) => setState(() {
                              _sort = value;
                              _listSortRevision++;
                            }),
                            onCoverWidth: _setCoverWidth,
                            onAddToShelf: selectedShelf == null
                                ? null
                                : () => _openShelfAdd(selectedShelf),
                          ),
                          Expanded(
                            child: entries.isEmpty
                                ? _EmptyLibrary(
                                    storageScope: _storageShelf
                                        ? _filter
                                        : null,
                                    wantToRead: _filter == '欲读清单',
                                    readingFilter: _readingFilter,
                                    publicationFilter: _publicationFilter,
                                    authorFiltered: !_authorFilter.isAll,
                                    onAll: () => _selectSection('全部'),
                                    filtered: _filter != '全部',
                                    onAddToShelf: selectedShelf == null
                                        ? null
                                        : () => _openShelfAdd(selectedShelf),
                                  )
                                : _singleBooks
                                ? SingleBookView(
                                    showPublicationStatusOnCovers:
                                        _appPreferences
                                            .value
                                            .showPublicationStatusOnCovers,
                                    downloadAction: (entry) =>
                                        _bookDownloadAction(
                                          context,
                                          entry,
                                          storage,
                                        ),
                                    onSendToKindle: _kindleAvailable
                                        ? (entry) =>
                                              _sendToKindle(context, entry)
                                        : null,
                                    onReview: _reviewPublication,
                                    onRemark: _remarkPublication,
                                    onFolderSettings: _entryFolderSettings,
                                    onRenameVolume: _renamePublication,
                                    onEditEdition: _editEditionFromList,
                                    onEditSeries: (entry) =>
                                        _editSeriesFromList(entry.series.id),
                                    onEditFileMetadata:
                                        _catalog is SqliteLibraryCatalog
                                        ? (entry) => _editEditorial(
                                            context,
                                            entry,
                                            startInMetadata: true,
                                          )
                                        : null,
                                    onEditEditorial:
                                        _catalog is SqliteLibraryCatalog
                                        ? (entry) =>
                                              _editEditorial(context, entry)
                                        : null,
                                    loadFilePaths: _loadFilePaths,
                                    onCropCover: _canCropCovers
                                        ? (entry) => _cropCover(entry)
                                        : null,
                                    onResetCover: _resetBookCover,
                                    batchSelection: batchSelection,
                                    onToggleBatchItem: _toggleBatchItem,
                                    openMetadataDocument: widget.openDocument,
                                    loadMetadata: _bookMetadata.load,
                                    wantToRead: wantToRead,
                                    onToggleWantToRead: (entry) =>
                                        _toggleWantToRead(entry.series.id),
                                    downloaded: storage.downloaded,
                                    imported: storage.imported,
                                    onRemoveDownload: widget.offline == null
                                        ? null
                                        : _removeDownload,
                                    onRemoveLocal: _localRemoval == null
                                        ? null
                                        : _removeLocal,
                                    onPermanentlyDelete:
                                        _catalog is SqliteLibraryCatalog
                                        ? _permanentlyDelete
                                        : null,
                                    remoteRelocationAction:
                                        _remoteRelocationAction,
                                    entries: entries,
                                    listView: _listView,
                                    visibleColumns: _appPreferences
                                        .value
                                        .visibleSingleBookColumns,
                                    columnStyles: _appPreferences
                                        .value
                                        .singleBookColumnStyles,
                                    columnWidths: _appPreferences
                                        .value
                                        .singleBookColumnWidths,
                                    onColumnWidthsChanged: (widths) =>
                                        _saveListColumnWidths(true, widths),
                                    columnOrder: _appPreferences
                                        .value
                                        .singleBookColumnOrder,
                                    previewWidth: _appPreferences
                                        .value
                                        .libraryPreviewWidth,
                                    onPreviewWidthChanged:
                                        _saveListPreviewWidth,
                                    tableKey: _singleBookTable,
                                    tableFilters: _tableFilters,
                                    onFilterColumn: _openLibraryFilters,
                                    buildRelatedLinks: _buildListRelatedLinks,
                                    buildLinkCell: (id) =>
                                        _buildListRelatedLinks(
                                          id,
                                          inTable: true,
                                        ),
                                    sortResetKey: _listSortRevision,
                                    coverWidth: _coverWidth,
                                    covers: _covers,
                                    fileAvailability: _fileAvailability,
                                    onRead: _openEntry,
                                    onToggleRead: (entry) {
                                      if (_toggleVolumeRead(context, entry)) {
                                        setState(() {});
                                      }
                                    },
                                    onShelves: _editBookShelves,
                                    onDetails: (entry) => _showSeries(
                                      _catalog.seriesSummaries.firstWhere(
                                        (s) => s.series.id == entry.series.id,
                                      ),
                                    ),
                                  )
                                : _listView
                                ? _PublicationList(
                                    batchSelection: batchSelection,
                                    onToggleBatchItem: _toggleBatchItem,
                                    wantToRead: wantToRead,
                                    onToggleWantToRead: (summary) =>
                                        _toggleWantToRead(summary.series.id),
                                    series: visibleSeries,
                                    volumeCountMode: volumeCountMode,
                                    visibleColumns: _appPreferences
                                        .value
                                        .visibleSeriesColumns,
                                    columnStyles: _appPreferences
                                        .value
                                        .seriesColumnStyles,
                                    columnWidths: _appPreferences
                                        .value
                                        .seriesColumnWidths,
                                    onColumnWidthsChanged: (widths) =>
                                        _saveListColumnWidths(false, widths),
                                    columnOrder:
                                        _appPreferences.value.seriesColumnOrder,
                                    previewWidth: _appPreferences
                                        .value
                                        .libraryPreviewWidth,
                                    onPreviewWidthChanged:
                                        _saveListPreviewWidth,
                                    tableKey: _seriesTable,
                                    tableFilters: _tableFilters,
                                    onFilterColumn: _openLibraryFilters,
                                    buildRelatedLinks: _buildListRelatedLinks,
                                    buildLinkCell: (id) =>
                                        _buildListRelatedLinks(
                                          id,
                                          inTable: true,
                                        ),
                                    sortResetKey: _listSortRevision,
                                    availableLocal: storage.availableLocal,
                                    tagsBySeries: tagsBySeries,
                                    covers: _covers,
                                    onOpen: _showSeries,
                                    onEditMetadata: (summary) =>
                                        _editSeriesFromList(summary.series.id),
                                    onRead: (summary) => _openEntry(
                                      summary.lastRead ??
                                          firstSeriesEntry(summary),
                                    ),
                                  )
                                : _PublicationGrid(
                                    showPublicationStatusOnCovers:
                                        _appPreferences
                                            .value
                                            .showPublicationStatusOnCovers,
                                    batchSelection: batchSelection,
                                    onToggleBatchItem: _toggleBatchItem,
                                    wantToRead: wantToRead,
                                    onToggleWantToRead: (summary) =>
                                        _toggleWantToRead(summary.series.id),
                                    coverWidth: _coverWidth,
                                    onRead: (summary) => _openEntry(
                                      summary.lastRead ??
                                          firstSeriesEntry(summary),
                                    ),
                                    series: visibleSeries,
                                    volumeCountMode: volumeCountMode,
                                    covers: _covers,
                                    onOpen: _showSeries,
                                  ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _finishSelection() => setState(() => _batchSelection = null);

  Widget _batchActionBar(
    Set<Object> selected,
    Set<Object> candidates, {
    required List<LibraryEntry> entries,
    required VoidCallback onManage,
  }) {
    final allSelected =
        candidates.isNotEmpty && selected.length == candidates.length;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '已选 ${selected.length} ${_singleBooks ? '本' : '个系列'}',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        if (!_listView)
          TextButton(
            onPressed: candidates.isEmpty
                ? null
                : () => setState(
                    () => _batchSelection = allSelected ? {} : {...candidates},
                  ),
            child: Text(allSelected ? '取消全选' : '全选'),
          ),
        FilledButton(
          onPressed: selected.isEmpty ? null : onManage,
          child: const Text('管理所选…'),
        ),
        IconButton(
          tooltip: '批量修改卷名',
          style: CNCompactWindowToolbar.buttonStyle(context),
          onPressed: entries.isEmpty
              ? null
              : () async {
                  if (await _renamePublications(entries) && mounted) {
                    _finishSelection();
                  }
                },
          icon: const Icon(CupertinoIcons.pencil, size: 18),
        ),
        if (_canCropCovers)
          IconButton(
            tooltip: '批量裁剪封面',
            style: CNCompactWindowToolbar.buttonStyle(context),
            onPressed: entries.isEmpty
                ? null
                : () async {
                    if (await _cropPublications(entries) && mounted) {
                      _finishSelection();
                    }
                  },
            icon: const Icon(CupertinoIcons.crop, size: 18),
          ),
      ],
    );
  }

  void _toggleBatchItem(Object id) {
    final selection = _batchSelection;
    if (selection == null) return;
    setState(() {
      if (!selection.add(id)) selection.remove(id);
    });
  }

  Future<void> _openBatchActions(
    List<LibraryEntry> entries,
    Shelf? currentShelf,
  ) async {
    final singleBooks = _singleBooks;
    final applied = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ShelfBatchScreen(
          catalog: _catalog,
          entries: entries,
          singleBooks: singleBooks,
          currentShelf: currentShelf,
          selectionFixed: true,
          onBackfillEditions: (selected) {
            final series = selected.map((entry) => entry.series.id).toSet();
            final books = singleBooks
                ? selected
                : _catalog.browseEntries.where(
                    (entry) => series.contains(entry.series.id),
                  );
            return _fillDirectoryEditions(
              books.map((entry) => entry.document.id),
            );
          },
        ),
      ),
    );
    if (mounted && applied == true) _finishSelection();
  }

  Future<bool> _fillDirectoryEditions(Iterable<DocumentId> documents) async {
    if (_directoryEditionRequest != null) {
      _showMessage('正在识别目录版别。');
      return false;
    }
    final request = _directoryEditionRequest = CancellationController();
    try {
      final result = await backfillDirectoryEditions(
        catalog: _catalog,
        documents: documents,
        preferences: _readerPreferences,
        registry: _librarySourceRegistry,
        replicas: widget.offline?.replicas,
        cancellation: request.token,
      );
      if (!mounted || result.cancelled) return false;
      if (result.updated > 0) _refreshStorage();
      _showMessage(
        [
          '补齐 ${result.updated} 个文件',
          '跳过 ${result.unchanged} 个',
          if (result.unable > 0) '无法确认目录或版别 ${result.unable} 个',
          if (result.failed > 0) '失败 ${result.failed} 个',
        ].join(' · '),
      );
      return result.updated > 0;
    } catch (_) {
      _showMessage('未能完成目录版别补齐，请重试。', kind: CNNoticeKind.error);
      return false;
    } finally {
      _directoryEditionRequest = null;
    }
  }

  Future<void> _openShelfAdd(Shelf shelf) async {
    final applied = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ShelfAddScreen(
          catalog: _catalog,
          shelf: shelf,
          entries: _catalog.browseEntries,
          singleBooks: _singleBooks,
          publicationFilter: _publicationFilter,
          readingFilter: _readingFilter,
          authorFilter: _authorFilter,
        ),
      ),
    );
    if (mounted && applied == true) _refreshStorage();
  }

  void _toggleWantToRead(SeriesId id) {
    try {
      _catalog.setWantToRead(id, !_catalog.wantToReadSeriesIds.contains(id));
      setState(() {});
    } catch (_) {
      _showMessage('欲读清单未能更新，请重试。');
    }
  }

  void _saveListColumnWidths(bool singleBooks, Map<String, double> widths) {
    try {
      _appPreferences.setLibraryColumnWidths(
        singleBooks: singleBooks,
        widths: widths,
      );
      setState(() {});
    } catch (_) {
      _showMessage('列宽未能保存，请重试。');
    }
  }

  Widget? _buildListRelatedLinks(SeriesId id, {bool inTable = false}) {
    final candidate = widget.sources?.discovery?.store.metadata(
      id.value,
    )?['id'];
    final bangumiId = candidate is int && candidate > 0 ? candidate : null;
    return widget.buildSeriesRelatedLinks?.call(
          id,
          bangumiId: bangumiId,
          inTable: inTable,
        ) ??
        (bangumiId == null ? null : BangumiSubjectLink(id: bangumiId));
  }

  void _saveListPreviewWidth(double width) {
    try {
      _appPreferences.setLibraryPreviewWidth(width);
    } catch (_) {
      _showMessage('详情栏宽度未能保存，请重试。');
    }
  }

  void _refreshDisplayPreferences() {
    if (mounted) setState(() {});
  }

  void _setCoverWidth(double value) {
    try {
      _appPreferences.setLibraryCoverWidth(value);
    } catch (_) {
      _showMessage('封面尺寸未能保存，请检查本机存储权限后重试。');
    }
  }

  void _setMediaCoverWidth(double value) {
    try {
      _appPreferences.setMediaLibraryCoverWidth(value);
    } catch (_) {
      _showMessage('封面尺寸未能保存，请检查本机存储权限后重试。');
    }
  }

  void _toggleSidebar() {
    try {
      _appPreferences.setSidebarCollapsed(
        !_appPreferences.value.sidebarCollapsed,
      );
    } catch (_) {
      _showMessage('侧栏状态未能保存，请检查本机存储权限后重试。');
    }
  }

  LibraryQuickFilters get _quickFilters => (
    reading: _readingFilter,
    publication: _publicationFilter,
    author: _authorFilter,
  );

  void _noteLibraryAction(String action) => LocalErrorLog.noteLibraryAction(
    action,
    listView: _listView,
    singleBooks: _singleBooks,
    authorCount: _authorFilter.keys.length,
    filterCount: libraryQuickFilterCount(_quickFilters) + _tableFilters.length,
  );

  Future<void> _openLibraryFilters([LibraryListColumn? initialColumn]) async {
    final tableColumns = _singleBooks
        ? _singleBookTable.currentState?.filterColumns()
        : _seriesTable.currentState?.filterColumns();
    final preferences = _appPreferences.value;
    final styles = _singleBooks
        ? preferences.singleBookColumnStyles
        : preferences.seriesColumnStyles;
    final available = _singleBooks
        ? LibraryListColumn.singleBook
        : LibraryListColumn.series;
    final fields = !_listView
        ? const <LibraryFilterColumn>[]
        : tableColumns ??
              [
                for (final column in [LibraryListColumn.title, ...available])
                  if (column != LibraryListColumn.relatedLinks)
                    (
                      column: column,
                      label:
                          styles[column.name]?.title ??
                          (column == LibraryListColumn.title && !_singleBooks
                              ? '作品'
                              : _singleBooks
                              ? column.label
                              : column.seriesLabel),
                      values: const <String>[],
                    ),
              ];
    _noteLibraryAction('openFilters');
    final result = await showLibraryFilters(
      context,
      initialQuick: _quickFilters,
      authors: libraryAuthorOptions(
        _catalog.browseEntries.map((entry) => entry.series),
      ),
      columns: fields,
      filters: _listView ? _tableFilters : const [],
      initialColumn: initialColumn,
    );
    if (result == null || !mounted) return;
    setState(() {
      _readingFilter = result.quick.reading;
      _publicationFilter = result.quick.publication;
      _authorFilter = result.quick.author;
      _tableFilters = result.fields;
    });
    _noteLibraryAction(
      libraryQuickFilterCount(_quickFilters) + _tableFilters.length == 0
          ? 'clearFilters'
          : 'applyFilters',
    );
  }

  Future<void> _chooseListColumns() async {
    final singleBooks = _singleBooks;
    final preferences = _appPreferences.value;
    final result = await showLibraryColumnSettings(
      context,
      singleBooks: singleBooks,
      initialColumns: singleBooks
          ? preferences.visibleSingleBookColumns
          : preferences.visibleSeriesColumns,
      initialStyles: singleBooks
          ? preferences.singleBookColumnStyles
          : preferences.seriesColumnStyles,
      initialOrder: singleBooks
          ? preferences.singleBookColumnOrder
          : preferences.seriesColumnOrder,
    );
    if (!mounted || result == null) return;
    try {
      _appPreferences.setVisibleLibraryColumns(
        singleBooks: singleBooks,
        columns: result.columns,
        styles: result.styles,
        order: result.order,
      );
      setState(() {});
    } catch (_) {
      _showMessage('栏目设置未能保存，请重试。');
    }
  }

  Future<void> _removeDownload(LibraryEntry entry) async {
    final offline = widget.offline;
    if (offline == null) return;
    try {
      if (await removeDownloadedCopy(context, offline, entry.document.id) &&
          mounted) {
        _showMessage('已移除下载，书库记录、笔记和阅读进度已保留。', kind: CNNoticeKind.success);
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          error is OfflineException && error.code == 'inUse'
              ? '请先关闭正在打开或阅读的漫画，再删除文件。'
              : '移除下载未完成，请重试。',
          kind: CNNoticeKind.warning,
        );
      }
    } finally {
      _refreshStorage();
    }
  }

  Future<bool> _queueSelectedVolumes(
    BuildContext context,
    DownloadQueue queue,
    List<LibraryEntry> selected,
  ) async {
    final entries = [
      ...selected,
    ]..sort((a, b) => _compareSeriesVolumes(_VolumeSort.numberAscending, a, b));
    final sources = <DocumentId, DocumentReplicaId?>{};
    for (final entry in entries) {
      final id = entry.document.id;
      final candidates = queue.offline.remoteCandidates(id);
      final source = await chooseDownloadSource(context, queue, candidates);
      if (!context.mounted || (candidates.length > 1 && source == null)) {
        return false;
      }
      sources[id] = source;
    }
    final results = <DownloadEnqueueResult>[];
    String? failure;
    try {
      for (final MapEntry(key: id, value: source) in sources.entries) {
        results.add(queue.enqueue(id, sourceReplica: source));
      }
    } on OfflineException catch (error) {
      failure = error.code;
    }
    finishDownloadEnqueue(context, queue, results, failure: failure);
    return results.isNotEmpty && failure == null;
  }

  Future<bool> _removeSelectedDownloads(
    BuildContext context,
    OfflineCoordinator offline,
    List<LibraryEntry> selected,
  ) async {
    final ids = [for (final entry in selected) entry.document.id];
    if (ids.isEmpty ||
        !await confirmRemoveDownloadedCopies(context, offline, ids) ||
        !context.mounted) {
      return false;
    }
    var removed = 0;
    var inUse = false;
    for (final id in ids) {
      try {
        await offline.remove(id);
        removed++;
      } catch (error) {
        inUse |= error is OfflineException && error.code == 'inUse';
      }
    }
    final remaining = ids.length - removed;
    _showMessage(
      [
        if (removed > 0) '已移除 $removed 个下载。',
        if (remaining > 0) '$remaining 个下载未移除。',
        if (inUse) '请先关闭正在打开或阅读的卷册。',
      ].join(''),
      kind: remaining == 0 ? CNNoticeKind.success : CNNoticeKind.warning,
    );
    _refreshStorage();
    return remaining == 0;
  }

  Future<void> _permanentlyDelete(LibraryEntry entry) async {
    final catalog = _catalog;
    if (catalog is! SqliteLibraryCatalog) return;
    final id = entry.document.id;
    bool inUse() =>
        _opening ||
        widget.offline?.active == id ||
        widget.downloadQueue?.active?.documentId == id;
    if (inUse()) {
      _showMessage('请先完成或取消当前阅读、下载，再删除书库记录。');
      return;
    }
    final syncEnabled = widget.readingProgressSync?.librarySyncEnabled == true;
    final confirmed = await cnConfirm(
      context,
      title: '永久删除书库记录？',
      message: [
        volumeDisplayName(entry, includeSeries: true),
        syncEnabled
            ? '这本漫画会从已开启书库同步的 Mac 上移除。'
            : '这本漫画会从此 Mac 的书库中移除。开启书库同步后，删除也会同步。',
        '原文件和笔记会保留。',
      ].join('\n'),
      confirm: '永久删除书库记录',
      destructive: true,
    );
    if (!confirmed || !mounted || inUse()) return;
    try {
      catalog.permanentlyDeleteLibraryDocument(id);
      widget.downloadQueue?.remove(id);
      widget.baiduImportUpload?.remove(id);
      _refreshStorage();
      _showMessage('已永久删除书库记录。', kind: CNNoticeKind.success);
    } catch (_) {
      _showMessage('书库记录未能删除，请重试。', kind: CNNoticeKind.error);
    }
  }

  Future<void> _removeLocal(LibraryEntry entry) async {
    final removal = _localRemoval;
    if (removal == null) return;
    final imports = removal.importedReplicas(entry.document.id);
    final hasReference = imports.any(
      (replica) => IPadOriginalFiles.isReference(replica.location),
    );
    final hasCopy = imports.any(
      (replica) => !IPadOriginalFiles.isReference(replica.location),
    );
    final confirmed = await cnConfirm(
      context,
      title: hasReference ? '移除本地来源？' : '删除本地导入文件？',
      message: hasReference
          ? [
              '移除此书与外部原文件的关联。原文件、书库记录、笔记和阅读进度均会保留。',
              if (hasCopy) '复制到漫笺的副本也会移除。',
            ].join('\n')
          : '仅移除应用内的导入文件，保留书库记录、笔记和阅读进度。你当初选择的外部原文件不会删除。若没有其他副本，之后将暂时无法阅读。',
      confirm: hasReference ? '移除本地来源' : '仅删除本地文件',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      final result = await removal.remove(entry.document.id);
      if (mounted) {
        _showMessage(
          result.deletedFiles > 0
              ? '已删除本地导入文件，笔记和阅读进度已保留。'
              : '已移除本地来源，原文件、笔记和阅读进度均保留。',
        );
      }
    } catch (error) {
      if (mounted) {
        final partial =
            error is LocalImportRemovalException &&
                (error.deletedFiles > 0 || error.detachedFiles > 0)
            ? '已删除 ${error.deletedFiles} 个文件，已移除 ${error.detachedFiles} 个本地来源；其余操作未完成，可重试。书库记录、笔记和进度已保留。'
            : null;
        _showMessage(
          (error is OfflineException && error.code == 'inUse') ||
                  (error is LocalImportRemovalException &&
                      error.code == 'inUse')
              ? '请先关闭正在打开或阅读的漫画，再删除文件。'
              : partial ?? '本地文件移除未完成，请重试；书库记录、笔记和阅读进度已保留。',
        );
      }
    } finally {
      _refreshStorage();
    }
  }

  SeriesSummary _seriesForView(SeriesSummary current, LibraryStorage storage) {
    if (!_storageShelf) return current;
    final entries = filterLibraryEntries(
      current.documents,
      _filter,
      downloaded: storage.downloaded,
      imported: storage.imported,
      reading: _readingFilter,
      publication: _publicationFilter,
      author: _authorFilter,
    );
    return entries.isEmpty
        ? SeriesSummary(
            series: current.series,
            publications: const [],
            documents: const [],
          )
        : summarizeSeries(entries).single;
  }

  Future<void> _editBookShelves(LibraryEntry entry) async {
    if (_catalog.shelves.isEmpty) {
      await _createShelf();
      if (!mounted || _catalog.shelves.isEmpty) return;
    }
    await editBookShelves(context, _catalog, entry);
    if (mounted) setState(() {});
  }

  VoidCallback? _bookDownloadAction(
    BuildContext context,
    LibraryEntry entry,
    LibraryStorage storage,
  ) {
    final offline = widget.offline;
    final queue = widget.downloadQueue;
    final id = entry.document.id;
    if (offline == null ||
        queue == null ||
        entry.isSyncedOnly ||
        !supportsQueuedDownload(entry.document.format) ||
        !storage.remote.contains(id) ||
        storage.availableLocal.contains(id)) {
      return null;
    }
    return () => showDialog<void>(
      context: context,
      builder: (dialogContext) => CNDialog(
        title: const Text('离线下载'),
        content: SizedBox(
          width: 400,
          child: OfflineActions(
            coordinator: offline,
            queue: queue,
            documentId: id,
            showRemoveAction: false,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  static const _kindleMail = KindleMail();
  KindleSendJob? _kindleJob;
  bool _kindleOpening = false, _kindleDialogOpen = false;
  bool get _kindleAvailable =>
      _useNativeSettings && widget.documentsDirectory != null;

  Future<void> _showKindleJob(BuildContext location, KindleSendJob job) async {
    if (_kindleDialogOpen) return;
    _kindleDialogOpen = true;
    try {
      await showKindleSendDialog(
        location,
        job,
        onSend: () => unawaited(job.run()),
      );
    } finally {
      _kindleDialogOpen = false;
      if (mounted && !job.running && identical(_kindleJob, job)) {
        setState(() => _kindleJob = null);
        job.dispose();
      }
    }
  }

  Future<void> _sendToKindle(
    BuildContext location,
    LibraryEntry entry, {
    bool showReview = false,
  }) async {
    if (_kindleOpening || _kindleDialogOpen) return;
    if (_kindleJob case final previous? when previous.running) {
      await _showKindleJob(location, previous);
      return;
    }
    _kindleOpening = true;
    try {
      final settings = await _kindleMail.read();
      if (!mounted || !location.mounted) return;
      if (settings == null) {
        await _openSettings(category: SettingsCategory.accounts);
        return;
      }
      final localCover = entry.publication.coverUri;
      final job = KindleSendJob(
        title: volumeDisplayName(
          entry,
          includeSeries: true,
          includeVolumeTitle: true,
        ),
        author: entry.series.author,
        mail: _kindleMail,
        settings: settings,
        openDocument: (token) =>
            widget.openVolumeDocument?.call(entry.document.id, token) ??
            widget.openDocument(entry.document.id),
        cover: localCover?.scheme == 'file'
            ? () async {
                final file = File.fromUri(localCover!);
                try {
                  return await file.readAsBytes();
                } on FileSystemException {
                  return null;
                }
              }
            : null,
      );
      _kindleJob?.dispose();
      setState(() => _kindleJob = job);
      if (settings.options.background && !showReview) {
        unawaited(job.run());
      } else {
        await _showKindleJob(location, job);
      }
    } catch (_) {
      if (mounted) _showMessage('无法打开 Kindle 发送窗口，请检查本机钥匙串。');
    } finally {
      _kindleOpening = false;
    }
  }

  bool _editorialOpening = false;
  Future<void> _editEditorial(
    BuildContext location,
    LibraryEntry entry, {
    Future<void> Function(int page)? onJump,
    bool startInMetadata = false,
  }) async {
    final catalog = _catalog;
    if (_editorialOpening || catalog is! SqliteLibraryCatalog) return;
    _editorialOpening = true;
    try {
      final result = await openLibraryEditorial(
        location,
        catalog: catalog,
        entry: entry,
        openDocument: widget.preparations?.openRaw ?? widget.openDocument,
        startInMetadata: startInMetadata,
        suggestions: editorialSourceSuggestions(
          widget.sources?.discovery?.store.metadata(entry.series.id.value),
        ),
      );
      if (!mounted || !location.mounted) return;
      setState(() {});
      if (result?.pageIndex case final page?) {
        if (onJump != null) {
          await onJump(page);
        } else {
          await _openEntry(entry, targetPageIndex: page);
        }
      }
    } finally {
      _editorialOpening = false;
    }
  }

  bool _toggleVolumeRead(BuildContext context, LibraryEntry entry) {
    try {
      _catalog.setDocumentRead(entry.document.id, !entry.isRead);
      return true;
    } catch (_) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('阅读状态未能保存，请重试。')));
      return false;
    }
  }

  Future<void> _uploadImportedVolume(
    BuildContext context,
    LibraryEntry entry,
    DocumentReplica replica,
  ) async {
    final upload = widget.baiduImportUpload!;
    final id = entry.document.id;
    final destination = upload.target;
    if (destination == null ||
        !destination.enabled ||
        upload.jobs.any((job) => job.documentId == id)) {
      final sources = widget.sources;
      if (sources == null) {
        _showMessage('请先在设置中选择百度网盘上传目录。');
      } else {
        await showBaiduImportUploadPanel(context, upload, sources: sources);
      }
      return;
    }
    final confirmed = await cnConfirm(
      context,
      title: '上传到百度网盘？',
      message:
          '将「${volumeDisplayName(entry, includeSeries: true)}」上传到「${upload.accountLabel(destination.sourceId)} · ${destination.directory}」。',
      confirm: '加入上传队列',
    );
    if (!confirmed || !context.mounted) return;
    try {
      final currentReplicas = upload.replicas.replicasForDocument(id);
      final stillLocal = currentReplicas.any(
        (copy) =>
            copy.id == replica.id &&
            copy.location == replica.location &&
            copy.availability == DocumentAvailability.available,
      );
      final hasRemote =
          currentReplicas.any(
            (copy) => copy.kind == DocumentReplicaKind.remote,
          ) ||
          upload.catalog.documentsWithRemoteReferences([id]).isNotEmpty;
      final extension = p.extension(replica.location).toLowerCase();
      final originalName = entry.originLocations
          .where((path) => p.extension(path).toLowerCase() == extension)
          .firstOrNull;
      if (stillLocal &&
          !hasRemote &&
          upload.enqueue(
            id,
            replica.location,
            p.basename(
              originalName ??
                  '${entry.document.title ?? entry.publication.title}$extension',
            ),
            destination,
          )) {
        _showMessage('已加入百度网盘上传队列。', kind: CNNoticeKind.success);
        return;
      }
    } catch (_) {
      // The source or import can change while the confirmation is open.
    }
    _showMessage('未能加入上传队列，请检查当前文件与上传目录。', kind: CNNoticeKind.error);
  }

  bool get _canCropCovers =>
      _covers != null && widget.documentsDirectory != null;

  Future<void> _editSeriesFromList(SeriesId id) async {
    final current = _catalog.findSeries(id);
    if (current == null) return;
    final cover = widget.sources?.discovery?.store.metadata(
      id.value,
    )?['coverLocal'];
    if (await editSeries(
      context,
      _catalog,
      current,
      onlineCover: cover is String ? Uri.tryParse(cover) : null,
    )) {
      _refreshStorage();
    }
  }

  Future<void> _editEditionFromList(LibraryEntry entry) async {
    final current = _catalog.browseDocument(entry.document.id);
    if (current != null &&
        await editDocumentEdition(context, _catalog, current)) {
      _refreshStorage();
    }
  }

  Future<void> _renamePublication(
    LibraryEntry entry, {
    String? scopeNotice,
  }) async {
    final current = _catalog.browseDocument(entry.document.id);
    if (current == null) return;
    try {
      if (await editPublicationTitle(
            context,
            _catalog,
            current,
            scopeNotice: scopeNotice,
          ) &&
          mounted) {
        _refreshStorage();
      }
    } on Exception {
      if (mounted) _showMessage('卷名未能保存，请重试。');
    }
  }

  Future<bool> _renamePublications(
    List<LibraryEntry> entries, {
    String? scopeNotice,
  }) async {
    final saved = await editPublicationTitles(
      context,
      _catalog,
      entries: entries,
      scopeNotice: scopeNotice,
    );
    if (mounted && saved) _refreshStorage();
    return saved;
  }

  Future<bool> _cropPublications(
    List<LibraryEntry> entries, {
    String? scopeNotice,
  }) async {
    final covers = _covers;
    final documentsDirectory = widget.documentsDirectory;
    if (covers == null || documentsDirectory == null) return false;
    final result = await showBatchCoverCropDialog(
      context,
      catalog: _catalog,
      covers: covers,
      entries: entries,
      availableLocalDocuments: LibraryStorage(
        entries,
        offline: widget.offline,
      ).availableLocal,
      applicationSupport: Directory(p.dirname(documentsDirectory)),
      scopeNotice: scopeNotice,
    );
    if (result == null) return false;
    if (mounted && result.saved > 0) _refreshStorage();
    return result.saved > 0 && result.failed == 0 && !result.stopped;
  }

  Future<List<BookFilePath>> _loadFilePaths(LibraryEntry entry) =>
      loadBookFilePaths(
        entry,
        sources: _librarySourceRegistry,
        replicas: widget.offline?.replicas.replicasForDocument(
          entry.document.id,
        ),
      );

  void _saveSeriesCover(SeriesId id, Uri? coverUri) {
    saveSeriesCover(_catalog, id, coverUri);
    _refreshStorage();
  }

  void _resetBookCover(LibraryEntry entry) {
    _catalog.savePublicationCover(entry.publication.id, null);
    _refreshStorage();
  }

  Future<void> _cropCover(
    LibraryEntry entry, {
    SeriesSummary? series,
    String? scopeNotice,
  }) async {
    final covers = _covers;
    final documentsDirectory = widget.documentsDirectory;
    if (covers == null || documentsDirectory == null) return;
    final currentCover = series == null
        ? entry.publication.coverUri
        : seriesArtworkUri(series);
    final result = await showCoverCropDialog(
      context,
      title:
          series?.series.title ?? volumeDisplayName(entry, includeSeries: true),
      applicationSupport: Directory(p.dirname(documentsDirectory)),
      scopeNotice: scopeNotice,
      loadOriginal: () => readCoverCropSource(
        covers,
        entry.document.id,
        coverUri: currentCover,
      ),
      loadComicOriginal: currentCover?.scheme == 'file'
          ? () => readCoverCropSource(covers, entry.document.id)
          : null,
    );
    if (!mounted || result == null) return;
    if (series != null) {
      _saveSeriesCover(series.series.id, result);
    } else {
      final current = _catalog.browseDocument(entry.document.id);
      if (current == null) return;
      _catalog.savePublicationCover(current.publication.id, result);
      _refreshStorage();
    }
  }

  Future<void> _showSeries(
    SeriesSummary summary, {
    bool fullSeries = false,
  }) async {
    _cancelStartupRestore();
    final navigation = ++_navigation;
    final storageScope = !fullSeries && _storageShelf ? _filter : null;
    var repairingCovers = false;
    var fillingMangaTag = false;
    var fillingDirectoryEditions = false;
    var coverRefresh = 0;
    final backgrounds = switch (widget.documentsDirectory) {
      final directory? => SeriesBackgroundStore(
        Directory(p.dirname(directory)),
      ),
      null => null,
    };
    final backgroundUri = ValueNotifier<Uri?>(null);
    var backgroundClosed = false;
    var choosingBackground = false;
    if (backgrounds != null) {
      unawaited(
        backgrounds.load(summary.series.id).then((uri) {
          if (!backgroundClosed) backgroundUri.value = uri;
        }),
      );
    }
    _cancelReaderOpening();
    final route = PageRouteBuilder<({LibraryEntry entry, int? pageIndex})>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, animation, secondaryAnimation) => StatefulBuilder(
        builder: (context, refresh) => ListenableBuilder(
          listenable: Listenable.merge([
            widget.preparations,
            widget.sources?.discovery,
            _storageRevision,
            _appPreferences,
          ]),
          builder: (context, _) {
            final catalog = _catalog;
            final summaries = catalog is SqliteLibraryCatalog
                ? summarizeSeries(catalog.summariesForSeries(summary.series.id))
                : catalog.seriesSummaries;
            final fullSummary =
                summaries
                    .where((series) => series.series.id == summary.series.id)
                    .firstOrNull ??
                SeriesSummary(
                  series: summary.series,
                  publications: const [],
                  documents: const [],
                );
            final storage = LibraryStorage(
              fullSummary.documents,
              offline: widget.offline,
            );
            if (catalog is SqliteLibraryCatalog) {
              storage.remote.addAll(
                catalog.documentsWithRemoteReferences(
                  storage.imported.difference(storage.remote),
                ),
              );
            }
            final currentSummary = fullSeries
                ? fullSummary
                : _seriesForView(fullSummary, storage);
            final editionFilter =
                _seriesEditionFilters[summary.series.id] ??
                const SeriesEditionFilter.all();
            final volumeSummary = filterSeriesEdition(
              currentSummary,
              editionFilter,
            );
            final filteredPublications = volumeSummary.documents
                .map((entry) => entry.publication.id)
                .toSet();
            final hiddenVersionPublications = <PublicationId>{
              if (!editionFilter.isAll)
                for (final entry in fullSummary.documents)
                  if (filteredPublications.contains(entry.publication.id) &&
                      !editionFilter.matches(entry))
                    entry.publication.id,
            };
            String? sharedScopeNotice(
              Iterable<LibraryEntry> entries,
              String field,
            ) =>
                entries.any(
                  (entry) =>
                      hiddenVersionPublications.contains(entry.publication.id),
                )
                ? '同一卷册的其他版本也会使用此$field。'
                : null;
            final groupKey = (
              summary.series.id,
              _volumeSort,
              storageScope,
              storageScope == null ? null : _readingFilter,
              editionFilter,
            );
            Future<void> open(LibraryEntry entry, {int? pageIndex}) async {
              if (_shouldShowFileLocations(entry) &&
                  !await _showFileLocations(entry)) {
                return;
              }
              if (!context.mounted ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              Navigator.of(context).pop((entry: entry, pageIndex: pageIndex));
            }

            Future<void> openChapters(LibraryEntry? entry) async {
              final preparations = widget.preparations;
              final cancellable = preparations?.openRawCancellable;
              final selected = await showSeriesChapters(
                context,
                summary: currentSummary,
                initialEditionScope: volumeSummary,
                initialVolume: entry,
                loader: SeriesChapterLoader(
                  catalog: catalog,
                  opener: widget.chapterOpener?.call(),
                  openDocument: preparations?.openRaw ?? widget.openDocument,
                  openVolumeDocument: cancellable != null
                      ? (id, token) => cancellable(id, cancellation: token)
                      : preparations == null
                      ? widget.openVolumeDocument
                      : null,
                ),
              );
              if (selected != null &&
                  context.mounted &&
                  ModalRoute.of(context)?.isCurrent == true) {
                await open(selected.entry, pageIndex: selected.pageIndex);
              }
            }

            return _SeriesDetailScreen(
              onBrowseAuthor: _openAuthor,
              personalActivity: _seriesActivity(fullSummary),
              downloadAction: (entry) =>
                  _bookDownloadAction(context, entry, storage),
              onSendToKindle: _kindleAvailable
                  ? (entry) => _sendToKindle(context, entry)
                  : null,
              onReviewVolume: _reviewPublication,
              onRemarkVolume: _remarkPublication,
              onFolderSettingsVolume: _entryFolderSettings,
              onRenameVolume: (entry) => _renamePublication(
                entry,
                scopeNotice: sharedScopeNotice([entry], '卷名'),
              ),
              onEditEditorial: _catalog is SqliteLibraryCatalog
                  ? (entry) => _editEditorial(
                      context,
                      entry,
                      onJump: (page) => open(entry, pageIndex: page),
                    )
                  : null,
              onRenameVolumes: (entries) => _renamePublications(
                entries,
                scopeNotice: sharedScopeNotice(entries, '卷名'),
              ),
              onCropVolumes: _canCropCovers
                  ? (entries) => _cropPublications(
                      entries,
                      scopeNotice: sharedScopeNotice(entries, '封面'),
                    )
                  : null,
              loadFilePaths: _loadFilePaths,
              onChooseSeriesCover: fullSummary.documents.isEmpty
                  ? null
                  : () async {
                      final choice = await chooseSeriesCover(
                        context,
                        summary: fullSummary,
                        covers: _covers,
                        applicationSupport: switch (widget.documentsDirectory) {
                          final directory? => Directory(p.dirname(directory)),
                          null => null,
                        },
                      );
                      if (context.mounted && choice != null) {
                        _saveSeriesCover(fullSummary.series.id, choice.uri);
                      }
                    },
              background: backgroundUri,
              onManageSeriesBackground: backgrounds == null
                  ? null
                  : () async {
                      if (choosingBackground) return;
                      choosingBackground = true;
                      try {
                        final choice = await chooseSeriesBackground(
                          context,
                          seriesId: fullSummary.series.id,
                          title: fullSummary.series.title,
                          store: backgrounds,
                          currentBackground: backgroundUri.value,
                        );
                        if (!backgroundClosed && choice != null) {
                          backgroundUri.value = choice.uri;
                        }
                      } finally {
                        choosingBackground = false;
                      }
                    },
              onCropSeriesCover:
                  _canCropCovers && fullSummary.publications.isNotEmpty
                  ? () => _cropCover(
                      seriesCoverEntry(fullSummary),
                      series: fullSummary,
                    )
                  : null,
              onResetSeriesCover: fullSummary.series.coverUri == null
                  ? null
                  : () => _saveSeriesCover(fullSummary.series.id, null),
              onCropBookCover: _canCropCovers
                  ? (entry) => _cropCover(
                      entry,
                      scopeNotice: sharedScopeNotice([entry], '封面'),
                    )
                  : null,
              onResetBookCover: _resetBookCover,
              openMetadataDocument: widget.openDocument,
              loadMetadata: _bookMetadata.load,
              onShowChapters:
                  volumeSummary.documents.any(supportsSeriesChapters)
                  ? openChapters
                  : null,
              wantToRead: _catalog.wantToReadSeriesIds.contains(
                summary.series.id,
              ),
              onToggleWantToRead: () {
                _toggleWantToRead(summary.series.id);
                refresh(() {});
              },
              storageScope: storageScope,
              storage: storage,
              onUpload: widget.baiduImportUpload == null
                  ? null
                  : (entry, replica) =>
                        _uploadImportedVolume(context, entry, replica),
              onRemoveLocal: _localRemoval == null ? null : _removeLocal,
              onRemoveDownload: widget.offline == null ? null : _removeDownload,
              onPermanentlyDelete: _catalog is SqliteLibraryCatalog
                  ? _permanentlyDelete
                  : null,
              remoteRelocationAction: _remoteRelocationAction,
              discovery: widget.sources?.discovery,
              relatedLinks: widget.buildSeriesRelatedLinks?.call(
                summary.series.id,
              ),
              appPreferences: _appPreferences,
              sort: _volumeSort,
              onSort: (value) => refresh(() => _volumeSort = value),
              volumeGroupAnchor: _volumeGroupAnchors[groupKey],
              onVolumeGroupChanged: (anchor) =>
                  refresh(() => _volumeGroupAnchors[groupKey] = anchor),
              editionFilter: editionFilter,
              hiddenVersionPublications: hiddenVersionPublications,
              onEditionFilterChanged: (filter) => refresh(
                () => _seriesEditionFilters[summary.series.id] = filter,
              ),
              summary: currentSummary,
              filteredDocuments: volumeSummary.documents,
              fileAvailability: _fileAvailability,
              resourceOverview: SeriesResourceOverview(
                fullSummary.documents,
                availableLocalDocuments: storage.availableLocal,
              ),
              onEdit: () async {
                final current = _catalog.findSeries(summary.series.id);
                if (current == null) return;
                if (await editSeries(
                      context,
                      _catalog,
                      current,
                      onlineCover: Uri.tryParse(
                        widget.sources?.discovery?.store.metadata(
                                  current.id.value,
                                )?['coverLocal']
                                as String? ??
                            '',
                      ),
                    ) &&
                    context.mounted) {
                  refresh(() {});
                }
              },
              onBookShelves: (entry) async {
                await _editBookShelves(entry);
                if (context.mounted) refresh(() {});
              },
              onToggleRead: (entry) {
                if (_toggleVolumeRead(context, entry)) refresh(() {});
              },
              onEdition: (entry) async {
                if (await editDocumentEdition(context, _catalog, entry) &&
                    context.mounted) {
                  refresh(() {});
                }
              },
              onBatchEdition: volumeSummary.documents.isEmpty
                  ? null
                  : (currentGroup) async {
                      final entries = [...volumeSummary.documents]
                        ..sort(
                          (a, b) => _compareSeriesVolumes(
                            _VolumeSort.numberAscending,
                            a,
                            b,
                          ),
                        );
                      if (await editDocumentEditions(
                            context,
                            _catalog,
                            entries: entries,
                            currentGroup: currentGroup,
                            scopeLabel: [
                              ?storageScope,
                              if (!editionFilter.isAll) editionFilter.label,
                              if (storageScope == null && editionFilter.isAll)
                                '全系列',
                            ].join(' · '),
                          ) &&
                          context.mounted) {
                        refresh(() {});
                      }
                    },
              onMove: (entry) async {
                if (await moveToSeries(context, _catalog, entry) &&
                    context.mounted) {
                  Navigator.of(context).pop();
                }
              },
              covers: _covers,
              coverRefresh: coverRefresh,
              repairingCovers: repairingCovers,
              onRepairCovers: widget.preparations?.covers == null
                  ? null
                  : () async {
                      if (repairingCovers) return;
                      refresh(() => repairingCovers = true);
                      final result = await widget.preparations!.repairCovers(
                        fullSummary.documents.map((entry) => entry.document.id),
                      );
                      if (!context.mounted) return;
                      refresh(() {
                        repairingCovers = false;
                        coverRefresh++;
                      });
                      _showMessage(
                        '卷册封面已就绪 ${result.ready} 张'
                        '${result.failed == 0 ? '' : ' · ${result.failed} 张未能取得'}',
                      );
                    },
              fillingMangaTag: fillingMangaTag,
              fillingDirectoryEditions: fillingDirectoryEditions,
              onFillDirectoryEditions: fullSummary.documents.isEmpty
                  ? null
                  : () async {
                      if (fillingDirectoryEditions) return;
                      refresh(() => fillingDirectoryEditions = true);
                      try {
                        await _fillDirectoryEditions(
                          fullSummary.documents.map(
                            (entry) => entry.document.id,
                          ),
                        );
                      } finally {
                        if (context.mounted) {
                          refresh(() => fillingDirectoryEditions = false);
                        }
                      }
                    },
              onFillMangaTag: widget.preparations?.readMangaTagMetadata == null
                  ? null
                  : () async {
                      if (fillingMangaTag) return;
                      refresh(() => fillingMangaTag = true);
                      try {
                        final result = await widget.preparations!
                            .fillMangaTagMetadata(
                              fullSummary.documents.map(
                                (entry) => entry.document.id,
                              ),
                            );
                        if (context.mounted) {
                          _showMessage(
                            '补齐 ${result.updated} 卷 · 无需更新 ${result.unchanged} 卷'
                            ' · 无可用侧车 ${result.missing} 卷 · 失败 ${result.failed} 卷',
                          );
                        }
                      } finally {
                        if (context.mounted) {
                          refresh(() => fillingMangaTag = false);
                        }
                      }
                    },
              fullSeries: fullSeries,
              offline: widget.offline,
              downloadQueue: widget.downloadQueue,
              canQueueVolume: (entry) =>
                  !entry.isSyncedOnly &&
                  supportsQueuedDownload(entry.document.format) &&
                  storage.remote.contains(entry.document.id) &&
                  !storage.availableLocal.contains(entry.document.id),
              canRemoveVolume: (entry) =>
                  storage.downloaded.contains(entry.document.id),
              onQueueVolumes: widget.downloadQueue == null
                  ? null
                  : (entries) => _queueSelectedVolumes(
                      context,
                      widget.downloadQueue!,
                      entries,
                    ),
              onRemoveVolumes: widget.offline == null
                  ? null
                  : (entries) => _removeSelectedDownloads(
                      context,
                      widget.offline!,
                      entries,
                    ),
              onOpen: open,
              onContinue: currentSummary.lastRead == null
                  ? null
                  : () => open(currentSummary.lastRead!),
              shelves: _catalog.shelves,
              seriesShelves: [
                for (final shelf in _catalog.shelves)
                  if (_catalog
                      .seriesOnShelf(shelf.id)
                      .any((series) => series.id == summary.series.id))
                    shelf.id,
              ],
              onToggleShelf: (shelfId) {
                final seriesId = summary.series.id;
                try {
                  final included = _catalog
                      .seriesOnShelf(shelfId)
                      .any((series) => series.id == seriesId);
                  _catalog.updateShelfMembership(
                    shelfId,
                    series: [seriesId],
                    included: !included,
                  );
                  refresh(() {});
                } catch (_) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('书架操作失败，请重试。')));
                }
              },
              onCreateShelf: () async {
                await _createShelf(
                  dialogContext: context,
                  initialSeries: summary.series.id,
                );
                if (context.mounted) refresh(() {});
              },
            );
          },
        ),
      ),
    );
    _seriesRoute = route;
    ({LibraryEntry entry, int? pageIndex})? selected;
    try {
      selected = await Navigator.of(context).push(route);
    } finally {
      backgroundClosed = true;
      backgroundUri.dispose();
      await backgrounds?.dispose();
      if (identical(_seriesRoute, route)) _seriesRoute = null;
    }
    if (selected != null && mounted && navigation == _navigation) {
      await _openEntry(selected.entry, targetPageIndex: selected.pageIndex);
    }
    if (mounted) setState(() {});
  }

  Future<void> _createShelf({
    BuildContext? dialogContext,
    SeriesId? initialSeries,
  }) async {
    _cancelStartupRestore();
    final formContext = dialogContext ?? context;
    final formKey = GlobalKey<FormState>();
    var title = '';
    if (CNNativeForms.available) {
      final values = await CNNativeForms.show(
        title: '新建书架',
        inlineTitle: true,
        submit: '创建',
        fields: [
          {
            'id': 'title',
            'label': '书架名称',
            'required': true,
            'placeholder': '例如：想读的漫画',
          },
        ],
      );
      title = values?['title'] as String? ?? '';
    } else {
      await showDialog<void>(
        context: formContext,
        builder: (context) {
          return CNDialog(
            title: const Text('新建书架'),
            content: Form(
              key: formKey,
              child: TextFormField(
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '书架名称',
                  hintText: '例如：想读的漫画',
                ),
                validator: (value) =>
                    value == null || value.trim().isEmpty ? '请输入书架名称' : null,
                onSaved: (value) => title = value?.trim() ?? '',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  formKey.currentState!.save();
                  Navigator.pop(context);
                },
                child: const Text('创建'),
              ),
            ],
          );
        },
      );
    }
    if (title.trim().isEmpty || !mounted || !formContext.mounted) return;
    final now = DateTime.now().toUtc();
    final shelf = Shelf(
      id: ShelfId('shelf-${now.microsecondsSinceEpoch}'),
      title: title.trim(),
      sortOrder:
          _catalog.shelves.fold<int>(
            -1,
            (max, shelf) => shelf.sortOrder > max ? shelf.sortOrder : max,
          ) +
          1,
      createdAt: now,
    );
    try {
      _catalog.saveShelf(shelf, initialSeries: initialSeries);
    } catch (_) {
      ScaffoldMessenger.of(
        formContext,
      ).showSnackBar(const SnackBar(content: Text('新建书架失败，请重试。')));
      return;
    }
    if (initialSeries == null) _selectSection('shelf:${shelf.id.value}');
  }

  Future<void> _addPublication() async {
    _cancelStartupRestore();
    _PublicationDraft? draft;
    if (CNNativeForms.available) {
      final data = await CNNativeForms.show(
        title: '添加条目',
        submit: '添加到书库',
        message: '建立书目信息；阅读漫画请使用“导入漫画”。',
        fields: [
          {'id': 'series', 'label': '系列名称', 'required': true},
          {'id': 'title', 'label': '卷册名称', 'required': true},
          {'id': 'author', 'label': '作者（可选）'},
          {'id': 'pages', 'label': '页数', 'value': '1', 'positiveInteger': true},
          {
            'id': 'format',
            'label': '格式',
            'value': 'cbz',
            'options': [
              for (final format in DocumentFormat.values)
                {'value': format.name, 'label': format.name.toUpperCase()},
            ],
          },
        ],
      );
      if (data != null) {
        draft = _PublicationDraft(
          series: data['series'] as String,
          title: data['title'] as String,
          author: data['author'] as String,
          pageCount: int.parse(data['pages'] as String),
          format: DocumentFormat.values.byName(data['format'] as String),
        );
      }
    } else {
      draft = await showDialog<_PublicationDraft>(
        context: context,
        builder: (_) => const _AddPublicationDialog(),
      );
    }
    final values = draft;
    if (values == null) return;

    final now = DateTime.now().toUtc();
    final matchingEntries = _catalog.entries.where(
      (entry) =>
          entry.series.title.toLowerCase() == values.series.toLowerCase(),
    );
    final series = matchingEntries.isEmpty
        ? Series(
            id: SeriesId('series-${now.microsecondsSinceEpoch}'),
            title: values.series,
            author: values.author.isEmpty ? null : values.author,
          )
        : matchingEntries.first.series;
    final publicationId = PublicationId(
      'publication-${now.microsecondsSinceEpoch}',
    );
    _catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: publicationId,
          seriesId: series.id,
          title: values.title,
        ),
        document: Document(
          id: DocumentId('document-${now.microsecondsSinceEpoch}'),
          format: values.format,
          title: values.title,
          pageCount: values.pageCount,
          createdAt: now,
        ),
      ),
    );
    _selectSection('全部');
  }

  LocalComicImporter _localImporter({bool temporarySources = false}) =>
      LocalComicImporter(
        catalog: _catalog,
        directory: widget.documentsDirectory!,
        replicaStore: widget.offline?.replicas,
        covers: _covers,
        importCopy: widget.importCbz,
        copyFile: temporarySources ? null : _localFiles.copyFile,
        listDirectory: _localFiles.listDirectory,
        onMetadata: _bookMetadata.remember,
        temporarySources: temporarySources,
      );

  void _rememberImportedFolders(LocalComicImporter importer) {
    if (importer.importedOrigins.isEmpty) return;
    try {
      _readerPreferences.rememberDocumentFolders({
        for (final entry in importer.importedOrigins.entries)
          entry.key: FolderLocation.local(p.dirname(entry.value)),
      });
    } catch (_) {
      _showMessage('漫画已导入，文件夹阅读设置未能保存。');
    }
  }

  Future<void> _folderSettings(String path) async {
    await editFolderSettings(
      context,
      _readerPreferences,
      FolderLocation.local(path),
    );
  }

  String? _referenceLease(LocalFileSelection selection) =>
      Theme.of(context).platform == TargetPlatform.iOS && selection.canReference
      ? selection.lease
      : null;

  Future<LibraryEntry?> _readableLocalImport(String path) async {
    if (widget.documentsDirectory == null) return null;
    final importer = _localImporter();
    final id = importer.knownPaths[normalizedLocalComicPath(path)];
    if (id == null || !await importer.isReadable(id)) return null;
    return _catalog.browseDocument(id);
  }

  Future<void> _importFolder() async {
    if (_importingLocal) return;
    _cancelStartupRestore();
    LocalFileSelection? selection;
    _importingLocal = true;
    try {
      selection = await _localFiles.pick(folder: true);
      if (selection == null || !mounted) return;
      await _importBatch(
        folder: selection.paths.single,
        referenceLease: _referenceLease(selection),
      );
    } catch (_) {
      if (mounted) _showMessage('无法打开本地文件夹，请重新选择并检查访问权限。');
    } finally {
      if (selection != null) await _localFiles.release(selection);
      _importingLocal = false;
    }
  }

  Future<void> _importBatch({
    String? folder,
    List<String> files = const [],
    String? referenceLease,
    bool temporarySources = false,
  }) async {
    if (widget.documentsDirectory == null) {
      _showMessage('当前预览未配置漫画存储位置');
      return;
    }
    final importer = _localImporter(temporarySources: temporarySources);
    await showLocalImportDialog(
      context,
      importer: importer,
      folder: folder,
      files: files,
      referenceLease: referenceLease,
      onChanged: () {
        if (mounted) _refreshStorage();
      },
      onFolderSettings: temporarySources ? null : _folderSettings,
    );
    _rememberImportedFolders(importer);
    if (mounted) _refreshStorage();
  }

  Future<void> _receiveFromComputer() async {
    if (_importingLocal || widget.documentsDirectory == null) return;
    _cancelStartupRestore();
    _importingLocal = true;
    try {
      await showIPadComputerImport(
        context,
        onReview: (files) => _importBatch(files: files, temporarySources: true),
      );
    } finally {
      _importingLocal = false;
    }
  }

  Future<void> _openExternalFiles(LocalFileSelection selection) async {
    _cancelStartupRestore();
    if (!mounted || _importingLocal) {
      if (mounted) _showMessage('请完成当前导入，再打开这批文件。');
      return;
    }
    _importingLocal = true;
    var mode = LocalImportMode.copy;
    try {
      if (!await _leaveForSource() || !mounted) return;
      final referenceLease = _referenceLease(selection);
      if (selection.paths.length == 1 &&
          await Directory(selection.paths.single).exists()) {
        if (!mounted) return;
        await _importBatch(
          folder: selection.paths.single,
          referenceLease: referenceLease,
        );
      } else {
        if (!mounted) return;
        final files = selection.paths.where(isLocalComicPath).toList();
        if (files.length == 1) {
          final path = files.single;
          var entry = referenceLease == null
              ? null
              : await _readableLocalImport(path);
          if (!mounted) return;
          if (entry == null) {
            if (referenceLease != null) {
              final chosen = await chooseLocalImportMode(
                context,
                filename: p.basename(path),
              );
              if (chosen == null || !mounted) return;
              mode = chosen;
            }
            entry = (await _importSingle(
              path,
              mode: mode,
              selectionLease: referenceLease,
            ))?.entry;
          }
          if (entry != null && mounted) {
            final shown = Completer<void>();
            final closed = _openEntry(entry, onReaderShown: shown.complete);
            // Release the native selection and let the next Finder request
            // navigate once this reader is presented. Its own future still
            // owns document cleanup until the reader closes.
            await Future.any([shown.future, closed]);
          }
        } else if (files.isNotEmpty) {
          await _importBatch(files: files, referenceLease: referenceLease);
        }
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          mode == LocalImportMode.reference
              ? _referenceImportMessage(error)
              : '无法打开所选漫画，请检查文件是否完整及访问权限。',
        );
      }
    } finally {
      _importingLocal = false;
    }
  }

  Future<void> _importCbz({DocumentId? reattachTo}) async {
    if (_importingLocal) return;
    _cancelStartupRestore();
    _importingLocal = true;
    LocalFileSelection? selection;
    var mode = LocalImportMode.copy;
    try {
      if (widget.selectCbzPath != null) {
        final path = await widget.selectCbzPath!();
        if (path != null) selection = LocalFileSelection([path]);
      } else {
        selection = await _localFiles.pick();
      }
      if (selection == null || !mounted) return;
      final referenceLease = _referenceLease(selection);
      final files = selection.paths.where(isLocalComicPath).toList();
      if (files.isEmpty) {
        _showMessage('请选择 CBZ、PDF、图片 EPUB 或 MOBI 漫画文件。');
        return;
      }
      if (reattachTo != null && files.length != 1) {
        _showMessage('重新关联文件时，请只选择一本漫画。');
        return;
      }
      if (files.length > 1) {
        await _importBatch(files: files, referenceLease: referenceLease);
        return;
      }
      final path = files.single;
      final previousReplica = reattachTo == null
          ? null
          : _catalog.browseDocument(reattachTo)?.replica;
      final wasReference =
          previousReplica != null &&
          IPadOriginalFiles.isReference(previousReplica.location);
      if (referenceLease != null) {
        final chosen = await chooseLocalImportMode(
          context,
          filename: p.basename(path),
          initial: wasReference
              ? LocalImportMode.reference
              : LocalImportMode.copy,
        );
        if (chosen == null || !mounted) return;
        mode = chosen;
      } else if (wasReference &&
          Theme.of(context).platform == TargetPlatform.iOS) {
        final copy = await cnConfirm(
          context,
          title: '复制到漫笺？',
          message: '所选位置未提供可保存的文件授权。复制后，这本漫画可在漫笺中离线阅读。',
          confirm: '复制到漫笺',
        );
        if (!copy || !mounted) return;
      }
      await _importSingle(
        path,
        reattachTo: reattachTo,
        offerUpload: true,
        mode: mode,
        selectionLease: referenceLease,
      );
    } catch (error) {
      if (mounted) {
        _showMessage(
          mode == LocalImportMode.reference
              ? _referenceImportMessage(error)
              : error is ComicDocumentException
              ? error.message
              : '导入未完成，请检查文件、权限和剩余空间。',
        );
      }
    } finally {
      if (selection != null) await _localFiles.release(selection);
      _importingLocal = false;
    }
  }

  Future<LocalComicImportResult?> _importSingle(
    String path, {
    DocumentId? reattachTo,
    bool offerUpload = false,
    LocalImportMode mode = LocalImportMode.copy,
    String? selectionLease,
  }) async {
    if (widget.documentsDirectory == null) {
      _showMessage('当前预览未配置漫画存储位置');
      return null;
    }
    final upload = widget.baiduImportUpload;
    final destination =
        offerUpload && reattachTo == null && mode == LocalImportMode.copy
        ? upload?.target
        : null;
    var uploadAfterImport = false;
    if (destination != null && destination.enabled) {
      final choice = await chooseUploadForImport(
        context,
        name: p.basename(path),
        account: upload!.accountLabel(destination.sourceId),
        directory: destination.directory,
      );
      if (choice == null || !mounted) return null;
      uploadAfterImport = choice;
    }
    final importer = _localImporter();
    final result = await importer.importFile(
      path,
      reattachTo: reattachTo,
      mode: mode,
      selectionLease: selectionLease,
    );
    _rememberImportedFolders(importer);
    if (!mounted) return result;
    if (reattachTo == null) _selectSection('全部');
    _refreshStorage();
    String? message;
    if (uploadAfterImport) {
      try {
        if (upload!.enqueue(
          result.entry.document.id,
          result.entry.replica!.location,
          p.basename(path),
          destination!,
        )) {
          message = '已加入百度网盘上传队列。';
        }
      } catch (_) {
        message = '未能加入上传队列，本机导入已保存。';
      }
    }
    _showMessage(
      message ??
          (result.existing
              ? '这本漫画已在书库中。'
              : '已导入 ${volumeDisplayName(result.entry, includeSeries: true)} · ${result.entry.document.pageCount} 页'),
    );
    return result;
  }

  String _referenceImportMessage(Object error) => switch (error) {
    ComicDocumentException() => error.message,
    SourceException() || DocumentCapabilityException() => sourceMessage(error),
    _ => '无法直接读取所选原文件，请检查文件位置和访问权限。',
  };

  NoteAttachments? get _noteAttachments => widget.documentsDirectory == null
      ? null
      : NoteAttachments(
          p.join(p.dirname(widget.documentsDirectory!), 'note-attachments'),
        );

  LibraryFileAvailability _fileAvailability(LibraryEntry entry) {
    final isConnected = _librarySourceRegistry?.contains;
    final preferred = libraryFileAvailability(entry, isConnected: isConnected);
    final store = widget.offline?.replicas;
    if (store == null ||
        (entry.replica != null &&
            preferred == LibraryFileAvailability.readable)) {
      return preferred;
    }
    return libraryFileAvailability(
      entry,
      replicas: store.replicasForDocument(entry.document.id),
      isConnected: isConnected,
    );
  }

  bool _shouldShowFileLocations(LibraryEntry entry) =>
      OnlineCatalogService.maybeOf(_catalog)?.ownsDocument(entry.document.id) !=
          true &&
      _fileAvailability(entry) != LibraryFileAvailability.readable &&
      !_canRelocateMissingRemote(entry);

  BrowseSourceInfo? _reauthorizableSource(LibraryEntry entry) {
    final sources = widget.sources;
    if (widget.onReconnectSource == null || sources == null) return null;
    final replicas = widget.offline?.replicas.replicasForDocument(
      entry.document.id,
    );
    final available = (replicas ?? [?entry.replica]).where(
      (replica) => replica.availability == DocumentAvailability.available,
    );
    if (available.any(
      (replica) => replica.kind != DocumentReplicaKind.remote,
    )) {
      return null;
    }
    final accounts = available.map((replica) => replica.sourceId).toSet();
    if (accounts.length != 1) return null;
    return sources.sources.where((source) {
      return source.id == accounts.single &&
          (source.providerId == 'baidu' || source.providerId == '115');
    }).firstOrNull;
  }

  Future<bool> _renewSource(
    SourceId id, {
    required bool Function() isCurrent,
  }) async {
    final registry = _librarySourceRegistry;
    final reconnect = widget.onReconnectSource;
    if (registry == null || reconnect == null || !isCurrent()) return false;
    final previous = registry.contains(id) ? registry.require(id) : null;
    await reconnect(id);
    return isCurrent() &&
        registry.contains(id) &&
        !identical(previous, registry.require(id));
  }

  Future<bool> _showFileLocations(LibraryEntry entry) async {
    final catalog = _catalog;
    final sources = widget.sources;
    final navigation = _navigation;
    bool isCurrent() => mounted && navigation == _navigation;
    final recoveryChoices = catalog is SqliteLibraryCatalog && sources != null
        ? localQuarkVolumeRecoveryChoices(entry, catalog, sources)
        : const <BrowseSourceInfo>[];
    final availability = _fileAvailability(entry);
    final reconnectSource = availability == LibraryFileAvailability.disconnected
        ? _reauthorizableSource(entry)
        : null;
    final selected = await showLibraryFileLocations(
      context,
      entry,
      availability: availability,
      canRecoverQuark: recoveryChoices.isNotEmpty,
      reconnectAccount: reconnectSource?.name,
      canSelectFile:
          catalog is SqliteLibraryCatalog &&
          widget.documentsDirectory != null &&
          canSyncReadingProgress((
            format: entry.document.format.name,
            fingerprint: entry.document.fingerprint ?? '',
            pageCount: entry.document.pageCount,
          )),
    );
    if (!mounted || !isCurrent()) return false;
    if (selected == LibraryFileLocationAction.selectLocal) {
      await _importCbz(reattachTo: entry.document.id);
    } else if (selected == LibraryFileLocationAction.recoverQuark &&
        catalog is SqliteLibraryCatalog &&
        sources != null) {
      final recovered = await offerLocalQuarkVolumeRecovery(
        context,
        entry: entry,
        catalog: catalog,
        sources: sources,
        choices: recoveryChoices,
        isCurrent: isCurrent,
      );
      if (recovered && isCurrent()) _showMessage('已恢复此卷，可以继续阅读。');
    } else if (selected == LibraryFileLocationAction.renewAuthorization &&
        reconnectSource != null) {
      return _renewSource(reconnectSource.id, isCurrent: isCurrent);
    }
    return false;
  }

  bool _canRelocateMissingRemote(LibraryEntry entry) =>
      canRelocateMissingRemote(entry, _catalog, widget.sources);

  List<DocumentReplica> _remoteRelocationReplicas(LibraryEntry entry) {
    final catalog = _catalog;
    final sources = widget.sources;
    if (catalog is! SqliteLibraryCatalog || sources == null) return const [];
    final replicas = widget.offline?.replicas.replicasForDocument(
      entry.document.id,
    );
    return [
      for (final replica in replicas ?? [?entry.replica])
        if (canManuallyRelocateRemote(
          entry,
          catalog,
          sources,
          replica: replica,
        ))
          replica,
    ];
  }

  RemoteFileRelocationAction? _remoteRelocationAction(LibraryEntry entry) {
    final replicas = _remoteRelocationReplicas(entry);
    if (replicas.isEmpty) return null;
    final registry = widget.sources!.registry;
    final providers = {
      for (final replica in replicas)
        registry.require(replica.sourceId) is QuarkStorageSource
            ? '夸克网盘'
            : '百度网盘',
    };
    final label = providers.length == 1 ? providers.single : '网盘';
    return (
      label: '更换$label来源…',
      run: () => unawaited(_relocateRemote(entry.document.id)),
    );
  }

  Future<void> _relocateRemote(DocumentId id) async {
    final catalog = _catalog;
    final sources = widget.sources;
    if (catalog is! SqliteLibraryCatalog || sources == null) return;
    final entry = catalog.browseDocument(id);
    if (entry == null) return;
    final replicas = _remoteRelocationReplicas(entry);
    if (replicas.isEmpty) return;
    final navigation = _navigation;
    bool isCurrent() => mounted && navigation == _navigation;
    final replica = replicas.length == 1
        ? replicas.single
        : await showDialog<DocumentReplica>(
            context: context,
            builder: (context) => CNDialog(
              title: const Text('选择要更换的网盘来源'),
              content: SizedBox(
                width: 420,
                height: (replicas.length * 72.0).clamp(0.0, 320.0),
                child: ListView(
                  primary: false,
                  children: [
                    for (final replica in replicas)
                      ListTile(
                        title: Text(
                          sources.sources
                                  .where(
                                    (source) => source.id == replica.sourceId,
                                  )
                                  .firstOrNull
                                  ?.name ??
                              '网盘来源',
                        ),
                        subtitle: Text(replica.location),
                        onTap: () => Navigator.pop(context, replica),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
              ],
            ),
          );
    if (replica == null || !mounted || navigation != _navigation) return;
    final changed = await chooseRemoteFileRelocation(
      context,
      entry: entry,
      catalog: catalog,
      sources: sources,
      replica: replica,
      isCurrent: isCurrent,
    );
    if (changed && isCurrent()) _showMessage('已更换网盘来源。');
  }

  Future<bool?> _offerDownloadAfterRangeFailure(
    BuildContext context,
    Document document, {
    required bool Function() isCurrent,
  }) async {
    final queue = widget.downloadQueue;
    if (queue == null ||
        !const {
          DocumentFormat.cbz,
          DocumentFormat.epub,
        }.contains(document.format)) {
      return null;
    }
    final offline = queue.offline;
    List<DocumentReplica> availableDownloads() => [
      for (final replica in offline.remoteCandidates(document.id))
        if (offline.registry.contains(replica.sourceId) &&
            offline.registry.require(replica.sourceId) is DownloadStorageSource)
          replica,
    ];
    if (availableDownloads().isEmpty) return null;
    final confirmed = await cnConfirm(
      context,
      title: '此文件暂时无法在线读取',
      message: '来源不支持分段读取。可以下载整册后在本机阅读。',
      confirm: '加入下载队列',
    );
    if (!confirmed || !context.mounted || !isCurrent()) return false;
    final candidates = availableDownloads();
    final source = await chooseDownloadSource(context, queue, candidates);
    if (!context.mounted || !isCurrent()) return false;
    if (source == null && candidates.isNotEmpty) return false;
    final results = <DownloadEnqueueResult>[];
    String? failure;
    try {
      if (!availableDownloads().any((replica) => replica.id == source)) {
        throw const OfflineException('sourceUnavailable');
      }
      results.add(queue.enqueue(document.id, sourceReplica: source));
    } on OfflineException catch (error) {
      failure = error.code;
    }
    finishDownloadEnqueue(context, queue, results, failure: failure);
    return false;
  }

  Future<void> _openOnlineCatalogs() async {
    final online = OnlineCatalogService.maybeOf(_catalog);
    if (online == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OnlineCatalogScreen(
          service: online,
          onDownloads: _openDownloadQueue,
          onRead: (request) async {
            final entry = _catalog.browseDocument(request.documentId);
            if (mounted && entry != null) {
              await _openEntry(entry, targetPageIndex: request.pageIndex);
            }
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openEntry(
    LibraryEntry entry, {
    Annotation? targetAnnotation,
    PageId? targetPageId,
    int? targetPageIndex,
    bool lookupOnly = false,
    bool fromStart = false,
    bool restoreAtStartup = false,
    VoidCallback? onReaderShown,
  }) async {
    if (!restoreAtStartup) _cancelStartupRestore();
    final unsupported = DocumentCapabilities.all.unavailableReason(
      entry.document.format,
    );
    if (unsupported != null) {
      if (!restoreAtStartup) _showMessage(unsupported);
      return;
    }
    if (_shouldShowFileLocations(entry)) {
      if (!await _showFileLocations(entry) || !mounted) return;
    }
    final navigation = ++_navigation;
    _cancelReaderOpening();
    final request = _openingRequest = CancellationController();
    if (restoreAtStartup) _startupRestoreNavigation = navigation;
    Future<bool> Function()? closeForSource;
    DocumentId? catalogNewVersion;
    var readerShown = false;
    final preparations = widget.preparations;
    await ReaderLauncher(
      preferences: _readerPreferences,
      appPreferences: _appPreferences,
      readingStatistics: _readingStatistics,
      catalog: _catalog,
      annotationStore: widget.annotationStore,
      attachments: _noteAttachments,
      openDocument: widget.openDocument,
      openVolumeDocument: widget.openVolumeDocument,
      openMobiByPage: preparations?.openPreview == null
          ? null
          : (id, {cancellation}) => preparations!.open(
              id,
              cancellation: cancellation,
              readMobiByPage: true,
            ),
    ).open(
      context,
      entry.document.id,
      openingCancellation: request,
      onReaderShown: () {
        readerShown = true;
        if (identical(_openingRequest, request)) _openingRequest = null;
        onReaderShown?.call();
      },
      targetAnnotation: targetAnnotation,
      targetPageId: targetPageId,
      targetPageIndex: targetPageIndex,
      lookupOnly: lookupOnly,
      fromStart: fromStart,
      onReturnHome: () {
        if (mounted) unawaited(_selectSection('主页'));
      },
      onUnavailableFile: (entry) async {
        await _showFileLocations(entry);
      },
      onOpenFailure: (context, entry, error) async {
        // Failed automatic recovery leaves the library usable. Once the
        // reader is shown, later user-initiated volume changes keep recovery.
        if (_startupRestoreNavigation == navigation) return false;
        bool isCurrent() => mounted && navigation == _navigation;
        final online = OnlineCatalogService.maybeOf(_catalog);
        if (online?.ownsDocument(entry.document.id) == true &&
            isCatalogContentChanged(error)) {
          if (readerShown) {
            // A failed in-reader volume switch keeps the current reader and
            // its draft alive. Do not schedule a surprise open when it closes.
            _showMessage('在线文件版本已变化，旧记录已保留。请从在线书库详情确认新的阅读版本。');
            return false;
          }
          final resource = online!.store.resourceForDocument(entry.document.id);
          final connection = resource == null
              ? null
              : online.store.connectionById(resource.connectionId);
          if (resource != null && connection != null && isCurrent()) {
            if (await confirmCatalogNewVersion(context) && isCurrent()) {
              try {
                final fresh = await online.refreshAccessEntry(
                  connection,
                  resource.entryId,
                  cancellation: request.token,
                );
                if (!isCurrent()) return false;
                final choice = online
                    .choices(fresh)
                    .where(
                      (choice) => choice.resourceKey == resource.resourceKey,
                    )
                    .firstOrNull;
                if (choice == null) {
                  _showMessage('来源没有提供原阅读格式。请在在线书库中重新选择入口。');
                  return false;
                }
                final next = await online.prepare(
                  connection,
                  fresh,
                  choice,
                  newVersion: true,
                );
                if (isCurrent()) catalogNewVersion = next.documentId;
              } catch (problem) {
                if (isCurrent()) _showMessage(sourceMessage(problem));
              }
            }
            return false;
          }
        }
        if (online?.ownsDocument(entry.document.id) == true &&
            error is SourceException &&
            error.kind == SourceErrorKind.rangeUnsupported) {
          final resource = online!.store.resourceForDocument(entry.document.id);
          if (resource != null && isCurrent()) {
            if (await confirmCatalogDownload(context, online, resource) &&
                isCurrent()) {
              _showMessage('已加入下载队列；可在“已下载”中启动和查看。');
            }
            return false;
          }
        }
        if (error case SourceException(
          kind: SourceErrorKind.rangeUnsupported,
        )) {
          return _offerDownloadAfterRangeFailure(
            context,
            entry.document,
            isCurrent: isCurrent,
          );
        }
        if (error
            case SourceException(kind: SourceErrorKind.unauthorized) ||
                AccountException(
                  problem: AccountProblem.needsReauth ||
                      AccountProblem.repairRequired,
                )) {
          final source = _reauthorizableSource(entry);
          if (source != null) {
            final confirmed = await cnConfirm(
              context,
              title: '网盘会话失效',
              message: '更新「${source.name}」的授权后可继续阅读。',
              confirm: '更新授权',
            );
            if (!confirmed || !context.mounted) return false;
            return _renewSource(source.id, isCurrent: isCurrent);
          }
        }
        final catalog = _catalog;
        final sources = widget.sources;
        if (catalog is! SqliteLibraryCatalog || sources == null) return null;
        if (error is SourceException &&
            error.kind == SourceErrorKind.unauthorized) {
          final choices = localQuarkVolumeRecoveryChoices(
            entry,
            catalog,
            sources,
            afterUnauthorized: true,
          );
          if (choices.isNotEmpty) {
            return offerLocalQuarkVolumeRecovery(
              context,
              entry: entry,
              catalog: catalog,
              sources: sources,
              choices: choices,
              isCurrent: isCurrent,
            );
          }
        }
        final store = sources.discovery?.store;
        final replica = entry.replica;
        final runtime =
            replica != null && sources.registry.contains(replica.sourceId)
            ? sources.registry.require(replica.sourceId)
            : null;
        return offerRemoteFileRelocation(
          context,
          entry: entry,
          catalog: catalog,
          sources: sources,
          error: error,
          isCurrent: isCurrent,
          indexedCandidates: replica == null
              ? null
              : runtime is QuarkStorageSource
              ? () => [
                  ...?store?.quarkRelocationCandidates(
                    replica.sourceId,
                    replica.locator,
                    entry.document,
                  ),
                  for (final file in runtime.knownFiles)
                    if (file.size == entry.document.expectedRemoteSize ||
                        ImportTitle.fileStem(file.name).toLowerCase() ==
                            (entry.document.title ?? '').toLowerCase())
                      file,
                ]
              : store == null
              ? null
              : () => store.baiduRelocationCandidates(
                  replica.sourceId,
                  replica.locator,
                  entry.document,
                ),
        );
      },
      onSourceCloseAvailable: (close) {
        if (_startupRestoreNavigation == navigation) {
          _startupRestoreNavigation = null;
        }
        _closeReaderForSource = closeForSource = close;
      },
      onSourceLocationChanged: () {
        if (_activeSource?.navigation == navigation) _activeSource = null;
      },
      isCurrent: () =>
          mounted &&
          navigation == _navigation &&
          (_startupRestoreNavigation != navigation ||
              ModalRoute.of(context)?.isCurrent == true),
      onLoading: (loading) {
        if (mounted && identical(_openingRequest, request)) {
          setState(() => _openingTitle = loading ? entry.series.title : null);
        }
      },
    );
    if (identical(_openingRequest, request)) _openingRequest = null;
    if (_startupRestoreNavigation == navigation) {
      _startupRestoreNavigation = null;
    }
    if (identical(_closeReaderForSource, closeForSource)) {
      _closeReaderForSource = null;
    }
    if (mounted) setState(() {});
    // Finish releasing the old reader/preparation before opening the explicitly
    // confirmed version. Old note/page targets must never cross this boundary.
    if (mounted && navigation == _navigation && catalogNewVersion != null) {
      final next = _catalog.browseDocument(catalogNewVersion!);
      if (next != null) await _openEntry(next);
    }
  }

  Future<void> _openSourceUrl(String raw) async {
    _cancelStartupRestore();
    final Uri uri;
    final Future<void> Function() open;
    try {
      if (raw.length <= 4096 && Uri.tryParse(raw)?.host == 'note') {
        final link = NoteSourceLink.parse(raw);
        final entry = _entryForSource(link.documentId);
        if (entry == null) {
          _showMessage('这份原作不在当前漫笺资料库中。已保存的摘录仍可在笔记工作区查看。');
          return;
        }
        final note = widget.annotationStore
            .query(
              AnnotationQuery(annotationIds: [link.annotationId], limit: 1),
            )
            .firstOrNull;
        if (note != null &&
            (note.documentId != link.documentId ||
                note.pageId != link.pageId)) {
          _showMessage('来源链接与当前笔记不一致，未跳转到其他页面。');
          return;
        }
        if (entry.document.id != link.documentId && note == null) {
          _showMessage('这则笔记尚未同步到本机，无法核实本机副本中的页面。');
          return;
        }
        uri = link.uri;
        open = () => _openEntry(
          entry,
          targetAnnotation: note,
          targetPageId: link.pageId,
          lookupOnly: true,
        );
      } else {
        final link = LibraryResourceLink.parse(raw);
        uri = link.uri;
        switch (link) {
          case SeriesResourceLink(:final seriesId):
            final summary = _catalog.seriesSummaries
                .where((summary) => summary.series.id == seriesId)
                .firstOrNull;
            final series = summary?.series ?? _catalog.findSeries(seriesId);
            if (series == null) {
              _showMessage('当前漫笺资料库中找不到链接对应的作品。');
              return;
            }
            open = () => _showSeries(
              summary ??
                  SeriesSummary(
                    series: series,
                    publications: const [],
                    documents: const [],
                  ),
              fullSeries: true,
            );
          case DocumentResourceLink(:final documentId):
            final entry = _entryForSource(documentId);
            if (entry == null) {
              _showMessage('当前漫笺资料库中找不到链接指定的单本文件。');
              return;
            }
            open = () => _openEntry(entry, fromStart: true);
        }
      }
    } on FormatException {
      _showMessage('无法识别这个漫笺链接。请重新复制链接。');
      return;
    }
    if (_sourceDeparture == null &&
        _activeSource?.uri == uri &&
        _activeSource?.navigation == _navigation) {
      return;
    }
    final request = ++_sourceRequest;
    final navigation = _navigation;
    final departure = _sourceDeparture ??= _leaveForSource();
    final canOpen = await departure;
    if (identical(_sourceDeparture, departure)) _sourceDeparture = null;
    if (!canOpen ||
        !mounted ||
        request != _sourceRequest ||
        navigation != _navigation) {
      return;
    }
    final opening = open();
    _activeSource = (uri: uri, request: request, navigation: _navigation);
    try {
      await opening;
    } finally {
      if (_activeSource?.request == request) _activeSource = null;
    }
  }

  LibraryEntry? _entryForSource(DocumentId id) =>
      _catalog.browseDocument(_catalog.resolveDocumentAlias(id) ?? id);

  Future<void> _openAgentWorkflow(Uri uri) async {
    final workflow = AgentWorkflow.values
        .where((item) => uri.path == '/${item.name}')
        .firstOrNull;
    if (workflow == null || !await _leaveForSource() || !mounted) return;
    final document = uri.queryParameters['document'];
    final entry = document == null
        ? null
        : _entryForSource(DocumentId(document));
    if (workflow.requiresDocument && entry == null) {
      _showMessage('当前书库找不到指定卷册。');
      return;
    }
    final section = switch (workflow) {
      AgentWorkflow.home => '主页',
      AgentWorkflow.library => '全部',
      AgentWorkflow.wantToRead => '欲读清单',
      AgentWorkflow.downloaded => '已下载',
      AgentWorkflow.localImports => '本地导入',
      AgentWorkflow.tags => '题材标签',
      AgentWorkflow.notes => '笔记',
      AgentWorkflow.statistics => '阅读统计',
      AgentWorkflow.sources => '网盘来源',
      AgentWorkflow.search => '搜索',
      _ => null,
    };
    if (section != null) {
      await _selectSection(section);
      return;
    }
    switch (workflow) {
      case AgentWorkflow.importFiles:
        await _importCbz();
      case AgentWorkflow.importFolder:
        await _importFolder();
      case AgentWorkflow.downloadQueue:
        await _openDownloadQueue();
      case AgentWorkflow.settings:
        await _openSettings(category: SettingsCategory.general);
      case AgentWorkflow.readingSettings:
        await _openSettings(category: SettingsCategory.reading);
      case AgentWorkflow.accountSettings:
        await _openSettings(category: SettingsCategory.accounts);
      case AgentWorkflow.dataSettings:
        await _openSettings(category: SettingsCategory.data);
      case AgentWorkflow.cloudAccounts:
        widget.onAccounts?.call();
      case AgentWorkflow.bangumi:
        _openBangumi();
      case AgentWorkflow.kindleSettings:
        if (_kindleAvailable) await showKindleSettings(_kindleMail);
      case AgentWorkflow.nutstoreSync:
        await _openNutstoreSync()?.call();
      case AgentWorkflow.icloudSync:
        _openReadingSync?.call();
      case AgentWorkflow.uploadSettings:
        await _openBaiduUpload()?.call();
      case AgentWorkflow.backup:
        if (widget.documentsDirectory case final directory?) {
          await showBackupPanel(
            context,
            LibraryBackup(p.dirname(directory)),
            _downloadBusy,
          );
        }
      case AgentWorkflow.localStorage:
        await _openLocalStorage()?.call();
      case AgentWorkflow.fileAssociations:
        if (_useNativeSettings) await showFileAssociations(context);
      case AgentWorkflow.agentSettings:
        await _openAgentSettings()?.call();
      case AgentWorkflow.editorial:
        await _editEditorial(context, entry!);
      case AgentWorkflow.matchMetadata:
        await EditorialAccessScope.maybeOf(
          context,
        )?.match(context, entry!.document.id);
      case AgentWorkflow.reviewSeriesChapters:
        await EditorialAccessScope.maybeOf(
          context,
        )?.openSeries(context, entry!.series.id);
      case AgentWorkflow.kindleSend:
        if (_kindleAvailable) {
          await _sendToKindle(context, entry!, showReview: true);
        }
      case AgentWorkflow.cropCover:
        await _cropCover(entry!);
      case AgentWorkflow.renameVolume:
        await _renamePublication(entry!);
      case AgentWorkflow.renameSeriesVolumes:
        await _renamePublications(
          _catalog.entries
              .where((item) => item.series.id == entry!.series.id)
              .toList(),
        );
      case AgentWorkflow.cropSeriesVolumes:
        await _cropPublications(
          _catalog.entries
              .where((item) => item.series.id == entry!.series.id)
              .toList(),
        );
      case AgentWorkflow.removeDownload:
        await _removeDownload(entry!);
      case AgentWorkflow.removeLocalImport:
        await _removeLocal(entry!);
      case AgentWorkflow.attachLocalFile:
        await _importCbz(reattachTo: entry!.document.id);
      case AgentWorkflow.fileLocations:
        await _showFileLocations(entry!);
      case AgentWorkflow.editSeries:
        if (await editSeries(context, _catalog, entry!.series) && mounted) {
          _refreshStorage();
        }
      case AgentWorkflow.readVolume:
        await _openEntry(entry!);
      case AgentWorkflow.folderSettings:
        await _entryFolderSettings(entry!);
      case AgentWorkflow.reviewVolume:
        await _reviewPublication(entry!);
      case AgentWorkflow.remarkVolume:
        await _remarkPublication(entry!);
      case AgentWorkflow.uploadVolume:
        final upload = widget.baiduImportUpload;
        if (upload == null) return;
        final replica = LibraryStorage([
          entry!,
        ], offline: widget.offline).managedImports[entry.document.id];
        if (replica == null) {
          _showMessage('请先导入要上传的本机文件。');
          return;
        }
        await _uploadImportedVolume(context, entry, replica);
      case AgentWorkflow.deleteVolume:
        await _permanentlyDelete(entry!);
      case AgentWorkflow.exportNotesMarkdown ||
          AgentWorkflow.exportNotesHtml ||
          AgentWorkflow.exportNotesEagle ||
          AgentWorkflow.publishNotes ||
          AgentWorkflow.backupNotes ||
          AgentWorkflow.restoreNotes ||
          AgentWorkflow.noteTags ||
          AgentWorkflow.noteTrash:
        await _selectSection('笔记');
        await WidgetsBinding.instance.endOfFrame;
        if (mounted && _filter == '笔记') {
          await _notesKey.currentState?.openAgentAction(workflow.name);
        }
      default:
        return;
    }
  }

  Future<bool> _leaveForSource() async {
    bool blocked() {
      _showMessage('请先完成当前操作，再打开漫笺链接。');
      return false;
    }

    final navigator = Navigator.of(context);
    final homeRoute = ModalRoute.of(context);
    final notes = _notesKey.currentState;
    if (notes?.publicationInProgress == true) return blocked();
    if (homeRoute?.isCurrent == false) {
      if (_seriesRoute?.isCurrent == true) {
        navigator.pop();
      } else if (notes?.detailDialogIsCurrent == true) {
        return notes!.confirmExternalNavigation();
      } else if (_closeReaderForSource case final close?) {
        if (!await close()) return false;
      } else {
        return blocked();
      }
      if (!mounted) return false;
      if (homeRoute?.isCurrent == false) return blocked();
    }
    return await notes?.confirmExternalNavigation() ?? true;
  }

  Future<void> _changeShelfIcon(Shelf shelf) async {
    final id = shelf.id.value;
    final selected = await chooseLibraryShelfIcon(
      context,
      shelf,
      _appPreferences.value.shelfIcons[id] ?? ShelfGlyph.list,
    );
    if (!mounted || selected == null) return;
    try {
      _appPreferences.setShelfIcon(id, selected);
    } catch (_) {
      _showMessage('无法保存书架图标，请重试。');
    }
  }

  void _showMessage(String message, {CNNoticeKind kind = CNNoticeKind.info}) {
    if (!mounted) return;
    cnShowNotice(
      context,
      CNNotice(title: message, kind: kind),
      replaceCurrent: true,
    );
  }
}

enum _LibrarySort { recentRead, recentAdded, title }

DateTime _addedAt(SeriesSummary summary) => summary.documents
    .map((entry) => entry.document.createdAt)
    .reduce((a, b) => a.isAfter(b) ? a : b);

String _sortLabel(_LibrarySort sort) => switch (sort) {
  _LibrarySort.recentRead => '最近阅读',
  _LibrarySort.recentAdded => '最近添加',
  _LibrarySort.title => '书名',
};

class _LibraryHeader extends StatelessWidget {
  const _LibraryHeader({
    this.pageTools,
    required this.title,
    required this.count,
    required this.listView,
    required this.sort,
    required this.coverWidth,
    required this.onToggleView,
    required this.onChooseColumns,
    required this.filterCount,
    required this.onFilter,
    required this.singleBooks,
    required this.onToggleUnit,
    required this.onBatch,
    this.batchActions,
    required this.onSort,
    required this.onCoverWidth,
    this.onAddToShelf,
    this.onAllTags,
    this.onDownloadQueue,
  });
  final LibraryPageToolsBuilder? pageTools;
  final String title;
  final VoidCallback? onAllTags, onDownloadQueue;
  final int count;
  final bool listView;
  final bool singleBooks;
  final VoidCallback onToggleUnit;
  final VoidCallback? onBatch;
  final Widget? batchActions;
  final _LibrarySort sort;
  final double coverWidth;
  final VoidCallback onToggleView;
  final VoidCallback? onAddToShelf;
  final VoidCallback onChooseColumns;
  final int filterCount;
  final VoidCallback onFilter;
  final ValueChanged<_LibrarySort> onSort;
  final ValueChanged<double> onCoverWidth;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = usesMacLibraryChrome(context);
    final button = pageTools != null
        ? LibraryPageTools.buttonStyle(context)
        : mac
        ? macLibraryIconStyle(context)
        : CNCompactWindowToolbar.buttonStyle(context);
    Widget group(List<Widget> children) {
      final controls = Row(mainAxisSize: MainAxisSize.min, children: children);
      if (mac) {
        return CNMacControlGroup(liveGlass: false, child: controls);
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            palette.textPrimary.withValues(alpha: palette.dark ? .05 : .035),
            palette.canvas,
          ),
          borderRadius: CNRadius.control,
          border: Border.all(color: palette.separator.withValues(alpha: .65)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          child: controls,
        ),
      );
    }

    final heading = Row(
      key: const ValueKey('library-heading'),
      spacing: mac ? 8 : 10,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.displaySmall!.copyWith(
              fontSize: mac ? 26 : 28,
              letterSpacing: 0,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Text(
          singleBooks ? '$count 本' : '$count 个系列',
          style: TextStyle(fontSize: 12, color: palette.textSecondary),
        ),
      ],
    );
    final viewControls = [
      if (batchActions == null) ...[
        IconButton(
          key: const ValueKey('library-unit-toggle'),
          tooltip: singleBooks ? '切换到系列' : '切换到单本',
          style: button,
          onPressed: onToggleUnit,
          icon: Icon(
            singleBooks ? CupertinoIcons.square_stack : CupertinoIcons.book,
            size: 16,
          ),
        ),
        IconButton(
          key: const ValueKey('library-view-toggle'),
          tooltip: listView ? '切换到画廊视图' : '切换到列表视图',
          style: button,
          onPressed: onToggleView,
          icon: Icon(
            listView
                ? CupertinoIcons.square_grid_2x2
                : CupertinoIcons.list_bullet,
            size: 16,
          ),
        ),
        if (listView)
          IconButton(
            key: const ValueKey('library-table-columns'),
            tooltip: '栏目',
            style: button,
            onPressed: onChooseColumns,
            icon: const Icon(CupertinoIcons.rectangle_split_3x1, size: 16),
          ),
        Semantics(
          value: filterCount > 0 ? '$filterCount 个筛选条件' : null,
          child: IconButton(
            key: const ValueKey('library-table-filters'),
            tooltip: filterCount == 0 ? '筛选' : '筛选（$filterCount）',
            style: mac
                ? macLibraryIconStyle(context, active: filterCount > 0)
                : filterCount == 0
                ? button
                : button.copyWith(
                    backgroundColor: WidgetStatePropertyAll(palette.selected),
                    foregroundColor: WidgetStatePropertyAll(palette.accent),
                  ),
            onPressed: onFilter,
            icon: Icon(
              filterCount == 0
                  ? CupertinoIcons.line_horizontal_3_decrease_circle
                  : CupertinoIcons.line_horizontal_3_decrease_circle_fill,
              size: 17,
            ),
          ),
        ),
      ],
    ];
    final libraryActions = [
      IconButton(
        tooltip: batchActions == null ? '开启多选' : '退出多选',
        style: mac
            ? macLibraryIconStyle(context, active: batchActions != null)
            : button,
        onPressed: onBatch,
        isSelected: batchActions != null,
        selectedIcon: const Icon(CupertinoIcons.xmark, size: 16),
        icon: const Icon(Icons.checklist_rounded, size: 18),
      ),
      if (batchActions == null) ...[
        if (onDownloadQueue != null)
          IconButton(
            tooltip: '下载队列',
            style: button,
            onPressed: onDownloadQueue,
            icon: const Icon(CupertinoIcons.tray_full, size: 16),
          ),
        if (onAddToShelf != null)
          IconButton(
            key: const ValueKey('shelf-add-button'),
            tooltip: '添加作品到此书架',
            style: button,
            onPressed: onAddToShelf,
            icon: const Icon(CupertinoIcons.bookmark_fill, size: 16),
          ),
        CNPopupMenuButton<String>(
          tooltip: '书库选项',
          position: mac ? PopupMenuPosition.under : null,
          style: button,
          icon: const Icon(CupertinoIcons.slider_horizontal_3, size: 17),
          onSelected: (value) {
            if (value.startsWith('sort:')) {
              onSort(_LibrarySort.values.byName(value.substring(5)));
            }
            if (value.startsWith('size:')) {
              onCoverWidth(double.parse(value.substring(5)));
            }
          },
          itemBuilder: (_) => [
            for (final value in _LibrarySort.values)
              CNCheckedMenuItem(
                value: 'sort:${value.name}',
                checked: value == sort,
                child: Text(_sortLabel(value)),
              ),
            if (!listView) ...[
              const PopupMenuDivider(height: 8),
              for (final size in <double, String>{
                128: '小',
                160: '中',
                200: '大',
                240: '特大',
              }.entries)
                CNCheckedMenuItem(
                  value: 'size:${size.key}',
                  checked: coverWidth == size.key,
                  child: Text('封面尺寸：${size.value}'),
                ),
            ],
          ],
        ),
      ],
    ];
    final tagLink = onAllTags == null
        ? null
        : TextButton.icon(
            onPressed: onAllTags,
            icon: const Icon(CupertinoIcons.chevron_left, size: 13),
            label: const Text('全部题材标签'),
          );
    final padding = listView
        ? const EdgeInsets.fromLTRB(24, 16, 24, 8)
        : const EdgeInsets.fromLTRB(32, 20, 24, 14);
    if (pageTools case final buildTools?) {
      return Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            ?tagLink,
            LibraryPageHeading(
              heading: heading,
              buildTools: buildTools,
              actions: [...viewControls, ...libraryActions],
            ),
            ?batchActions,
          ],
        ),
      );
    }
    final toolbar = Wrap(
      alignment: WrapAlignment.end,
      key: const ValueKey('library-browse-controls'),
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (mac) ...[
          if (viewControls.isNotEmpty) group(viewControls),
          group(libraryActions),
        ] else
          group([
            ...viewControls,
            if (viewControls.isNotEmpty)
              SizedBox(
                height: 16,
                child: VerticalDivider(
                  width: 7,
                  thickness: 1,
                  color: palette.separator,
                ),
              ),
            ...libraryActions,
          ]),
      ],
    );
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?tagLink,
          LayoutBuilder(
            builder: (context, constraints) {
              final extraButtons =
                  (onAddToShelf == null ? 0 : 1) +
                  (onDownloadQueue == null ? 0 : 1);
              final minimumWidth = batchActions != null
                  ? 210.0
                  : (listView ? 334.0 : 299.0) + 30 * extraButtons;
              if (constraints.maxWidth >= minimumWidth) {
                return Row(
                  spacing: 16,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: heading),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth - 124,
                      ),
                      child: toolbar,
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  heading,
                  Align(alignment: Alignment.centerRight, child: toolbar),
                ],
              );
            },
          ),
          ?batchActions,
        ],
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({
    this.filtered = false,
    this.wantToRead = false,
    this.readingFilter = LibraryReadingFilter.all,
    this.publicationFilter = LibraryPublicationFilter.all,
    this.authorFiltered = false,
    this.storageScope,
    this.onAll,
    this.onAddToShelf,
  });

  final bool filtered, wantToRead, authorFiltered;
  final LibraryReadingFilter readingFilter;
  final LibraryPublicationFilter publicationFilter;
  final String? storageScope;
  final VoidCallback? onAll;
  final VoidCallback? onAddToShelf;

  @override
  Widget build(BuildContext context) => CNEmptyState(
    icon: Icon(
      Icons.auto_stories_outlined,
      size: 38,
      color: CNPalette.of(context).accent,
    ),
    title: authorFiltered
        ? '没有符合作者条件的漫画'
        : publicationFilter != LibraryPublicationFilter.all
        ? '没有符合连载状态的漫画'
        : wantToRead
        ? '挑选下一部想读的作品'
        : readingFilter != LibraryReadingFilter.all
        ? '没有${readingFilter.label}的漫画'
        : switch (storageScope) {
            '已下载' => '还没有已下载的漫画',
            '本地导入' => '还没有本地导入的漫画',
            _ => filtered ? '这个书架还没有漫画' : '把喜欢的漫画放进书库',
          },
    description: authorFiltered
        ? '可以清除作者筛选，或调整阅读状态、连载状态与当前书架。'
        : publicationFilter != LibraryPublicationFilter.all
        ? '可以切换连载状态筛选，或查看全部漫画。'
        : wantToRead
        ? '在作品菜单中选择“加入欲读清单”，慢慢安排接下来的阅读。清单由你手动整理。'
        : readingFilter != LibraryReadingFilter.all
        ? '可以切换阅读状态，或到全部漫画中浏览。'
        : switch (storageScope) {
            '已下载' => '在卷册详情下载到此设备后，会显示在这里。完整下载可在退出网盘账号后阅读。',
            '本地导入' => '从本地导入漫画即可在这里查看。删除本地文件后，书库记录、笔记和进度仍会保留。',
            _ => filtered ? '书架只展示符合条件或手动加入的漫画，全部漫画仍在书库中。' : '从左上角的「导入漫画」开始。',
          },
    primaryAction: onAddToShelf != null
        ? FilledButton.icon(
            onPressed: onAddToShelf,
            icon: const Icon(CupertinoIcons.plus),
            label: const Text('添加作品到此书架'),
          )
        : authorFiltered ||
              publicationFilter != LibraryPublicationFilter.all ||
              wantToRead ||
              readingFilter != LibraryReadingFilter.all ||
              storageScope == '已下载'
        ? FilledButton(onPressed: onAll, child: const Text('查看全部漫画'))
        : null,
  );
}

({String volume, String position, LibraryEntry? editionEntry})?
_latestSeriesReading(SeriesSummary summary) {
  final entry = summary.lastRead;
  final progress = entry?.progress;
  if (entry == null || progress == null) return null;
  final volume = volumeDisplayName(entry, includeVolumeTitle: true);
  final hasOtherEdition = summary.documents.any(
    (candidate) =>
        candidate.publication.id == entry.publication.id &&
        candidate.document.id != entry.document.id,
  );
  return (
    volume: volume != summary.series.title
        ? volume
        : summary.publicationCount == 1
        ? '单本'
        : '未分卷',
    position: entry.document.pageCount > 0
        ? '${(entry.progressFraction * 100).round()}%'
        : '第 ${progress.pageIndex + 1} 页',
    editionEntry: hasOtherEdition ? entry : null,
  );
}

class _PublicationGrid extends StatelessWidget {
  const _PublicationGrid({
    required this.showPublicationStatusOnCovers,
    required this.wantToRead,
    required this.onToggleWantToRead,
    required this.series,
    required this.volumeCountMode,
    required this.coverWidth,
    required this.onRead,
    required this.onOpen,
    this.batchSelection,
    this.onToggleBatchItem,
    this.covers,
  });
  final CoverCache? covers;
  final bool showPublicationStatusOnCovers;
  final double coverWidth;
  final ValueChanged<SeriesSummary> onRead;

  final Set<SeriesId> wantToRead;
  final ValueChanged<SeriesSummary> onToggleWantToRead;
  final List<SeriesSummary> series;
  final SeriesVolumeCountMode volumeCountMode;
  final ValueChanged<SeriesSummary> onOpen;
  final Set<Object>? batchSelection;
  final ValueChanged<Object>? onToggleBatchItem;

  @override
  Widget build(BuildContext context) {
    final revealTitleOnCover = switch (Theme.of(context).platform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
    final indices = {
      for (final (index, summary) in series.indexed)
        summary.series.id.value: index,
    };
    final hasEditionTags = series.any(
      (summary) => _latestSeriesReading(summary)?.editionEntry != null,
    );
    return ShelfGrid(
      coverWidth: coverWidth,
      reserveTitle: !revealTitleOnCover,
      metadataMinHeight:
          MediaQuery.textScalerOf(context).scale(12) * 3 +
          CNSpace.xs +
          CNSpace.xxs +
          3 +
          (hasEditionTags ? _volumeGalleryTagHeight(context) : 0),
      itemCount: series.length,
      findChildIndexCallback: (key) =>
          key is ValueKey<String> ? indices[key.value] : null,
      itemBuilder: (context, index) => _PublicationTile(
        showPublicationStatusOnCovers: showPublicationStatusOnCovers,
        key: ValueKey(series[index].series.id.value),
        summary: series[index],
        volumeCountMode: volumeCountMode,
        revealTitleOnCover: revealTitleOnCover,
        wantToRead: wantToRead.contains(series[index].series.id),
        onToggleWantToRead: () => onToggleWantToRead(series[index]),
        covers: covers,
        onOpen: () => onOpen(series[index]),
        onRead: () => onRead(series[index]),
        batchSelected: batchSelection?.contains(series[index].series.id),
        onToggleBatch: () => onToggleBatchItem?.call(series[index].series.id),
      ),
    );
  }
}

class _PublicationTile extends StatelessWidget {
  const _PublicationTile({
    super.key,
    required this.showPublicationStatusOnCovers,
    required this.wantToRead,
    required this.onToggleWantToRead,
    required this.summary,
    required this.volumeCountMode,
    required this.revealTitleOnCover,
    required this.onOpen,
    required this.onRead,
    this.batchSelected,
    this.onToggleBatch,
    this.covers,
  });
  final CoverCache? covers;
  final bool showPublicationStatusOnCovers;

  final bool wantToRead;
  final VoidCallback onToggleWantToRead;
  final SeriesSummary summary;
  final SeriesVolumeCountMode volumeCountMode;
  final bool revealTitleOnCover;
  final VoidCallback onOpen;
  final VoidCallback onRead;
  final bool? batchSelected;
  final VoidCallback? onToggleBatch;

  @override
  Widget build(BuildContext context) {
    final primary = seriesCoverEntry(summary);
    final recent = _latestSeriesReading(summary);
    final recentEdition = recent?.editionEntry;
    final seriesProgress = summary.progress;
    final seriesPercent = '${(seriesProgress * 100).round()}%';
    final count = seriesVolumeCount(summary, volumeCountMode);
    final volumeCount = '共 $count 卷';
    final progressLabel = recent == null
        ? (seriesProgress == 0 ? '系列未读' : '系列 $seriesPercent')
        : count == 1 && recent.position == seriesPercent
        ? '系列 · 1 卷'
        : '系列 $seriesPercent · $count 卷';
    void showMenuAt(Offset point) => _showSeriesMenu(
      context,
      point,
      summary,
      onOpen,
      onRead,
      wantToRead,
      onToggleWantToRead,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: batchSelected == null
          ? (details) => showMenuAt(details.globalPosition)
          : null,
      onLongPressStart: batchSelected == null
          ? (details) => showMenuAt(details.globalPosition)
          : null,
      child: Semantics(
        checked: batchSelected,
        child: CNPosterCard(
          alignMetadata: true,
          revealTitleOnCover: revealTitleOnCover,
          cover: shelfSelectionCover(
            publicationStatusCover(
              ComicCover(
                document: primary.document,
                title: summary.series.title,
                seriesCover: seriesArtworkUri(summary),
                applyFolderCover: summary.series.coverUri == null,
                cache: covers,
                centerLandscapeInFrame: true,
              ),
              summary.series.publicationStatus,
              showStatus: showPublicationStatusOnCovers,
            ),
            batchSelected,
          ),
          title: summary.series.title,
          subtitle: recent?.volume ?? volumeCount,
          metadata: recentEdition == null
              ? null
              : EditionTags.fromEntry(recentEdition, compact: true),
          trailing: recent == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: CNSpace.xxs),
                  child: Text(
                    recent.position,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: CNPalette.of(context).textSecondary,
                    ),
                  ),
                ),
          progress: seriesProgress,
          progressLabel: progressLabel,
          progressSemanticLabel: '系列进度',
          placeholderSeed: summary.series.id.value,
          semanticLabel: [
            summary.series.title,
            volumeCount,
            if (recent != null)
              '最近读到 ${[recent.volume, recent.position, if (recent.editionEntry case final entry?) ...editionLabelsForEntry(entry)].join('，')}',
          ].join('，'),
          onTap: batchSelected == null ? onOpen : onToggleBatch,
        ),
      ),
    );
  }
}

Future<void> _showSeriesMenu(
  BuildContext context,
  Offset point,
  SeriesSummary summary,
  VoidCallback onOpen,
  VoidCallback onRead,
  bool wantToRead,
  VoidCallback onToggleWantToRead,
) async {
  final command = await showLibraryContextMenu(
    context,
    point,
    seriesOverviewMenuItems(
      context,
      series: summary.series,
      resume: summary.lastRead?.hasResumePosition == true,
      wantToRead: wantToRead,
      onRead: onRead,
      onDetails: onOpen,
      onToggleWantToRead: onToggleWantToRead,
    ),
  );
  if (context.mounted) command?.run?.call();
}

class _PublicationList extends StatelessWidget {
  const _PublicationList({
    required this.wantToRead,
    required this.onToggleWantToRead,
    required this.series,
    required this.volumeCountMode,
    required this.availableLocal,
    required this.tagsBySeries,
    required this.visibleColumns,
    required this.columnStyles,
    required this.columnWidths,
    required this.onColumnWidthsChanged,
    required this.sortResetKey,
    required this.columnOrder,
    required this.previewWidth,
    required this.onPreviewWidthChanged,
    required this.tableKey,
    required this.tableFilters,
    required this.onFilterColumn,
    this.buildRelatedLinks,
    this.buildLinkCell,
    required this.onOpen,
    required this.onEditMetadata,
    required this.onRead,
    this.batchSelection,
    this.onToggleBatchItem,
    this.covers,
  });
  final Set<SeriesId> wantToRead;
  final ValueChanged<SeriesSummary> onToggleWantToRead;
  final List<SeriesSummary> series;
  final SeriesVolumeCountMode volumeCountMode;
  final Set<DocumentId> availableLocal;
  final Map<String, Set<String>> tagsBySeries;
  final Set<String>? visibleColumns;
  final Map<String, LibraryColumnStyle> columnStyles;
  final Map<String, double> columnWidths;
  final ValueChanged<Map<String, double>> onColumnWidthsChanged;
  final Object sortResetKey;
  final List<String> columnOrder;
  final double previewWidth;
  final ValueChanged<double> onPreviewWidthChanged;
  final GlobalKey<LibraryTableState<SeriesSummary>> tableKey;
  final List<LibraryTableFilter> tableFilters;
  final ValueChanged<LibraryListColumn> onFilterColumn;
  final Widget? Function(SeriesId)? buildRelatedLinks, buildLinkCell;
  final CoverCache? covers;
  final ValueChanged<SeriesSummary> onOpen;
  final ValueChanged<SeriesSummary> onEditMetadata;
  final ValueChanged<SeriesSummary> onRead;
  final Set<Object>? batchSelection;
  final ValueChanged<Object>? onToggleBatchItem;
  String _progress(SeriesSummary summary) {
    if (summary.publications.isEmpty ||
        summary.unreadCount == summary.publicationCount) {
      return '未读';
    }
    if (summary.publications.every((entry) => entry.isRead)) {
      return '已读完';
    }
    return '${(summary.progress * 100).round()}%';
  }

  String? _recentPosition(SeriesSummary summary) {
    final recent = _latestSeriesReading(summary);
    return recent == null
        ? null
        : [
            recent.volume,
            recent.position,
            if (recent.editionEntry case final entry?)
              ?editionIdentityLabel(entry),
          ].join(' · ');
  }

  String _local(SeriesSummary summary) =>
      '${_localCount(summary)} / ${summary.documentCount}';

  int _localCount(SeriesSummary summary) => summary.documents
      .where((entry) => availableLocal.contains(entry.document.id))
      .length;

  String _tags(SeriesSummary summary) =>
      (tagsBySeries[summary.series.id.value] ?? const <String>{}).join('、');

  int _volumeCount(SeriesSummary summary) =>
      seriesVolumeCount(summary, volumeCountMode);

  @override
  Widget build(BuildContext context) => LibraryTable<SeriesSummary>(
    key: tableKey,
    items: series,
    itemId: (summary) => summary.series.id,
    batchSelection: batchSelection,
    onToggleBatchItem: onToggleBatchItem,
    titleLabel: '作品',
    title: (summary) => summary.series.title,
    visibleColumns: visibleColumns,
    columnStyles: columnStyles,
    columnWidths: columnWidths,
    onColumnWidthsChanged: onColumnWidthsChanged,
    sortResetKey: sortResetKey,
    columnOrder: columnOrder,
    previewWidth: previewWidth,
    onPreviewWidthChanged: onPreviewWidthChanged,
    filters: tableFilters,
    onFilterColumn: onFilterColumn,
    columns: [
      LibraryTableColumn(
        column: LibraryListColumn.publicationStatus,
        width: 82,
        value: (summary) => summary.series.publicationStatus.label,
      ),
      LibraryTableColumn<SeriesSummary>.links(
        (summary) =>
            buildLinkCell?.call(summary.series.id) ?? const SizedBox.shrink(),
      ),
      LibraryTableColumn(
        column: LibraryListColumn.author,
        width: 108,
        minTableWidth: 530,
        value: (summary) => summary.series.author ?? '—',
      ),
      LibraryTableColumn(
        column: LibraryListColumn.volumes,
        width: 64,
        minTableWidth: 366,
        value: (summary) => '${_volumeCount(summary)}',
        sortValue: _volumeCount,
      ),
      LibraryTableColumn(
        column: LibraryListColumn.recentPosition,
        width: 108,
        minTableWidth: 278,
        value: (summary) => _recentPosition(summary) ?? '—',
        sortValue: _recentPosition,
        buildValue: (summary) {
          final recent = _latestSeriesReading(summary);
          final entry = recent?.editionEntry;
          if (entry == null) return null;
          final tags = editionLabelsForEntry(entry);
          if (tags.isEmpty) return null;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Tooltip(
                  message: '${recent!.volume} · ${recent.position}',
                  child: Text(
                    '${recent.volume} · ${recent.position}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ),
              const SizedBox(width: 3),
              Flexible(child: EditionTags.labels(tags, compact: true)),
            ],
          );
        },
      ),
      LibraryTableColumn(
        column: LibraryListColumn.progress,
        label: LibraryListColumn.progress.seriesLabel,
        width: 76,
        minTableWidth: 346,
        value: _progress,
        sortValue: (summary) => summary.progress,
        fields: (summary) => {'百分比': '${(summary.progress * 100).round()}'},
      ),
      LibraryTableColumn(
        column: LibraryListColumn.localFiles,
        width: 76,
        minTableWidth: 604,
        value: _local,
        sortValue: _localCount,
        fields: (summary) => {
          '本机数': '${_localCount(summary)}',
          '总数': '${summary.documentCount}',
        },
      ),
      LibraryTableColumn(
        column: LibraryListColumn.tags,
        width: 120,
        minTableWidth: 724,
        value: (summary) => _tags(summary).isEmpty ? '—' : _tags(summary),
      ),
    ],
    onOpen: onOpen,
    onEditMetadata: onEditMetadata,
    onContextMenu: (context, summary, point) => _showSeriesMenu(
      context,
      point,
      summary,
      () => onOpen(summary),
      () => onRead(summary),
      wantToRead.contains(summary.series.id),
      () => onToggleWantToRead(summary),
    ),
    menu: (context, summary) => CNPopupMenuButton<LibraryMenuCommand>(
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      icon: const Icon(CupertinoIcons.ellipsis, size: 16),
      itemBuilder: (_) => seriesOverviewMenuItems(
        context,
        series: summary.series,
        resume: summary.lastRead?.hasResumePosition == true,
        wantToRead: wantToRead.contains(summary.series.id),
        onRead: () => onRead(summary),
        onDetails: () => onOpen(summary),
        onToggleWantToRead: () => onToggleWantToRead(summary),
      ),
      onSelected: (command) => command.run?.call(),
    ),
    preview: (summary) {
      final info = summary.series;
      final original = info.originalTitle?.trim() ?? '';
      final tags = _tags(summary);
      return LibraryTablePreviewData(
        cover: ComicCover(
          document: seriesCoverEntry(summary).document,
          title: info.title,
          seriesCover: seriesArtworkUri(summary),
          applyFolderCover: summary.series.coverUri == null,
          cache: covers,
          centerInFrame: true,
        ),
        title: info.title,
        originalTitle: original.isNotEmpty && original != info.title.trim()
            ? original
            : null,
        description: info.description,
        relatedLinks: buildRelatedLinks?.call(info.id),
        facts: [
          if (info.author case final author? when author.isNotEmpty)
            ('作者', author),
          ('库内卷数', '${_volumeCount(summary)} 卷'),
          ('连载状态', info.publicationStatus.label),
          if (_latestSeriesReading(summary) case final recent?) ...[
            ('最近读到', '${recent.volume} · ${recent.position}'),
            if (recent.editionEntry case final entry?)
              if (editionLabelsForEntry(entry) case final tags
                  when tags.isNotEmpty)
                ('版本', tags.join(' · ')),
          ],
          (LibraryListColumn.progress.seriesLabel, _progress(summary)),
          ('本机文件', _local(summary)),
          if (tags.isNotEmpty) ('题材', tags),
        ],
        actions: [
          TextButton(
            onPressed: () => onOpen(summary),
            child: const Text('作品详情'),
          ),
          TextButton(onPressed: () => onRead(summary), child: const Text('阅读')),
        ],
      );
    },
  );
}

enum _VolumeSort {
  numberAscending('卷号升序'),
  numberDescending('卷号降序'),
  recentRead('最近阅读'),
  recentAdded('最近添加'),
  filename('文件名');

  const _VolumeSort(this.label);
  final String label;

  bool get byNumber => this == numberAscending || this == numberDescending;
}

int _compareSeriesVolumes(_VolumeSort sort, LibraryEntry a, LibraryEntry b) {
  final aTitle = a.document.title ?? a.publication.title;
  final bTitle = b.document.title ?? b.publication.title;
  final aNumber = sort.byNumber ? seriesVolumeSortNumber(a) : volumeNumber(a);
  final bNumber = sort.byNumber ? seriesVolumeSortNumber(b) : volumeNumber(b);
  final numberOrder = aNumber == null
      ? (bNumber == null ? 0 : 1)
      : bNumber == null
      ? -1
      : aNumber.compareTo(bNumber);
  final titleOrder = aTitle.toLowerCase().compareTo(bTitle.toLowerCase());
  final aRead = a.progress?.updatedAt;
  final bRead = b.progress?.updatedAt;
  final order = switch (sort) {
    _VolumeSort.numberAscending => numberOrder,
    _VolumeSort.numberDescending =>
      aNumber == null || bNumber == null ? numberOrder : -numberOrder,
    _VolumeSort.recentRead =>
      aRead == null
          ? (bRead == null ? 0 : 1)
          : bRead == null
          ? -1
          : bRead.compareTo(aRead),
    _VolumeSort.recentAdded => b.document.createdAt.compareTo(
      a.document.createdAt,
    ),
    _VolumeSort.filename => titleOrder,
  };
  if (order != 0) return order;
  if (numberOrder != 0) return numberOrder;
  if (titleOrder != 0) return titleOrder;
  return a.document.id.value.compareTo(b.document.id.value);
}

class _SeriesDetailScreen extends StatelessWidget {
  final ComicDiscovery? discovery;
  final Widget? relatedLinks;
  final Widget? personalActivity;
  final AppPreferencesStore appPreferences;
  final CoverCache? covers;
  final OfflineCoordinator? offline;
  final DownloadQueue? downloadQueue;
  final Future<ComicDocument> Function(DocumentId) openMetadataDocument;
  final Future<ComicInfo?> Function(DocumentId) loadMetadata;
  final Future<List<BookFilePath>> Function(LibraryEntry)? loadFilePaths;
  const _SeriesDetailScreen({
    this.onBrowseAuthor,
    required this.openMetadataDocument,
    required this.loadMetadata,
    this.loadFilePaths,
    this.onRenameVolume,
    this.onRenameVolumes,
    this.onEditEditorial,
    this.onCropVolumes,
    this.onShowChapters,
    this.wantToRead = false,
    this.onToggleWantToRead,
    this.discovery,
    this.relatedLinks,
    this.personalActivity,
    this.onSendToKindle,
    this.downloadAction,
    this.onReviewVolume,
    this.onRemarkVolume,
    this.onFolderSettingsVolume,
    required this.appPreferences,
    this.covers,
    this.offline,
    this.downloadQueue,
    required this.summary,
    required this.filteredDocuments,
    required this.resourceOverview,
    required this.fileAvailability,
    required this.sort,
    required this.onSort,
    required this.volumeGroupAnchor,
    required this.onVolumeGroupChanged,
    required this.editionFilter,
    required this.onEditionFilterChanged,
    required this.hiddenVersionPublications,
    required this.onOpen,
    this.onContinue,
    required this.shelves,
    required this.seriesShelves,
    required this.onToggleShelf,
    required this.onCreateShelf,
    required this.onEdit,
    this.onChooseSeriesCover,
    this.onCropSeriesCover,
    this.onResetSeriesCover,
    this.background,
    this.onManageSeriesBackground,
    this.onCropBookCover,
    this.onResetBookCover,
    required this.onMove,
    required this.onEdition,
    this.onBatchEdition,
    required this.onBookShelves,
    required this.onToggleRead,
    this.fullSeries = false,
    this.coverRefresh = 0,
    this.repairingCovers = false,
    this.onRepairCovers,
    this.fillingMangaTag = false,
    this.onFillMangaTag,
    this.fillingDirectoryEditions = false,
    this.onFillDirectoryEditions,
    this.storageScope,
    required this.storage,
    this.onUpload,
    this.onRemoveLocal,
    this.onRemoveDownload,
    this.onQueueVolumes,
    this.onRemoveVolumes,
    this.canQueueVolume,
    this.canRemoveVolume,
    this.onPermanentlyDelete,
    this.remoteRelocationAction,
  });

  final ValueChanged<String>? onBrowseAuthor;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;
  final SeriesSummary summary;
  final List<LibraryEntry> filteredDocuments;
  final SeriesResourceOverview resourceOverview;
  final LibraryFileAvailability Function(LibraryEntry) fileAvailability;
  final _VolumeSort sort;
  final ValueChanged<_VolumeSort> onSort;
  final DocumentId? volumeGroupAnchor;
  final ValueChanged<DocumentId> onVolumeGroupChanged;
  final SeriesEditionFilter editionFilter;
  final ValueChanged<SeriesEditionFilter> onEditionFilterChanged;
  final Set<PublicationId> hiddenVersionPublications;
  final VoidCallback onEdit;
  final VoidCallback? onChooseSeriesCover,
      onCropSeriesCover,
      onResetSeriesCover;
  final ValueChanged<LibraryEntry>? onCropBookCover, onResetBookCover;
  final ValueListenable<Uri?>? background;
  final VoidCallback? onManageSeriesBackground;
  final ValueChanged<LibraryEntry>? onRenameVolume;
  final ValueChanged<LibraryEntry>? onEditEditorial;
  final Future<bool> Function(List<LibraryEntry>)? onRenameVolumes,
      onCropVolumes;
  final ValueChanged<LibraryEntry>? onSendToKindle, onReviewVolume;
  final VoidCallback? Function(LibraryEntry)? downloadAction;
  final ValueChanged<LibraryEntry>? onRemarkVolume;
  final ValueChanged<LibraryEntry>? onFolderSettingsVolume;
  final ValueChanged<LibraryEntry> onMove;
  final ValueChanged<LibraryEntry> onEdition;
  final ValueChanged<Set<DocumentId>>? onBatchEdition;
  final ValueChanged<LibraryEntry> onBookShelves;
  final ValueChanged<LibraryEntry> onToggleRead;
  final ValueChanged<LibraryEntry> onOpen;
  final ValueChanged<LibraryEntry?>? onShowChapters;
  final VoidCallback? onContinue;
  final List<Shelf> shelves;
  final List<ShelfId> seriesShelves;
  final ValueChanged<ShelfId> onToggleShelf;
  final VoidCallback onCreateShelf;
  final bool fullSeries, repairingCovers;
  final int coverRefresh;
  final bool fillingMangaTag, fillingDirectoryEditions;
  final VoidCallback? onRepairCovers, onFillMangaTag, onFillDirectoryEditions;
  final String? storageScope;
  final LibraryStorage storage;
  final void Function(LibraryEntry, DocumentReplica)? onUpload;
  final ValueChanged<LibraryEntry>? onRemoveLocal, onRemoveDownload;
  final Future<bool> Function(List<LibraryEntry>)? onQueueVolumes,
      onRemoveVolumes;
  final bool Function(LibraryEntry)? canQueueVolume, canRemoveVolume;
  final ValueChanged<LibraryEntry>? onPermanentlyDelete;
  final RemoteFileRelocationAction? Function(LibraryEntry)?
  remoteRelocationAction;

  bool get _cinematic =>
      appPreferences.value.seriesDetailStyle == SeriesDetailStyle.cinematic;

  SeriesVolumeLayout get _volumeLayout {
    return _cinematic
        ? appPreferences.value.seriesCinematicVolumeLayout
        : appPreferences.value.seriesVolumeLayout;
  }

  @override
  Widget build(BuildContext context) {
    final documents = [...filteredDocuments]
      ..sort((a, b) => _compareSeriesVolumes(sort, a, b));
    final preferences = appPreferences.value;
    final cinematic = _cinematic;
    final groups = groupSeriesVolumes(
      documents,
      byNumber: sort.byNumber,
      groupSize: preferences.seriesVolumesPerPage,
    );
    final savedGroup = volumeGroupAnchor == null
        ? -1
        : groups.indexWhere(
            (group) => group.entries.any(
              (entry) => entry.document.id == volumeGroupAnchor,
            ),
          );
    final activeGroup = savedGroup < 0 ? 0 : savedGroup;
    final visibleDocuments = groups.isEmpty
        ? documents
        : groups[activeGroup].entries;
    final documentOrder = {
      for (final (index, entry) in visibleDocuments.indexed)
        entry.document.id: index,
    };
    final coverCommands = [
      if (onChooseSeriesCover case final choose?)
        LibraryMenuCommand('选择系列封面…', CupertinoIcons.photo, choose),
      if (onCropSeriesCover case final crop?)
        LibraryMenuCommand('裁剪系列封面…', CupertinoIcons.crop, crop),
      if (onResetSeriesCover case final reset?)
        LibraryMenuCommand(
          '恢复自动封面',
          CupertinoIcons.arrow_counterclockwise,
          reset,
        ),
      if (onManageSeriesBackground case final manage?)
        LibraryMenuCommand('作品背景…', CupertinoIcons.photo_on_rectangle, manage),
    ];
    void showCoverActions() => showLibraryActionPanel(
      context,
      title: onManageSeriesBackground == null ? '系列封面' : '封面与背景',
      commands: coverCommands,
    );

    List<PopupMenuEntry<LibraryMenuCommand>> workMenuItems(
      BuildContext menuContext,
    ) => [
      LibraryMenuCommand(
        '编辑系列…',
        CupertinoIcons.pencil,
        onEdit,
      ).item(menuContext),
      if (onManageSeriesBackground case final manage?)
        LibraryMenuCommand(
          '作品背景…',
          CupertinoIcons.photo_on_rectangle,
          manage,
        ).item(menuContext),
      if (summary.documents.isEmpty && coverCommands.isNotEmpty)
        LibraryMenuCommand(
          '系列封面…',
          CupertinoIcons.photo,
          showCoverActions,
        ).item(menuContext),
      if (discovery case final model?) ...[
        LibraryMenuCommand(
          '出版参考…',
          CupertinoIcons.book,
          () => showSeriesPublicationReferenceDialog(
            context,
            model: model,
            seriesId: summary.series.id.value,
          ),
        ).item(menuContext),
        const PopupMenuDivider(),
        for (final action in SeriesMetadataAction.available(
          model,
          summary.series.id.value,
        ))
          LibraryMenuCommand(
            action.label,
            switch (action) {
              SeriesMetadataAction.match ||
              SeriesMetadataAction.rematch => CupertinoIcons.search,
              SeriesMetadataAction.refresh => CupertinoIcons.arrow_clockwise,
              SeriesMetadataAction.restoreDescription =>
                CupertinoIcons.doc_text,
              SeriesMetadataAction.unlink => CupertinoIcons.xmark_circle,
            },
            model.busy
                ? null
                : () => action.run(
                    context,
                    model: model,
                    seriesId: summary.series.id.value,
                    title: summary.series.title,
                  ),
            destructive: action == SeriesMetadataAction.unlink,
          ).item(menuContext),
      ],
    ];

    List<PopupMenuEntry<LibraryMenuCommand>> linkMenuItems(
      BuildContext menuContext,
    ) => [
      for (final command in seriesResourceLinkCommands(context, summary.series))
        command.item(menuContext),
    ];

    Future<void> showContextMenu(Offset position) async {
      final command = await showLibraryContextMenu(context, position, [
        ...workMenuItems(context),
        const PopupMenuDivider(),
        ...linkMenuItems(context),
      ]);
      if (context.mounted) command?.run?.call();
    }

    final compactToolbar = CNCompactWindowToolbar.available;
    final mac = usesMacLibraryChrome(context);
    final iPad = Theme.of(context).platform == TargetPlatform.iOS;
    final palette = CNPalette.of(context);
    final showLabels =
        MediaQuery.sizeOf(context).width >= 580 &&
        MediaQuery.textScalerOf(context).scale(12) <= 16;
    final buttonStyle = mac
        ? macLibraryIconStyle(context)
        : iPad
        ? seriesVolumeTouchStyle(context)
        : CNCompactWindowToolbar.buttonStyle(context);
    Widget actionMenu(
      String label,
      IconData icon,
      PopupMenuItemBuilder<LibraryMenuCommand> items,
    ) {
      final glyph = Icon(
        icon,
        size: iPad ? 18 : 16,
        color: palette.textSecondary,
      );
      return CNPopupMenuButton<LibraryMenuCommand>(
        tooltip: label,
        icon: showLabels ? null : glyph,
        style: buttonStyle,
        padding: EdgeInsets.zero,
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        position: PopupMenuPosition.under,
        itemBuilder: items,
        onSelected: (command) => command.run?.call(),
        child: showLabels
            ? Container(
                constraints: BoxConstraints(minHeight: iPad ? 44 : 30),
                padding: EdgeInsets.symmetric(horizontal: iPad ? 10 : 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    glyph,
                    Text(
                      label,
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              )
            : null,
      );
    }

    final actions = [
      actionMenu('作品资料', CupertinoIcons.info_circle, workMenuItems),
      actionMenu('复制链接', CupertinoIcons.link, linkMenuItems),
    ];
    return Scaffold(
      primary: !compactToolbar,
      extendBodyBehindAppBar: !iPad && (!mac || !compactToolbar),
      appBar: compactToolbar
          ? CNCompactWindowToolbar(
              onBack: () => Navigator.maybePop(context),
              glassActions: !mac,
              actions: mac
                  ? [
                      CNMacControlGroup(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: actions,
                        ),
                      ),
                    ]
                  : actions,
            )
          : CNGlassAppBar(
              leadingBackground: false,
              compact: true,
              splitSurface: true,
              child: AppBar(
                backgroundColor: Colors.transparent,
                actions: actions,
                title: Text(
                  '作品详情',
                  style: TextStyle(fontSize: 13, color: palette.textSecondary),
                ),
              ),
            ),
      body: summary.documents.isEmpty
          ? SafeArea(
              bottom: false,
              child: fullSeries
                  ? CNEmptyState(
                      title: summary.series.title,
                      description: '这部作品暂无登记文件。',
                      action: relatedLinks,
                    )
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('「${storageScope ?? '当前书架'}」中已没有这部作品的文件。'),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('返回书架'),
                          ),
                        ],
                      ),
                    ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth.clamp(
                  0.0,
                  cinematic ? 1440.0 : 960.0,
                );
                final compact = width < 650;
                final railWidth = iPad
                    ? (width * .21).clamp(124.0, 164.0)
                    : (width * .25).clamp(152.0, 208.0);
                final railInset = iPad ? 12.0 : 16.0;
                final contentInset = compact ? 16.0 : (iPad ? 20.0 : 24.0);
                final headerContent = SeriesDetailHeader(
                  headlineSize: cinematic ? (compact ? 26 : 30) : null,
                  metadataSummary: cinematic
                      ? discovery != null
                            ? SeriesMetadataPanel(
                                model: discovery!,
                                seriesId: summary.series.id.value,
                                title: summary.series.title,
                                author: summary.series.author,
                                onBrowseAuthor: onBrowseAuthor,
                                appPreferences: appPreferences,
                                relatedLinks: relatedLinks,
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SeriesCredits(
                                    author: summary.series.author,
                                    onBrowseAuthor: onBrowseAuthor,
                                  ),
                                  ?relatedLinks,
                                ],
                              )
                      : null,
                  wantToRead: wantToRead,
                  onToggleWantToRead: onToggleWantToRead,
                  summary: summary,
                  onContinue: onContinue,
                  onStart: () => onOpen(firstSeriesEntry(summary)),
                  fileAvailability: fileAvailability,
                  discovery: discovery,
                  onContextMenu: showContextMenu,
                  buildShelfMenu: (compact) =>
                      _shelfMenu(context, compact: compact),
                );
                final header = SliverToBoxAdapter(child: headerContent);
                final resources = SliverToBoxAdapter(
                  key: const ValueKey('series-resource-overview'),
                  child: SeriesResourceOverviewPanel(
                    key: ValueKey(summary.series.id),
                    overview: resourceOverview,
                  ),
                );
                final description = summary.series.description?.trim() ?? '';
                final synopsis = SliverToBoxAdapter(
                  key: const ValueKey('series-description'),
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: iPad ? 12 : 16,
                      bottom: iPad ? 4 : 8,
                    ),
                    child: SeriesSynopsis(description: description),
                  ),
                );
                final coverRail = SeriesDetailCoverRail(
                  onBrowseAuthor: onBrowseAuthor,
                  summary: summary,
                  compact: compact,
                  showCover: !cinematic,
                  showSources: !cinematic,
                  readingEditions: resourceOverview.editions,
                  covers: covers,
                  key: ValueKey(coverRefresh),
                  discovery: discovery,
                  appPreferences: appPreferences,
                  relatedLinks: relatedLinks,
                  activity: personalActivity,
                  onManageCover: coverCommands.isEmpty
                      ? null
                      : showCoverActions,
                );
                final rail = SliverToBoxAdapter(
                  child: compact
                      ? coverRail
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              right: BorderSide(
                                color: CNPalette.of(context).separator,
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: EdgeInsets.only(right: railInset),
                            child: coverRail,
                          ),
                        ),
                );
                final volumes = SeriesVolumeSelection(
                  key: ValueKey((summary.series.id, editionFilter)),
                  documents: documents,
                  selectAllLabel: editionFilter.isAll ? '全选' : '全选筛选结果',
                  onRename: onRenameVolumes,
                  onCrop: onCropVolumes,
                  onQueue: onQueueVolumes,
                  onRemove: onRemoveVolumes,
                  canQueue: canQueueVolume,
                  canRemove: canRemoveVolume,
                  builder: (context, selection) => SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(
                        child: _volumeListHeading(
                          context,
                          groups,
                          activeGroup,
                          selection,
                        ),
                      ),
                      if (documents.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  editionFilter.tags.length > 1
                                      ? '没有同时符合所选标签的卷册。'
                                      : '「${editionFilter.label}」中暂无文件。',
                                ),
                                TextButton(
                                  onPressed: () => onEditionFilterChanged(
                                    const SeriesEditionFilter.all(),
                                  ),
                                  child: const Text('显示全部版本'),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        SliverLayoutBuilder(
                          builder: (context, constraints) {
                            if (cinematic) {
                              final target = _volumeLayout.galleryCoverWidth!;
                              final cardWidth = math.min(
                                constraints.crossAxisExtent,
                                iPad ? target * .88 : target,
                              );
                              return SliverToBoxAdapter(
                                child: SeriesVolumeRail(
                                  key: ValueKey((
                                    summary.series.id,
                                    editionFilter,
                                    visibleDocuments.first.document.id,
                                  )),
                                  itemCount: visibleDocuments.length,
                                  itemWidth: cardWidth,
                                  itemHeight:
                                      cardWidth / CNLayout.posterAspectRatio +
                                      (iPad
                                          ? _iPadGalleryCaptionHeight(context)
                                          : _cinematicGalleryCaptionHeight(
                                              context,
                                            )),
                                  itemBuilder: (context, index) => _volumeTile(
                                    context,
                                    visibleDocuments[index],
                                    selection,
                                  ),
                                ),
                              );
                            }
                            if (preferences.seriesVolumeLayout.galleryCoverWidth
                                case final target?) {
                              final gap = iPad ? 10.0 : 12.0;
                              final targetWidth = iPad ? target * .88 : target;
                              final columns = math.max(
                                1,
                                ((constraints.crossAxisExtent + gap) /
                                        (targetWidth + gap))
                                    .floor(),
                              );
                              final width = math.min(
                                targetWidth * 1.15,
                                (constraints.crossAxisExtent -
                                        gap * (columns - 1)) /
                                    columns,
                              );
                              final posterHeight =
                                  width / CNLayout.posterAspectRatio;
                              final trailing =
                                  constraints.crossAxisExtent -
                                  width * columns -
                                  gap * (columns - 1);
                              return SliverPadding(
                                padding: EdgeInsets.only(
                                  right: math.max(0, trailing),
                                ),
                                sliver: SliverGrid.builder(
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: columns,
                                        crossAxisSpacing: gap,
                                        mainAxisSpacing: gap,
                                        mainAxisExtent:
                                            posterHeight +
                                            (iPad
                                                ? _iPadGalleryCaptionHeight(
                                                    context,
                                                  )
                                                : _volumeGalleryTagHeight(
                                                    context,
                                                  )),
                                      ),
                                  itemCount: visibleDocuments.length,
                                  findChildIndexCallback: (key) =>
                                      key is ValueKey<DocumentId>
                                      ? documentOrder[key.value]
                                      : null,
                                  itemBuilder: (context, index) => _volumeTile(
                                    context,
                                    visibleDocuments[index],
                                    selection,
                                  ),
                                ),
                              );
                            }
                            // Leave room for the cover and status in each cell.
                            final columns =
                                preferences.seriesVolumeLayout ==
                                        SeriesVolumeLayout.adaptive &&
                                    constraints.crossAxisExtent >= 510
                                ? 2
                                : 1;
                            Widget tile(int index) => _volumeTile(
                              context,
                              visibleDocuments[index],
                              selection,
                            );
                            return SliverList.builder(
                              itemCount:
                                  (visibleDocuments.length + columns - 1) ~/
                                  columns,
                              findChildIndexCallback: (key) {
                                final index = key is ValueKey<DocumentId>
                                    ? documentOrder[key.value]
                                    : null;
                                return index != null && index % columns == 0
                                    ? index ~/ columns
                                    : null;
                              },
                              itemBuilder: (context, row) {
                                final first = row * columns;
                                if (columns == 1) return tile(first);
                                return Table(
                                  key: _VolumePairKey(
                                    visibleDocuments[first].document.id,
                                  ),
                                  columnWidths: const {1: FixedColumnWidth(12)},
                                  defaultVerticalAlignment:
                                      TableCellVerticalAlignment
                                          .intrinsicHeight,
                                  children: [
                                    TableRow(
                                      children: [
                                        tile(first),
                                        const SizedBox.shrink(),
                                        first + 1 < visibleDocuments.length
                                            ? tile(first + 1)
                                            : const SizedBox.shrink(),
                                      ],
                                    ),
                                  ],
                                );
                              },
                            );
                          },
                        ),
                    ],
                  ),
                );
                if (cinematic) {
                  Widget cinematicHeader(Uri? backgroundUri) =>
                      SeriesCinematicHero(
                        summary: summary,
                        covers: covers,
                        coverRefresh: coverRefresh,
                        backgroundUri: backgroundUri,
                        header: headerContent,
                        synopsis:
                            description.isNotEmpty &&
                                preferences.seriesDescriptionPosition ==
                                    SeriesInfoPosition.aboveVolumes
                            ? SeriesSynopsis(description: description)
                            : null,
                        onManageCover: coverCommands.isEmpty
                            ? null
                            : showCoverActions,
                      );
                  return _SeriesDetailScrollView(
                    builder: (scrollController) => Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(
                        width: width,
                        child: CustomScrollView(
                          controller: scrollController,
                          slivers: [
                            SliverPadding(
                              padding: EdgeInsets.only(
                                top: mac && compactToolbar
                                    ? 0
                                    : MediaQuery.paddingOf(context).top,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: background == null
                                    ? cinematicHeader(null)
                                    : ValueListenableBuilder<Uri?>(
                                        valueListenable: background!,
                                        builder: (_, uri, _) =>
                                            cinematicHeader(uri),
                                      ),
                              ),
                            ),
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                contentInset,
                                8,
                                contentInset,
                                32,
                              ),
                              sliver: SliverMainAxisGroup(
                                slivers: [
                                  if (preferences
                                          .seriesResourceOverviewPosition ==
                                      SeriesInfoPosition.aboveVolumes)
                                    resources,
                                  volumes,
                                  if (description.isNotEmpty &&
                                      preferences.seriesDescriptionPosition ==
                                          SeriesInfoPosition.belowVolumes)
                                    synopsis,
                                  if (preferences
                                          .seriesResourceOverviewPosition ==
                                      SeriesInfoPosition.belowVolumes)
                                    resources,
                                  SliverPadding(
                                    padding: const EdgeInsets.only(top: 24),
                                    sliver: SliverToBoxAdapter(
                                      child: coverRail,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                return _SeriesDetailScrollView(
                  builder: (scrollController) => Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: width,
                      child: CustomScrollView(
                        controller: scrollController,
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              contentInset,
                              mac && compactToolbar
                                  ? 12
                                  : MediaQuery.paddingOf(context).top,
                              contentInset,
                              32,
                            ),
                            sliver: compact
                                ? SliverMainAxisGroup(
                                    slivers: [
                                      header,
                                      SliverPadding(
                                        padding: EdgeInsets.only(
                                          top: iPad ? 10 : 16,
                                        ),
                                        sliver: rail,
                                      ),
                                      if (description.isNotEmpty &&
                                          preferences
                                                  .seriesDescriptionPosition ==
                                              SeriesInfoPosition.aboveVolumes)
                                        synopsis,
                                      if (preferences
                                              .seriesResourceOverviewPosition ==
                                          SeriesInfoPosition.aboveVolumes)
                                        resources,
                                      volumes,
                                      if (description.isNotEmpty &&
                                          preferences
                                                  .seriesDescriptionPosition ==
                                              SeriesInfoPosition.belowVolumes)
                                        synopsis,
                                      if (preferences
                                              .seriesResourceOverviewPosition ==
                                          SeriesInfoPosition.belowVolumes)
                                        resources,
                                    ],
                                  )
                                : SliverCrossAxisGroup(
                                    slivers: [
                                      SliverConstrainedCrossAxis(
                                        maxExtent: railWidth + railInset,
                                        sliver: rail,
                                      ),
                                      SliverCrossAxisExpanded(
                                        flex: 1,
                                        sliver: SliverPadding(
                                          padding: EdgeInsets.only(
                                            left: iPad ? 14 : 20,
                                          ),
                                          sliver: SliverMainAxisGroup(
                                            slivers: [
                                              header,
                                              if (description.isNotEmpty &&
                                                  preferences
                                                          .seriesDescriptionPosition ==
                                                      SeriesInfoPosition
                                                          .aboveVolumes)
                                                synopsis,
                                              if (preferences
                                                      .seriesResourceOverviewPosition ==
                                                  SeriesInfoPosition
                                                      .aboveVolumes)
                                                resources,
                                              volumes,
                                              if (description.isNotEmpty &&
                                                  preferences
                                                          .seriesDescriptionPosition ==
                                                      SeriesInfoPosition
                                                          .belowVolumes)
                                                synopsis,
                                              if (preferences
                                                      .seriesResourceOverviewPosition ==
                                                  SeriesInfoPosition
                                                      .belowVolumes)
                                                resources,
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _volumeTile(
    BuildContext context,
    LibraryEntry entry,
    SeriesVolumeSelectionControls selection,
  ) {
    final id = entry.document.id;
    final imported = storage.imported.contains(id);
    final downloaded = storage.downloaded.contains(id);
    final importCopy = storage.managedImports[id];
    final fileSelection = selection.forEntry(entry);
    final showUpload =
        imported &&
        storage.availableLocal.contains(id) &&
        !downloaded &&
        !entry.isSyncedOnly &&
        entry.baiduUpload == null &&
        !storage.remote.contains(id);
    final row = _SeriesVolumeRow(
      layout: _volumeLayout,
      showGalleryTitle: _cinematic,
      readingStyle: appPreferences.value.volumeReadingStyle,
      hasHiddenPublicationVersions: hiddenVersionPublications.contains(
        entry.publication.id,
      ),
      onFolderSettings: onFolderSettingsVolume == null
          ? null
          : () => onFolderSettingsVolume!(entry),
      onRemark: onRemarkVolume == null ? null : () => onRemarkVolume!(entry),
      onDownload: downloadAction?.call(entry),
      onSendToKindle: onSendToKindle == null
          ? null
          : () => onSendToKindle!(entry),
      onReview: onReviewVolume == null ? null : () => onReviewVolume!(entry),
      onRenameVolume: onRenameVolume == null
          ? null
          : () => onRenameVolume!(entry),
      onEditEditorial: onEditEditorial == null
          ? null
          : () => onEditEditorial!(entry),
      loadFilePaths: loadFilePaths == null ? null : () => loadFilePaths!(entry),
      onCropCover: onCropBookCover == null
          ? null
          : () => onCropBookCover!(entry),
      onResetCover: onResetBookCover == null
          ? null
          : () => onResetBookCover!(entry),
      openMetadataDocument: openMetadataDocument,
      loadMetadata: loadMetadata,
      entry: entry,
      availability: fileAvailability(entry),
      covers: covers,
      coverRefresh: coverRefresh,
      offline: offline,
      downloadQueue: downloadQueue,
      onOpen: () => onOpen(entry),
      selected: fileSelection.selected,
      onToggleSelection: fileSelection.onToggle,
      onShowChapters: onShowChapters == null || !supportsSeriesChapters(entry)
          ? null
          : () => onShowChapters!(entry),
      onBookShelves: () => onBookShelves(entry),
      onToggleRead: () => onToggleRead(entry),
      onEdition: () => onEdition(entry),
      onMove: () => onMove(entry),
      imported: imported,
      downloaded: downloaded,
      showUpload: showUpload,
      onUpload:
          showUpload &&
              importCopy != null &&
              onUpload != null &&
              canSyncReadingProgress((
                format: entry.document.format.name,
                fingerprint: entry.document.fingerprint ?? '',
                pageCount: entry.document.pageCount,
              ))
          ? () => onUpload!(entry, importCopy)
          : null,
      onRemoveLocal: imported && onRemoveLocal != null
          ? () => onRemoveLocal!(entry)
          : null,
      onRemoveDownload: onRemoveDownload == null
          ? null
          : () => onRemoveDownload!(entry),
      onPermanentlyDelete: onPermanentlyDelete == null
          ? null
          : () => onPermanentlyDelete!(entry),
      remoteRelocationAction: remoteRelocationAction,
    );
    if (_volumeLayout.galleryCoverWidth != null) {
      return KeyedSubtree(key: ValueKey(id), child: row);
    }
    return Stack(
      key: ValueKey(id),
      children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: row),
        PositionedDirectional(
          start: 0,
          end: 0,
          top: 0,
          child: Divider(height: 1, color: CNPalette.of(context).separator),
        ),
      ],
    );
  }

  Widget _volumeListHeading(
    BuildContext context,
    List<SeriesVolumeGroup> groups,
    int activeGroup,
    SeriesVolumeSelectionControls selection,
  ) {
    final palette = CNPalette.of(context);
    final mac = usesMacLibraryChrome(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    void selectGroup(int index) =>
        onVolumeGroupChanged(groups[index].entries.first.document.id);
    final showChapters = onShowChapters;
    final preferences = appPreferences.value;
    final currentLayout = _volumeLayout;
    final gallery = currentLayout.galleryCoverWidth != null;
    final editionOptions = seriesEditionOptions(
      summary.documents,
      selected: editionFilter,
    );
    final heading = Semantics(
      header: true,
      child: Text(
        '卷册列表',
        key: const ValueKey('series-volume-list-heading'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: mac ? 15 : 16, fontWeight: FontWeight.w600),
      ),
    );

    void saveDisplaySetting(VoidCallback save) {
      try {
        save();
      } catch (_) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('显示设置未能保存，请检查本机存储权限后重试。')));
      }
    }

    final editorial = EditorialAccessScope.maybeOf(context);
    final metadataCommand =
        editorial != null && editorial.supported && summary.documents.isNotEmpty
        ? LibraryMenuCommand('卷册资料…', CupertinoIcons.doc_text, () {
            if (context.mounted) {
              unawaited(editorial.openSeries(context, summary.series.id));
            }
          })
        : null;
    final batchCommands = [
      if (onBatchEdition case final batch?)
        LibraryMenuCommand(
          '批量设置版本…',
          CupertinoIcons.doc_on_doc,
          () => batch({
            if (groups.length > 1)
              for (final entry in groups[activeGroup].entries)
                entry.document.id,
          }),
        ),
      if (onFillDirectoryEditions != null)
        LibraryMenuCommand(
          fillingDirectoryEditions ? '正在识别目录版别…' : '从目录补齐全系列版别',
          CupertinoIcons.folder,
          fillingDirectoryEditions ? null : onFillDirectoryEditions,
        ),
      if (onFillMangaTag != null && summary.documents.isNotEmpty)
        LibraryMenuCommand(
          fillingMangaTag ? '正在读取全系列 MangaTag 侧车…' : '从 MangaTag 补齐全系列资料',
          CupertinoIcons.doc_text,
          fillingMangaTag ? null : onFillMangaTag,
        ),
      if (onRepairCovers != null && summary.documents.isNotEmpty)
        LibraryMenuCommand(
          repairingCovers ? '正在补齐全系列卷册封面…' : '补齐全系列卷册封面',
          CupertinoIcons.arrow_clockwise,
          repairingCovers ? null : onRepairCovers,
        ),
    ];
    final hasManagement = metadataCommand != null || batchCommands.isNotEmpty;

    Widget batchTool() => SeriesVolumeMenuButton<LibraryMenuCommand>(
      key: const ValueKey('series-volume-batch-tools'),
      tooltip: '卷册管理',
      icon: CupertinoIcons.square_stack_3d_up,
      itemBuilder: (context) => [
        if (metadataCommand != null) metadataCommand.item(context),
        if (metadataCommand != null && batchCommands.isNotEmpty)
          const PopupMenuDivider(),
        for (final command in batchCommands) command.item(context),
      ],
      onSelected: (command) => command.run?.call(),
    );

    Widget controls({required bool compact, required bool includeBatch}) {
      final gap = compact ? 1.0 : 4.0;
      final displayControls = [
        ?selection.toggleButton,
        if (includeBatch && hasManagement) batchTool(),
        if (!_cinematic)
          IconButton(
            key: const ValueKey('series-volume-view-toggle'),
            tooltip: gallery ? '切换到卷册列表' : '切换到卷册画廊',
            style: mac
                ? macLibraryIconStyle(context, size: const Size.square(32))
                : touch
                ? seriesVolumeTouchStyle(context)
                : CNCompactWindowToolbar.buttonStyle(context),
            onPressed: () =>
                saveDisplaySetting(appPreferences.toggleSeriesVolumeView),
            icon: Icon(
              gallery
                  ? CupertinoIcons.list_bullet
                  : CupertinoIcons.square_grid_2x2,
              size: 16,
            ),
          ),
        SeriesVolumeMenuButton<Object>(
          key: const ValueKey('series-display-settings'),
          tooltip: '卷册显示设置',
          icon: CupertinoIcons.slider_horizontal_3,
          onSelected: (value) => saveDisplaySetting(() {
            if (value is SeriesVolumeLayout) {
              if (_cinematic) {
                appPreferences.setSeriesCinematicVolumeLayout(value);
              } else {
                appPreferences.setSeriesVolumeLayout(value);
              }
            } else if (value is SeriesDetailStyle) {
              appPreferences.setSeriesDetailStyle(value);
            } else if (value is int) {
              if (groups.isNotEmpty) {
                onVolumeGroupChanged(
                  groups[activeGroup].entries.first.document.id,
                );
              }
              appPreferences.setSeriesVolumesPerPage(value);
            }
          }),
          itemBuilder: (_) => [
            for (final style in SeriesDetailStyle.values)
              CNCheckedMenuItem(
                value: style,
                checked: preferences.seriesDetailStyle == style,
                child: Text(style.label),
              ),
            const PopupMenuDivider(),
            for (final layout in SeriesVolumeLayout.values)
              if ((layout.galleryCoverWidth != null) == gallery)
                CNCheckedMenuItem(
                  value: layout,
                  checked: currentLayout == layout,
                  child: Text(layout.label),
                ),
            const PopupMenuDivider(),
            for (final size in AppPreferences.seriesPageSizes)
              CNCheckedMenuItem(
                value: size,
                checked: preferences.seriesVolumesPerPage == size,
                child: Text('每页 $size 卷'),
              ),
          ],
        ),
      ];
      final pagingControls = [
        SeriesEditionFilterMenu(
          options: editionOptions,
          selected: editionFilter,
          onChanged: onEditionFilterChanged,
        ),
        if (groups.length > 1) ...[
          SeriesVolumeMenuButton<int>(
            key: const ValueKey('series-group-menu'),
            tooltip: '选择卷册范围',
            icon: CupertinoIcons.list_bullet_indent,
            initialValue: activeGroup,
            onSelected: selectGroup,
            itemBuilder: (_) => [
              for (final (index, group) in groups.indexed)
                CNCheckedMenuItem(
                  value: index,
                  checked: index == activeGroup,
                  child: Text(group.label),
                ),
            ],
          ),
          IconButton(
            tooltip: '上一组卷册',
            padding: EdgeInsets.zero,
            visualDensity: touch
                ? VisualDensity.standard
                : VisualDensity.compact,
            constraints: touch
                ? const BoxConstraints.tightFor(width: 44, height: 44)
                : const BoxConstraints.tightFor(width: 28, height: 32),
            style: mac
                ? macLibraryIconStyle(context, size: const Size(28, 32))
                : touch
                ? seriesVolumeTouchStyle(context)
                : IconButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    hoverColor: palette.hover,
                  ),
            onPressed: activeGroup > 0
                ? () => selectGroup(activeGroup - 1)
                : null,
            icon: const Icon(CupertinoIcons.chevron_left, size: 14),
          ),
          IconButton(
            tooltip: '下一组卷册',
            padding: EdgeInsets.zero,
            visualDensity: touch
                ? VisualDensity.standard
                : VisualDensity.compact,
            constraints: touch
                ? const BoxConstraints.tightFor(width: 44, height: 44)
                : const BoxConstraints.tightFor(width: 28, height: 32),
            style: mac
                ? macLibraryIconStyle(context, size: const Size(28, 32))
                : touch
                ? seriesVolumeTouchStyle(context)
                : IconButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    hoverColor: palette.hover,
                  ),
            onPressed: activeGroup < groups.length - 1
                ? () => selectGroup(activeGroup + 1)
                : null,
            icon: const Icon(CupertinoIcons.chevron_right, size: 14),
          ),
        ],
      ];
      final actions = SeriesVolumeActions<_VolumeSort>(
        key: const ValueKey('series-volume-actions'),
        onSort: onSort,
        onShowChapters: showChapters == null ? null : () => showChapters(null),
        sortItems: (_) => [
          for (final value in _VolumeSort.values)
            CNCheckedMenuItem(
              value: value,
              checked: value == sort,
              child: Text(value.label),
            ),
        ],
      );
      final tools = Wrap(
        key: const ValueKey('series-volume-tools'),
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: mac ? 6 : gap,
        runSpacing: mac ? 4 : gap,
        children: [
          if (mac) ...[
            for (final items in [
              displayControls,
              pagingControls,
              [actions],
            ])
              Row(mainAxisSize: MainAxisSize.min, children: items),
          ] else ...[
            ...displayControls,
            ...pagingControls,
            actions,
          ],
        ],
      );
      return mac ? CNMacControlGroup(child: tools) : tools;
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (storageScope != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Text(
                '仅显示「$storageScope」中的文件',
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 560;
              final batchInToolbar = constraints.maxWidth >= 400;
              final controlRow = controls(
                compact: compact,
                includeBatch: batchInToolbar,
              );
              const key = ValueKey('series-volume-toolbar');
              final toolbar = (mac || touch) && constraints.maxWidth < 360
                  ? Column(
                      key: key,
                      spacing: 6,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [heading, controlRow],
                    )
                  : Row(
                      key: key,
                      children: [
                        Expanded(child: heading),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(0, constraints.maxWidth - 52),
                          ),
                          child: controlRow,
                        ),
                      ],
                    );
              if (batchInToolbar || !hasManagement) return toolbar;
              return Column(
                children: [
                  toolbar,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: batchTool(),
                  ),
                ],
              );
            },
          ),
          if (!editionFilter.isAll)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (editionFilter.isUntagged)
                    const EditionTag(label: '未标注')
                  else
                    for (final label in editionFilter.tags)
                      EditionTag(label: label),
                  TextButton(
                    onPressed: () =>
                        onEditionFilterChanged(const SeriesEditionFilter.all()),
                    style: TextButton.styleFrom(
                      minimumSize: Size(0, touch ? 44 : 26),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    child: const Text('清除筛选'),
                  ),
                ],
              ),
            ),
          if (_cinematic && groups.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${groups[activeGroup].label} · 第 ${activeGroup + 1} / ${groups.length} 组',
                key: const ValueKey('series-cinematic-page-range'),
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
            ),
          ?selection.actionBar,
        ],
      ),
    );
  }

  Widget _shelfMenu(BuildContext context, {required bool compact}) {
    final palette = CNPalette.of(context);
    final mac = usesMacLibraryChrome(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    final selectedShelves = seriesShelves.toSet();
    return CNPopupMenuButton<VoidCallback>(
      position: PopupMenuPosition.under,
      tooltip: '收藏到书架',
      icon: compact
          ? const Icon(CupertinoIcons.folder_badge_plus, size: 17)
          : null,
      style: compact
          ? (mac
                ? macLibraryIconStyle(context)
                : touch
                ? seriesVolumeTouchStyle(context)
                : CNCompactWindowToolbar.buttonStyle(context))
          : null,
      borderRadius: mac
          ? BorderRadius.circular(macLibraryGroupRadius)
          : CNRadius.pill,
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        for (final shelf in shelves)
          CNCheckedMenuItem(
            value: () => onToggleShelf(shelf.id),
            checked: selectedShelves.contains(shelf.id),
            child: Text(shelf.title, overflow: TextOverflow.ellipsis),
          ),
        if (shelves.isNotEmpty) const PopupMenuDivider(height: 8),
        PopupMenuItem(
          value: onCreateShelf,
          height: touch ? 44 : 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: const Row(
            children: [
              SizedBox(width: 22, child: Icon(CupertinoIcons.plus, size: 15)),
              Text('新建书架…'),
            ],
          ),
        ),
      ],
      child: compact
          ? null
          : Ink(
              decoration: mac
                  ? macLibraryControlGroup(context)
                  : ShapeDecoration(
                      color: palette.hover.withValues(alpha: .6),
                      shape: const StadiumBorder(),
                    ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              height: SeriesDetailHeader.actionHeight(context),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '收藏到书架',
                    style: TextStyle(
                      fontSize: 13,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(
                    CupertinoIcons.chevron_down,
                    size: 11,
                    color: palette.textSecondary,
                  ),
                ],
              ),
            ),
    );
  }
}

class _SeriesDetailScrollView extends StatefulWidget {
  const _SeriesDetailScrollView({required this.builder});

  final Widget Function(ScrollController controller) builder;

  @override
  State<_SeriesDetailScrollView> createState() =>
      _SeriesDetailScrollViewState();
}

class _SeriesDetailScrollViewState extends State<_SeriesDetailScrollView> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    return RawScrollbar(
      key: const ValueKey('series-detail-scrollbar'),
      controller: _controller,
      thumbVisibility: !touch,
      interactive: true,
      scrollbarOrientation: ScrollbarOrientation.right,
      crossAxisMargin: 0,
      mainAxisMargin: 4,
      thickness: touch ? 4 : 6,
      radius: Radius.circular(touch ? 2 : 3),
      child: widget.builder(_controller),
    );
  }
}

class _VolumePairKey extends ValueKey<DocumentId> {
  const _VolumePairKey(super.value);
}

double _volumeGalleryTagHeight(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10.5) * 1.2 + 9;

double _cinematicGalleryCaptionHeight(BuildContext context) =>
    _volumeGalleryTagHeight(context) +
    MediaQuery.textScalerOf(context).scale(12) * 1.3 * 2 +
    MediaQuery.textScalerOf(context).scale(11) * 1.3 +
    9;

double _iPadGalleryCaptionHeight(BuildContext context) => math.max(
  44,
  _volumeGalleryTagHeight(context) +
      MediaQuery.textScalerOf(context).scale(13) * 1.2 +
      5,
);

class _SeriesVolumeRow extends StatelessWidget {
  final Future<ComicDocument> Function(DocumentId) openMetadataDocument;
  final Future<ComicInfo?> Function(DocumentId) loadMetadata;
  final Future<List<BookFilePath>> Function()? loadFilePaths;
  const _SeriesVolumeRow({
    this.layout = SeriesVolumeLayout.adaptive,
    this.showGalleryTitle = false,
    this.readingStyle = VolumeReadingStyle.buttons,
    this.hasHiddenPublicationVersions = false,
    this.onSendToKindle,
    this.onDownload,
    this.onReview,
    this.onRemark,
    this.onFolderSettings,
    required this.openMetadataDocument,
    required this.loadMetadata,
    this.loadFilePaths,
    this.onRenameVolume,
    this.onEditEditorial,
    required this.entry,
    required this.availability,
    this.covers,
    this.coverRefresh = 0,
    this.onCropCover,
    this.onResetCover,
    this.offline,
    this.downloadQueue,
    required this.onOpen,
    this.selected,
    this.onToggleSelection,
    this.onShowChapters,
    required this.onBookShelves,
    required this.onToggleRead,
    required this.onEdition,
    required this.onMove,
    this.imported = false,
    this.downloaded = false,
    this.showUpload = false,
    this.onUpload,
    this.onRemoveLocal,
    this.onRemoveDownload,
    this.onPermanentlyDelete,
    this.remoteRelocationAction,
  });

  final LibraryEntry entry;
  final SeriesVolumeLayout layout;
  final bool showGalleryTitle;
  final VolumeReadingStyle readingStyle;
  final VoidCallback? onRenameVolume;
  final VoidCallback? onEditEditorial;
  final VoidCallback? onReview, onSendToKindle, onDownload;
  final VoidCallback? onRemark;
  final VoidCallback? onFolderSettings;
  final VoidCallback? onCropCover, onResetCover;
  final LibraryFileAvailability availability;
  final CoverCache? covers;
  final int coverRefresh;
  final OfflineCoordinator? offline;
  final DownloadQueue? downloadQueue;
  final VoidCallback onOpen;
  final bool? selected;
  final VoidCallback? onToggleSelection;
  final VoidCallback? onShowChapters;
  final VoidCallback onBookShelves;
  final VoidCallback onToggleRead;
  final VoidCallback onEdition;
  final bool hasHiddenPublicationVersions;
  final VoidCallback onMove;
  final bool imported;
  final bool downloaded;
  final bool showUpload;
  final VoidCallback? onUpload;
  final VoidCallback? onRemoveLocal, onRemoveDownload;
  final VoidCallback? onPermanentlyDelete;
  final RemoteFileRelocationAction? Function(LibraryEntry)?
  remoteRelocationAction;

  @override
  Widget build(BuildContext context) => LibraryCardHover(builder: _buildCard);

  Widget _buildCard(BuildContext context, bool showDetails) {
    final palette = CNPalette.of(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    final title = volumeDisplayName(entry, includeVolumeTitle: true);
    final fullTitle = publicationFullName(entry);
    final editions = editionLabelsForEntry(entry);
    final unsupported = DocumentCapabilities.all.unavailableReason(
      entry.document.format,
    );
    final onTap = selected != null
        ? onToggleSelection
        : unsupported == null
        ? onOpen
        : null;
    final unavailable = availability != LibraryFileAvailability.readable;
    final preparing = entry.document.needsPreparation && !unavailable;
    final pageCount = entry.document.pageCount;
    final tinted = readingStyle == VolumeReadingStyle.tinted;
    final readingStatus = entry.isRead
        ? '已读'
        : entry.isReading
        ? '在读'
        : '未读';
    final savedPage = entry.progress?.pageIndex;
    final currentPage = !preparing && savedPage != null && pageCount > 0
        ? (savedPage + 1).clamp(1, pageCount)
        : null;
    late final cinematicPosition = unavailable
        ? '暂不可读'
        : entry.isRead
        ? '已读${pageCount > 0 ? ' · $pageCount 页' : ''}'
        : entry.hasResumePosition && savedPage != null
        ? pageCount > 0
              ? '第 ${(savedPage + 1).clamp(1, pageCount)} / $pageCount 页'
              : '第 ${savedPage + 1} 页 · 总页数未知'
        : pageCount > 0
        ? '未读 · $pageCount 页'
        : '未读 · 页数未知';
    final details = [
      if (touch || tinted) readingStatus,
      if (touch && !unavailable && (imported || downloaded)) '离线可读',
      if (currentPage == null && pageCount > 0) '$pageCount 页',
    ].join(' · ');
    final readColor = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8AC7AC)
        : const Color(0xFF347C68);
    final tileTint = !tinted
        ? null
        : entry.isRead
        ? readColor.withValues(alpha: palette.dark ? .19 : .13)
        : entry.isReading
        ? palette.accent.withValues(alpha: palette.dark ? .12 : .08)
        : null;
    final toggleReadLabel = entry.isRead ? '标为未读' : '标为已读';
    final compact = layout == SeriesVolumeLayout.compact;
    final comfortable = layout == SeriesVolumeLayout.comfortable;
    final coverHeight = compact
        ? 50.0
        : comfortable
        ? (touch ? 86.0 : 96.0)
        : (touch ? 74.0 : 84.0);
    const detailFontSize = 11.0;
    const detailLineHeight = 1.25;
    final detailStyle = TextStyle(
      fontSize: detailFontSize,
      height: detailLineHeight,
      color: palette.textSecondary,
    );
    final statusLabel = preparing
        ? (entry.document.preparationError == null
              ? (entry.document.format == DocumentFormat.pdf
                    ? '正在缓存 PDF 并解析 · 点击打开'
                    : '准备页数与封面 · 点击优先打开')
              : '解析失败 · 点击重试')
        : null;
    const detailsSize = Size.square(22);
    ButtonStyle actionStyle({Color? foregroundColor}) {
      return touch
          ? seriesVolumeTouchStyle(context, foreground: foregroundColor)
          : CNCompactWindowToolbar.buttonStyle(
              context,
              foregroundColor: foregroundColor,
            );
    }

    final canShowDetails = selected == null && canShowBookMetadata(entry);
    final metadataAction = !touch && showDetails && canShowDetails
        ? SizedBox.square(
            dimension: detailsSize.width,
            child: IconButton(
              tooltip: '文件详情',
              style: actionStyle().copyWith(
                fixedSize: WidgetStatePropertyAll(detailsSize),
                minimumSize: WidgetStatePropertyAll(detailsSize),
              ),
              onPressed: () => showBookMetadata(
                context,
                entry,
                openDocument: openMetadataDocument,
                loadMetadata: loadMetadata,
                loadFilePaths: loadFilePaths,
                covers: covers,
                onEditEditorial: onEditEditorial,
              ),
              icon: const Icon(CupertinoIcons.info_circle, size: 16),
            ),
          )
        : null;
    final readAction = IconButton(
      tooltip: toggleReadLabel,
      isSelected: entry.isRead,
      onPressed: onToggleRead,
      style: actionStyle(
        foregroundColor: entry.isRead
            ? readColor.withValues(alpha: .64)
            : palette.textSecondary.withValues(alpha: .62),
      ),
      icon: const Icon(CupertinoIcons.circle, size: 16),
      selectedIcon: const Icon(CupertinoIcons.circle_filled, size: 14),
    );
    final Widget? storageAction;
    if (showUpload && touch) {
      storageAction = null;
    } else if (showUpload) {
      storageAction = onUpload != null
          ? IconButton(
              tooltip: '上传到百度网盘',
              onPressed: onUpload,
              style: actionStyle(foregroundColor: palette.accent),
              icon: const Icon(CupertinoIcons.cloud_upload, size: 16),
            )
          : Tooltip(
              message: '尚未上传网盘',
              child: SizedBox.square(
                dimension: 30,
                child: Icon(
                  CupertinoIcons.cloud_upload,
                  size: 16,
                  color: palette.textSecondary,
                ),
              ),
            );
    } else if (unsupported == null &&
        offline != null &&
        !entry.isSyncedOnly &&
        (!imported || downloaded)) {
      storageAction = OfflineActions(
        coordinator: offline!,
        queue: supportsQueuedDownload(entry.document.format)
            ? downloadQueue
            : null,
        documentId: entry.document.id,
        compact: true,
        iconOnly: true,
        showRemoveAction: false,
        compactActionSize: touch ? 44 : null,
      );
    } else {
      storageAction = null;
    }
    final selectionMark = selected == null
        ? null
        : SizedBox.square(
            dimension: 30,
            child: Icon(
              selected!
                  ? CupertinoIcons.checkmark_square_fill
                  : CupertinoIcons.square,
              size: 17,
              color: selected! ? palette.accent : palette.textSecondary,
            ),
          );
    final localMark = imported
        ? Tooltip(
            message: '本地导入',
            child: Icon(
              CupertinoIcons.desktopcomputer,
              size: 13,
              color: palette.textSecondary,
            ),
          )
        : null;
    final gallery = layout.galleryCoverWidth != null;
    Widget? decorateAction(Widget? child) => gallery && child != null
        ? Material(
            color: palette.surfaceElevated.withValues(alpha: .95),
            borderRadius: CNRadius.control,
            child: child,
          )
        : child;
    final trailingActions = touch
        ? VolumeCardActions(
            horizontal: true,
            details: CNPopupMenuButton<LibraryMenuCommand>(
              tooltip: '本卷更多操作',
              padding: EdgeInsets.zero,
              position: PopupMenuPosition.under,
              style: actionStyle(),
              icon: gallery
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated.withValues(alpha: .95),
                        borderRadius: CNRadius.control,
                      ),
                      child: const SizedBox.square(
                        dimension: 25,
                        child: Icon(CupertinoIcons.ellipsis, size: 16),
                      ),
                    )
                  : const Icon(CupertinoIcons.ellipsis, size: 18),
              itemBuilder: _menuItems,
              onSelected: (command) => command.run?.call(),
            ),
            storage: gallery ? null : storageAction,
            selection: decorateAction(selectionMark),
          )
        : VolumeCardActions(
            reserveDetails: canShowDetails,
            compact: compact,
            details: decorateAction(metadataAction),
            readStatus: tinted ? null : decorateAction(readAction),
            storage: decorateAction(storageAction),
            local: decorateAction(localMark),
            selection: decorateAction(selectionMark),
          );
    final cover = ComicCover(
      title: entry.publication.title,
      document: entry.document,
      seriesCover: entry.publication.coverUri,
      cache: covers,
      key: ValueKey(coverRefresh),
      centerInFrame: true,
    );
    final card = gallery
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _galleryCover(
                  context,
                  title: title,
                  cover: cover,
                  progress: currentPage == null
                      ? null
                      : currentPage / pageCount,
                  actions: trailingActions,
                  readTint: tileTint,
                  onTap: onTap,
                ),
              ),
              if (touch)
                _iPadGalleryCaption(
                  context,
                  title: title,
                  editions: editions,
                  status: unavailable ? '暂不可读' : readingStatus,
                  storageAction: selected == null ? storageAction : null,
                )
              else if (showGalleryTitle)
                SizedBox(
                  height: _cinematicGalleryCaptionHeight(context),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          key: ValueKey((
                            'series-volume-caption',
                            entry.document.id,
                          )),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.3,
                            color: palette.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        Tooltip(
                          message: cinematicPosition,
                          child: Text(
                            cinematicPosition,
                            key: ValueKey((
                              'series-volume-position',
                              entry.document.id,
                            )),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.3,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        EditionTags.labels(editions, compact: true),
                      ],
                    ),
                  ),
                )
              else
                SizedBox(
                  height: _volumeGalleryTagHeight(context),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: EditionTags.labels(editions, compact: true),
                  ),
                ),
            ],
          )
        : LayoutBuilder(
            builder: (context, constraints) {
              final verticalPadding = compact ? 3.0 : (touch ? 5.0 : 6.0);
              final minimumHeight = math.max(
                coverHeight,
                trailingActions.minimumHeightFor(context),
              );
              final contentHeight = constraints.hasBoundedHeight
                  ? math.max(
                      minimumHeight,
                      constraints.maxHeight - 2 * verticalPadding,
                    )
                  : minimumHeight;
              return ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                onTap: onTap,
                selected: selected ?? false,
                selectedColor: palette.textPrimary,
                tileColor: tileTint,
                selectedTileColor: palette.accent.withValues(alpha: .09),
                hoverColor: palette.hover.withValues(alpha: .5),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                horizontalTitleGap: 4,
                minTileHeight: contentHeight + 2 * verticalPadding,
                minVerticalPadding: verticalPadding,
                title: Row(
                  children: [
                    SizedBox(
                      width: coverHeight * 2 / 3,
                      height: coverHeight,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: cover,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: contentHeight),
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: compact || touch ? 0 : 10,
                            bottom: editions.isNotEmpty && !compact && !touch
                                ? 4
                                : 0,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: compact || touch
                                ? MainAxisAlignment.center
                                : MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 3,
                            children: [
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: compact ? 2 : 3,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Tooltip(
                                          message: fullTitle == title
                                              ? title
                                              : '$title\n$fullTitle',
                                          triggerMode:
                                              TooltipTriggerMode.manual,
                                          child: Text(
                                            title,
                                            maxLines: compact ? 1 : 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (details.isNotEmpty)
                                    Text(
                                      details,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: detailStyle.copyWith(
                                        color: palette.textTertiary,
                                      ),
                                    ),
                                  if (currentPage != null)
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              right: 6,
                                            ),
                                            child: SizedBox(
                                              width: compact ? 34 : 62,
                                              child: LinearProgressIndicator(
                                                value: currentPage / pageCount,
                                                minHeight: 3,
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                                color: palette.accent,
                                                backgroundColor:
                                                    palette.progressTrack,
                                                semanticsLabel: '阅读进度',
                                              ),
                                            ),
                                          ),
                                        ),
                                        Flexible(
                                          flex: 2,
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              '第 $currentPage / $pageCount 页',
                                              maxLines: 1,
                                              style: detailStyle,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  else if (statusLabel != null)
                                    Text(
                                      statusLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: detailStyle,
                                    ),
                                  if (unsupported != null)
                                    Text(unsupported, style: detailStyle)
                                  else if (unavailable)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        availability ==
                                                LibraryFileAvailability
                                                    .disconnected
                                            ? '暂不可读 · 来源账号未连接'
                                            : touch
                                            ? (entry.isSyncedOnly
                                                  ? '已同步 · 此设备暂不可读'
                                                  : '此设备暂不可读')
                                            : entry.originLocations.isNotEmpty
                                            ? '暂不可读 · ${entry.originLocations.first}'
                                            : entry.isSyncedOnly
                                            ? '已同步 · 此 Mac 暂不可读'
                                            : '此 Mac 暂不可读',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: detailStyle,
                                      ),
                                    ),
                                  if (entry.baiduUpload != null &&
                                      !entry.isSyncedOnly)
                                    Text('已关联百度网盘副本', style: detailStyle),
                                ],
                              ),
                              if (editions.isNotEmpty)
                                EditionTags.labels(editions, compact: compact),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    SizedBox(
                      height: contentHeight,
                      child: Center(child: trailingActions),
                    ),
                  ],
                ),
              );
            },
          );
    if (selected != null) return card;

    Future<void> openMenu(Offset position) async {
      final command = await showLibraryContextMenu(
        context,
        position,
        _menuItems(context),
      );
      if (context.mounted) command?.run?.call();
    }

    return GestureDetector(
      onSecondaryTapUp: (details) => openMenu(details.globalPosition),
      onLongPressStart: (details) => openMenu(details.globalPosition),
      child: card,
    );
  }

  Widget _iPadGalleryCaption(
    BuildContext context, {
    required String title,
    required List<String> editions,
    required String status,
    Widget? storageAction,
  }) {
    final palette = CNPalette.of(context);
    return SizedBox(
      height: _iPadGalleryCaptionHeight(context),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.2,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      if (editions.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Flexible(
                          flex: 2,
                          child: EditionTags.labels(editions, compact: true),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (storageAction != null)
            SizedBox.square(dimension: 44, child: Center(child: storageAction)),
        ],
      ),
    );
  }

  Widget _galleryCover(
    BuildContext context, {
    required String title,
    required Widget cover,
    required double? progress,
    required Widget actions,
    required Color? readTint,
    required VoidCallback? onTap,
  }) {
    final palette = CNPalette.of(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    return Semantics(
      label: title,
      checked: selected,
      button: true,
      child: Material(
        key: const ValueKey('series-gallery-cover'),
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              cover,
              if (readTint != null || selected == true)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: selected == true
                            ? palette.accent
                            : readTint!.withValues(alpha: .8),
                        width: 2,
                      ),
                    ),
                  ),
                ),
              PositionedDirectional(
                top: touch ? 0 : 5,
                end: touch ? 0 : 5,
                bottom: progress == null ? 5 : 9,
                child: Align(alignment: Alignment.topCenter, child: actions),
              ),
              if (progress != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 3,
                    color: palette.accent,
                    backgroundColor: palette.progressTrack,
                    semanticsLabel: '阅读进度',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<PopupMenuEntry<LibraryMenuCommand>> _menuItems(BuildContext context) {
    final id = entry.document.id;
    final canRemoveDownload =
        onRemoveDownload != null &&
        offline?.active != id &&
        offline?.status(id)?.ownsFinal == true;
    final relocation = remoteRelocationAction?.call(entry);
    final unsupported = DocumentCapabilities.all.unavailableReason(
      entry.document.format,
    );
    final readable = availability == LibraryFileAvailability.readable;
    return libraryBookMenuItems(
      context,
      entry,
      actions: {
        if (unsupported == null)
          (readable ? LibraryBookAction.read : LibraryBookAction.status):
              onOpen,
        LibraryBookAction.chapters: ?onShowChapters,
        LibraryBookAction.toggleRead: onToggleRead,
        LibraryBookAction.shelf: onBookShelves,
        if (canShowBookMetadata(entry))
          LibraryBookAction.details: () => showBookMetadata(
            context,
            entry,
            openDocument: openMetadataDocument,
            onEditEditorial: onEditEditorial,
            loadMetadata: loadMetadata,
            loadFilePaths: loadFilePaths,
            covers: covers,
          ),
        LibraryBookAction.download: ?onDownload,
        if (readable && onSendToKindle != null)
          LibraryBookAction.kindle: onSendToKindle!,
        LibraryBookAction.edition: onEdition,
        LibraryBookAction.rename: ?onRenameVolume,
        LibraryBookAction.move: onMove,
        LibraryBookAction.crop: ?onCropCover,
        if (entry.publication.coverUri != null && onResetCover != null)
          LibraryBookAction.resetCover: onResetCover!,
        LibraryBookAction.remark: ?onRemark,
        LibraryBookAction.review: ?onReview,
        LibraryBookAction.editorial: ?onEditEditorial,
        LibraryBookAction.location: ?bookFileLocationsAction(
          context,
          entry,
          loadFilePaths: loadFilePaths,
        ),
        LibraryBookAction.folder: ?onFolderSettings,
        if (showUpload) LibraryBookAction.upload: ?onUpload,
        if (relocation != null) LibraryBookAction.relocate: relocation.run,
        if (canRemoveDownload)
          LibraryBookAction.removeDownload: onRemoveDownload!,
        LibraryBookAction.removeLocal: ?onRemoveLocal,
        LibraryBookAction.delete: ?onPermanentlyDelete,
      },
      labels: {
        if (entry.isRead) LibraryBookAction.toggleRead: '标为未读',
        if (hasHiddenPublicationVersions)
          LibraryBookAction.resetCover: '恢复原漫画封面（同卷版本共用）',
        if (relocation != null) LibraryBookAction.relocate: relocation.label,
      },
    );
  }
}

class _PublicationDraft {
  const _PublicationDraft({
    required this.series,
    required this.title,
    required this.author,
    required this.pageCount,
    required this.format,
  });

  final String series;
  final String title;
  final String author;
  final int pageCount;
  final DocumentFormat format;
}

class _AddPublicationDialog extends StatefulWidget {
  const _AddPublicationDialog();

  @override
  State<_AddPublicationDialog> createState() => _AddPublicationDialogState();
}

class _AddPublicationDialogState extends State<_AddPublicationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _series = TextEditingController();
  final _title = TextEditingController();
  final _author = TextEditingController();
  final _pages = TextEditingController(text: '1');
  DocumentFormat _format = DocumentFormat.cbz;

  @override
  void dispose() {
    _series.dispose();
    _title.dispose();
    _author.dispose();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('添加条目'),
    content: SizedBox(
      width: 390,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_series, '系列名称'),
            const SizedBox(height: 12),
            _field(_title, '卷册名称'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _field(_author, '作者（可选）', required: false)),
                const SizedBox(width: 12),
                SizedBox(width: 98, child: _field(_pages, '页数', number: true)),
              ],
            ),
            const SizedBox(height: 12),
            CNDropdownButtonFormField<DocumentFormat>(
              initialValue: _format,
              decoration: const InputDecoration(labelText: '格式'),
              items: DocumentFormat.values
                  .map(
                    (format) => DropdownMenuItem(
                      value: format,
                      child: Text(format.name.toUpperCase()),
                    ),
                  )
                  .toList(),
              onChanged: (format) => setState(() => _format = format!),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('添加到书库')),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = true,
    bool number = false,
  }) => TextFormField(
    controller: controller,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      if (required && (value == null || value.trim().isEmpty)) {
        return '请填写此项';
      }
      if (number && (int.tryParse(value ?? '') ?? 0) < 1) {
        return '请输入大于零的页数';
      }
      return null;
    },
  );

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      _PublicationDraft(
        series: _series.text.trim(),
        title: _title.text.trim(),
        author: _author.text.trim(),
        pageCount: int.parse(_pages.text),
        format: _format,
      ),
    );
  }
}

class _LibraryOpeningRow extends StatelessWidget {
  const _LibraryOpeningRow({
    required this.openingTitle,
    required this.onCancel,
    required this.children,
    required this.includeStatusBarInset,
  });

  final String? openingTitle;
  final VoidCallback onCancel;
  final List<Widget> children;
  final bool includeStatusBarInset;

  @override
  Widget build(BuildContext context) {
    final workspace = Stack(
      fit: StackFit.expand,
      children: [
        Row(children: children),
        if (openingTitle case final title?)
          ReaderOpeningIndicator(title: title, onCancel: onCancel),
      ],
    );
    return includeStatusBarInset
        ? SafeArea(bottom: false, left: false, right: false, child: workspace)
        : workspace;
  }
}
