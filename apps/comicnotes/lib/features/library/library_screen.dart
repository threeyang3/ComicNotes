import '../../app/local_error_log.dart';
import '../../app/third_party_licenses.dart';
import 'adaptive_library_navigation.dart';
import 'library_window_toolbar.dart';
import 'windows_library_window_chrome.dart';
import 'phone_library_navigation.dart';
import '../../platform/ipad_original_files.dart';
import '../../platform/local_file_access.dart';
import '../folders/folder_settings.dart';
import '../folders/folder_settings_editor.dart';
import '../remarks/library_remark_card.dart';
import '../settings/file_associations.dart';
import 'local_comic_import.dart';
import 'local_import_directory.dart';
import 'ipad_computer_import_dialog.dart';
import '../documents/document_capabilities.dart';
import 'local_import_dialog.dart';
import 'shelf_management.dart';
import 'shelf_add_screen.dart';
import 'shelf_filter.dart';
import 'author_filter.dart';
import 'publication_status.dart';
import 'publication_editor.dart';
import 'publication_section.dart';
import '../editorial/editorial_entry.dart';
import '../editorial/editorial_quick_access.dart';
import '../translation/vocabulary_dialog.dart';
import '../translation/translation_settings.dart';
import '../translation/translation_settings_actions.dart';
import '../translation/translation_settings_scope.dart';
import '../translation/vocabulary_source.dart';
import '../catalogs/online_catalog_service.dart';
import '../catalogs/online_catalog_screen.dart';
import '../web_comics/web_comic_screen.dart';
import '../web_comics/web_comic_store.dart';
import '../web_comics/web_offline_library.dart';
import '../web_comics/web_comic_ui.dart' show webComicEntryRoute;
import '../catalogs/online_catalog_dialogs.dart';
import '../catalogs/online_catalog_connections_dialog.dart';
import '../covers/cover_crop.dart';
import '../covers/cover_crop_dialog.dart';
import '../covers/batch_cover_crop_dialog.dart';
import 'single_book_view.dart';
import 'library_resource_link.dart';
import 'library_file_locations.dart';
import 'remote_file_relocation.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'document_edition_editor.dart';
import 'directory_edition_backfill.dart';
import 'batch_document_edition_editor.dart';
import 'batch_publication_title_editor.dart';
import '../discovery/bangumi_account.dart';
import '../discovery/bangumi_account_dialog.dart';
import '../discovery/series_metadata.dart' show SeriesMetadata;
import '../discovery/series_metadata_panel.dart' show BangumiSubjectLink;
import 'series_related_links_bar.dart';
import 'series_workspace_shell.dart';
import 'series_chapter_loader.dart';
import 'series_chapter_panel.dart';
import 'series_volume_editions.dart';
import 'series_cover.dart';
import 'series_reading_editions.dart';
import 'series_resume_resolver.dart';
import 'series_cover_picker.dart';
import 'series_background_picker.dart';
import 'series_background_selection.dart';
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
import 'library_home_activity.dart';
import 'media_library_screen.dart';
import 'media_library_snapshot.dart';
import 'media_library_view_state.dart';
import 'local_import_removal.dart';
import '../settings/app_preferences.dart';
import '../settings/app_shortcuts.dart';
import '../settings/account_settings_status.dart';
import '../settings/settings_category.dart';
import '../settings/settings_page.dart';
import '../settings/user_guide_page.dart';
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
import '../sync/epub_study_sync_data.dart';
import '../sync/reading_progress_sync_panel.dart';
import '../sync/icloud_drive_sync.dart';
import '../sync/portable_library_archive.dart';
import '../../platform/library_folder_locations.dart';
import '../../platform/series_web_link.dart';
import '../settings/library_folders_panel.dart';
import '../sync/icloud_drive_sync_panel.dart';
import '../sync/nutstore_sync.dart';
import '../sync/nutstore_sync_panel.dart';
import '../upload/baidu_import_upload.dart';
import '../upload/baidu_import_upload_panel.dart';
import '../search/global_search_page.dart';
import '../search/content_search_store.dart';
import '../notes/note_attachments.dart';
import '../privacy/privacy_space_controller.dart';
import '../privacy/privacy_space_dialogs.dart';
import '../sources/remote_preparation_controller.dart';
import '../sources/source_errors.dart';
import 'series_editor.dart';
import 'series_batch_operations.dart';
import 'package:flutter/services.dart';
import 'import_title.dart';
import 'book_metadata.dart';
import 'volume_display_name.dart';
import 'dart:io';
import 'dart:async';
import '../covers/cover_cache.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../offline/offline_actions.dart';
import '../offline/download_queue.dart';
import '../offline/download_queue_panel.dart';
import '../offline/download_queue_ui.dart';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import '../reader/reader_launcher.dart';
import '../light_novel/light_novel_edition_editor.dart'
    show lightNovelEditionLabel;
import '../light_novel/light_novel_store.dart';
import '../light_novel/light_novel_library_page.dart';
import '../light_novel/light_novel_module_panel.dart';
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
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, setEquals;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'series_detail_screen.dart';
import 'private_series_detail_screen.dart';
import 'series_detail_snapshot.dart';
import 'library_browse_controls.dart';
import 'library_macos_chrome.dart'
    show LibraryCompactWindowToolbar, libraryBrowseSymbolSize;
import 'library_series_views.dart';
import 'series_volume_sort.dart';
import 'add_publication_dialog.dart';

typedef _SeriesReadingTarget = ({
  LibraryEntry entry,
  int? pageIndex,
  Annotation? annotation,
});

const _privateSpaceSection = '隐私空间'; // l10n-ignore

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
    this.lightNovelStore,
    this.readingStatistics,
    this.personalReviews,
    this.contentSearch,
    this.readingProgressSync,
    this.baiduImportUpload,
    this.nutstoreSync,
    this.icloudDriveSync,
    this.libraryFolders,
    this.portableArchive,
    this.agentSettings,
    this.agentResourceLinks,
    this.privacy,
    this.buildSeriesRelatedLinks,
    this.windowsLibraryChrome,
    this.iPhone = false,
    this.androidPhone = false,
  }) : annotationStore = annotationStore ?? MemoryAnnotationStore();

  final VoidCallback? onAccounts;
  final Future<void> Function()? onSettingsAccounts;
  final Future<void> Function(SourceId)? onReconnectSource;
  final AppPreferencesStore? appPreferences;
  final ReaderPreferencesStore? readerPreferences;
  final LightNovelStore? lightNovelStore;
  final ReadingStatisticsStore? readingStatistics;
  final PersonalReviewStore? personalReviews;
  final ContentSearchStore? contentSearch;
  final ReadingProgressSyncController? readingProgressSync;
  final BaiduImportUploadController? baiduImportUpload;
  final NutstoreSyncController? nutstoreSync;
  final ICloudDriveSyncController? icloudDriveSync;
  final LibraryFolderLocations? libraryFolders;
  final PortableLibraryArchive? portableArchive;
  final AgentSettings? agentSettings;
  final Stream<Uri>? agentResourceLinks;
  final PrivacySpaceController? privacy;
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
  final WindowsLibraryWindowChrome? windowsLibraryChrome;
  final bool iPhone;
  final bool androidPhone;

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
        defaultSplitWide: widget.iPhone,
        file: widget.documentsDirectory == null
            ? null
            : File(
                p.join(
                  p.dirname(widget.documentsDirectory!),
                  'reader-preferences.json',
                ),
              ),
      );
  late final _standaloneTranslationSettings =
      TranslationSettingsStore.forPreferencesFile(_readerPreferences.file);
  TranslationSettingsStore get _translationSettings =>
      TranslationSettingsScope.maybeOf(context) ??
      _standaloneTranslationSettings;

  Future<void> _openDeepLSettings() =>
      editDeepLTranslationSettings(context, _translationSettings);

  Future<void> _openAiTranslationSettings() =>
      editAiTranslationSettings(context, _translationSettings);

  Future<void> _manageOpdsConnections() async {
    final service = OnlineCatalogService.maybeOf(_catalog);
    if (service != null) await showOnlineCatalogConnections(context, service);
  }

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
  late final _localImportDirectory = LocalImportDirectoryStore(
    _appPreferences.file == null
        ? null
        : File(
            p.join(
              _appPreferences.file!.parent.path,
              'local-import-directory.json',
            ),
          ),
  );
  late final _lightNovels =
      widget.lightNovelStore ??
      LightNovelStore(
        file: widget.documentsDirectory == null
            ? null
            : File(
                p.join(
                  p.dirname(widget.documentsDirectory!),
                  LightNovelStore.fileName,
                ),
              ),
      );
  final _globalSearch = GlobalSearchController();
  final _genreSearch = TextEditingController();
  BangumiAccount? get _bangumi => widget.sources?.discovery?.bangumiAccount;
  late final _settingsStatusChanges = Listenable.merge([
    _lightNovels,
    widget.sources,
    _bangumi,
    widget.nutstoreSync,
    widget.icloudDriveSync,
    widget.privacy,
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
              _showMessage(tr('暂时无法重新检查已有下载。'));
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
      if (mounted) _showMessage(tr('无法打开目录设置，请稍后重试。'));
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
        onDeepLSettings: _openDeepLSettings,
        onAiTranslationSettings: _openAiTranslationSettings,
        onOpdsConnections: OnlineCatalogService.maybeOf(_catalog) == null
            ? null
            : _manageOpdsConnections,
        onKindle: _kindleAvailable
            ? () => showKindleSettings(
                _kindleMail,
                parentSettings: true,
                context: context,
              )
            : null,
        onICloudDriveSync: _openICloudDriveSync(parentSettings: true),
        onBaiduUpload: _openBaiduUpload(parentSettings: true),
        onNutstoreSync: _openNutstoreSync(parentSettings: true),
        onNutstoreSyncNow: _syncNutstoreNow,
        onAgentSettings: _openAgentSettings(parentSettings: true),
        onLocalStorage: _openLocalStorage(parentSettings: true),
        onPrivacySpace: () => _openPrivacySpaceFromSettings(native: true),
        canOpenPrivacySpace: () => _hasPrivacySpace,
        onThirdPartyLicenses: () => showThirdPartyLicenses(context),
        onUserGuide: () => showUserGuide(context),
        onGuideWebsite: () => _openGuideWebsite(native: true),
        onLibraryFolders: _openLibraryFolders(parentSettings: true),
        onLightNovelModule: () => showLightNovelModulePanel(
          context,
          _lightNovels,
          parentSettings: true,
        ),
        onFileAssociations: _useNativeSettings
            ? () => showFileAssociations(context, parentSettings: true)
            : null,
        onBackup: widget.documentsDirectory == null
            ? null
            : () => showBackupPanel(
                context,
                LibraryBackup(
                  p.dirname(widget.documentsDirectory!),
                  beforeCreate: _readerPreferences.flush,
                ),
                _downloadBusy,
                privacy: widget.privacy,
                parentSettings: true,
              ),
        onNotes: () async {
          if (await _returnToLibrary(tr('笔记')) && mounted) {
            await _selectSection('笔记'); // l10n-ignore
          }
        },
      );
  Future<void> _openGuideWebsite({bool native = false}) async {
    if (await openSeriesWebLink(userGuideWebsite)) return;
    final message = tr('无法打开说明网站。请检查默认浏览器后重试。');
    if (native) {
      throw PlatformException(
        code: 'guide_website_unavailable',
        message: message,
      );
    }
    if (mounted) _showMessage(message, kind: CNNoticeKind.error);
  }

  bool get _useNativeSettings =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  String _filter = '主页'; // l10n-ignore
  String _fileSection = '已下载'; // l10n-ignore
  bool _sectionManagement = false;
  bool _beforeSearchManagement = false;
  static const _manageableMediaSections = {
    '全部', // l10n-ignore
    '画集', // l10n-ignore
    '轻小说', // l10n-ignore
    '欲读清单', // l10n-ignore
  };
  SettingsCategory? _initialSettingsCategory;
  LibraryReadingFilter _readingFilter = LibraryReadingFilter.all;
  LibraryPublicationFilter _publicationFilter = LibraryPublicationFilter.all;
  LibraryAuthorFilter _authorFilter = const LibraryAuthorFilter.all();
  final _notesKey = GlobalKey<NotesGalleryState>();
  final _notesWindowCount = ValueNotifier<LibraryWindowCount?>(null);
  String? _openingTitle;
  CancellationController? _openingRequest;
  bool get _opening => _openingTitle != null;
  final _seriesTable = GlobalKey<LibraryTableState<SeriesSummary>>();
  final _singleBookTable = GlobalKey<LibraryTableState<LibraryEntry>>();
  List<LibraryTableFilter> _tableFilters = const [];
  bool get _usesPhoneLayout => widget.iPhone || widget.androidPhone;
  bool get _listView => !widget.iPhone && _appPreferences.value.libraryListView;
  bool _classicSingleBooks = false;
  Set<Object>? _batchSelection;
  CancellationController? _directoryEditionRequest;
  String _beforeSearch = '主页'; // l10n-ignore
  LibrarySort _sort = LibrarySort.recentRead;
  int _listSortRevision = 0;
  SeriesVolumeSort _volumeSort = SeriesVolumeSort.numberAscending;
  final _volumeGroupAnchors =
      <
        (
          SeriesId,
          SeriesVolumeSort,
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
  final _mediaViewStates = <String, MediaLibraryViewState>{};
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
    final home = _filter == '主页'; // l10n-ignore
    final store = home ? null : widget.sources?.discovery?.store;
    final account = home ? null : _bangumi;
    if (_mediaSnapshot == null ||
        !identical(_mediaSnapshot!.catalog, _catalog) ||
        !identical(_mediaSnapshot!.metadataStore, store) ||
        !identical(_mediaPersonalAccount, account)) {
      _releaseMediaSnapshot();
      _mediaSnapshot = MediaLibrarySnapshot(
        catalog: _catalog,
        metadataStore: store,
        onChanged: _refreshMediaSnapshot,
      );
      _mediaPersonalAccount = account;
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

  bool _usesMediaLayout(String section, bool management) =>
      section == '媒体库' || // l10n-ignore
      (!management && _manageableMediaSections.contains(section));

  bool get _canToggleMediaUnit =>
      !_sectionManagement &&
      switch (_filter) {
        '全部' || '画集' => true, // l10n-ignore
        '轻小说' => _lightNovels.enabled, // l10n-ignore
        _ => false,
      };

  MediaLibraryViewState get _mediaViewState =>
      _mediaViewStates.putIfAbsent(_filter, MediaLibraryViewState.new);

  bool get _singleBooks => _showsMediaLibrary
      ? _canToggleMediaUnit && _mediaViewState.singleBooks
      : _classicSingleBooks;

  bool get _showsMediaLibrary => _usesMediaLayout(_filter, _sectionManagement);

  bool get _mediaVisible =>
      _showsMediaLibrary && ModalRoute.of(context)?.isCurrent != false;

  void _refreshMediaSnapshot() {
    if (mounted &&
        (_filter == '主页' || _showsMediaLibrary) && // l10n-ignore
        ModalRoute.of(context)?.isCurrent != false) {
      setState(() {});
    }
  }

  void _refreshMediaPersonal() {
    if (!mounted || _mediaPersonalAccount?.busy == true) return;
    _mediaPersonalRevision++;
    if (_mediaVisible) setState(() {});
  }

  final _storageRevision = ValueNotifier(0);
  final _seriesNotesRevision = ValueNotifier(0);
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
  Route<_SeriesReadingTarget>? _seriesRoute;
  SeriesId? _privateDetailSeries;
  SeriesId? _readerSeries;
  bool _privacyUpdating = false;
  bool _privacyWasUnlocked = false;
  bool _privacyWasUnavailable = false;
  Future<bool>? _privacyPrompt;
  Set<SeriesId> _hiddenSeries = const {};
  OverlayEntry? _privacyShield;
  EpubStudySyncData? _readingData;
  @override
  void initState() {
    super.initState();
    _privacyWasUnlocked = widget.privacy?.unlocked ?? false;
    _privacyWasUnavailable = widget.privacy?.unavailable ?? false;
    _hiddenSeries = widget.privacy?.hiddenSeriesIds.toSet() ?? const {};
    widget.privacy?.addListener(_privacyChanged);
    if (_catalog case final SqliteLibraryCatalog catalog) {
      if (widget.nutstoreSync != null || widget.icloudDriveSync != null) {
        final data = _readingData = EpubStudySyncData(
          epub: _readerPreferences.epub,
          lightNovels: _lightNovels,
          catalog: catalog,
        );
        widget.nutstoreSync?.attachReadingData(data);
        widget.icloudDriveSync?.attachReadingData(data);
      }
    }
    _lightNovels.addListener(_refreshLightNovels);
    _appPreferences.addListener(_refreshDisplayPreferences);
    _appPreferences.addListener(_publishMenuShortcuts);
    _filter = switch (_appPreferences.value.startupPage) {
      AppStartupPage.home => '主页', // l10n-ignore
      AppStartupPage.library ||
      AppStartupPage.lastRead => _usesPhoneLayout ? '媒体库' : '全部', // l10n-ignore
      AppStartupPage.search => '搜索', // l10n-ignore
      AppStartupPage.notes => '笔记', // l10n-ignore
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
        _lockPrivacySection();
        await _importCbz();
      } else if (call.method == 'openComic') {
        await _pickLocalToOpen();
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
            _seriesNotesRevision.value++;
          } else if (uri.host == 'workflow') {
            unawaited(_openAgentWorkflow(uri));
          }
        });
        unawaited(_startLinksAndRestoreReading());
        if (_filter == '搜索') {
          _globalSearch.focusNode.requestFocus(); // l10n-ignore
        }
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
      for (final candidate in _catalog.browseEntries.where(_publicEntry)) {
        final progress = candidate.progress;
        if (progress != null &&
            (entry == null ||
                progress.updatedAt.isAfter(entry.progress!.updatedAt))) {
          entry = candidate;
        }
      }
    }
    if (entry == null ||
        !_publicEntry(entry) ||
        _fileAvailability(entry) != LibraryFileAvailability.readable) {
      return;
    }
    final seriesId = entry.series.id;
    final summary = _catalog.seriesSummaries
        .where((item) => item.series.id == seriesId)
        .firstOrNull;
    final media = switch (PublicationSection.forType(entry.publication.type)) {
      PublicationSection.artbook => '画集', // l10n-ignore
      _ when _lightNovels.isLightNovelSeries(entry.series.id) =>
        '轻小说', // l10n-ignore
      _ => null,
    };
    final selected = summary == null
        ? null
        : _readingScopeFor(summary, media: media);
    final reading = selected ?? summary;
    final resume = reading == null
        ? null
        : resolveSeriesResume(reading, saved: selected == null ? entry : null);
    if (resume != null && !resume.canContinue) return;
    final target =
        resume?.entry ??
        (selected?.publications.isNotEmpty == true
            ? firstSeriesEntry(selected!)
            : entry);
    if (_fileAvailability(target) != LibraryFileAvailability.readable) return;
    await _openEntry(
      target,
      targetPageIndex: resume?.startsAtBeginning == true ? 0 : null,
      restoreAtStartup: true,
    );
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

  bool _publicSeries(SeriesId id) {
    final privacy = widget.privacy;
    return privacy == null || (!privacy.unavailable && !privacy.isPrivate(id));
  }

  bool _publicEntry(LibraryEntry entry) => _publicSeries(entry.series.id);

  bool _canOpenSeries(SeriesId id) {
    final privacy = widget.privacy;
    if (privacy == null) return true;
    if (privacy.unavailable) return false;
    return _publicSeries(id) ||
        (_filter == _privateSpaceSection && privacy.canOpen(id));
  }

  void _lockPrivacySection() {
    if (_filter == _privateSpaceSection) widget.privacy?.lock();
  }

  bool get _hasPrivacySpace =>
      widget.privacy?.configured == true || widget.privacy?.unavailable == true;

  Future<void> _openPrivacySpaceFromHome() async {
    if (_filter != '主页' || // l10n-ignore
        !_hasPrivacySpace ||
        _opening ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    await _selectSection(_privateSpaceSection);
  }

  Future<void> _openPrivacySpaceFromSettings({bool native = false}) async {
    if (!_hasPrivacySpace) return;
    if (native) {
      await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<void>('showLibraryWindow');
      if (!mounted || !await _returnToLibrary(tr('隐私空间'))) return;
    }
    if (mounted) await _selectSection(_privateSpaceSection);
  }

  Future<bool> _authorizePrivacySpace() async {
    final privacy = widget.privacy;
    if (privacy == null) return false;
    if (privacy.unavailable) {
      _showMessage(tr('暂时无法读取隐私空间。请稍后重试。'));
      return false;
    }
    if (privacy.unlocked) return true;
    final prompt = _privacyPrompt ??= unlockPrivacySpace(context, privacy);
    try {
      return await prompt && mounted && privacy.unlocked;
    } finally {
      if (identical(_privacyPrompt, prompt)) _privacyPrompt = null;
    }
  }

  Future<void> _setSeriesPrivate(SeriesId id, bool hidden) async {
    final privacy = widget.privacy;
    if (privacy == null ||
        _privacyUpdating ||
        privacy.isPrivate(id) == hidden) {
      return;
    }
    _privacyUpdating = true;
    try {
      if (!await _authorizePrivacySpace() || !mounted) return;
      if (_catalog.findSeries(id) == null) return;
      privacy.setHidden(id, hidden);
    } catch (_) {
      if (mounted) _showMessage(tr('无法保存隐私空间变更，请重试。'));
    } finally {
      if (_filter != _privateSpaceSection) privacy.lock();
      _privacyUpdating = false;
    }
  }

  void _privacyChanged() {
    final privacy = widget.privacy;
    if (!mounted || privacy == null) return;
    final hidden = privacy.hiddenSeriesIds.toSet();
    final lock = _privacyWasUnlocked && !privacy.unlocked;
    final unavailable = privacy.unavailable && !_privacyWasUnavailable;
    final newlyHidden =
        !setEquals(_hiddenSeries, hidden) &&
        hidden.difference(_hiddenSeries).isNotEmpty;
    _privacyWasUnlocked = privacy.unlocked;
    _privacyWasUnavailable = privacy.unavailable;
    _hiddenSeries = hidden;
    final leaving =
        _filter == _privateSpaceSection &&
        (!privacy.unlocked || privacy.unavailable);
    final privateDetail = _privateDetailSeries;
    if (leaving ||
        unavailable ||
        (privateDetail != null && !hidden.contains(privateDetail)) ||
        (newlyHidden && _filter != _privateSpaceSection)) {
      ++_navigation;
      _cancelReaderOpening();
      _dismissProtectedRoutes();
    } else if (lock &&
        _readerSeries != null &&
        !_canOpenSeries(_readerSeries!)) {
      ++_navigation;
      _cancelReaderOpening();
      _dismissProtectedRoutes();
    }
    setState(() {
      if (leaving) _filter = '主页'; // l10n-ignore
    });
  }

  void _dismissProtectedRoutes() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
      unawaited(_dismissNativePrivacySheets());
    }
    final home = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    if (home?.isCurrent != false || _privacyShield != null) return;
    final shield = _privacyShield = OverlayEntry(
      opaque: true,
      builder: (context) => const ColoredBox(color: Colors.black),
    );
    navigator.overlay!.insert(shield);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !identical(_privacyShield, shield)) return;
      final transitions = <Future<dynamic>>[];
      navigator.popUntil((route) {
        if (identical(route, home) || route.isFirst) return true;
        if (route is TransitionRoute<dynamic>) transitions.add(route.completed);
        return false;
      });
      await Future.wait(transitions);
      if (mounted && identical(_privacyShield, shield)) _removePrivacyShield();
    });
  }

  Future<void> _dismissNativePrivacySheets() async {
    try {
      await const MethodChannel(
        'comicnotes/privacy-window',
      ).invokeMethod<void>('dismissSheets');
    } on MissingPluginException {
      // Preview hosts do not have AppKit sheets.
    }
  }

  void _removePrivacyShield() {
    final shield = _privacyShield;
    _privacyShield = null;
    shield?.remove();
    shield?.dispose();
  }

  void _refreshPreparation() {
    if (!mounted) return;
    // Scan/preparation status alone does not alter media cards. SQLite row
    // updates invalidate their snapshot, including preparation errors/results.
    if (_showsMediaLibrary &&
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
    if (_nutstoreNotesRevision != sync.notesRevision && mounted) {
      _seriesNotesRevision.value++;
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
    if (_iCloudNotesRevision != sync.notesRevision && mounted) {
      _seriesNotesRevision.value++;
    }
    _iCloudLibraryRevision = sync.libraryRevision;
    _iCloudNotesRevision = sync.notesRevision;
    _refreshStorage();
  }

  void _refreshStorage() {
    if (!mounted) return;
    _storageRevision.value++;
    if (_showsMediaLibrary && !_mediaVisible) return;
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

  bool get _storageShelf =>
      _filter == '已下载' || _filter == '本地导入'; // l10n-ignore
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
    widget.privacy?.removeListener(_privacyChanged);
    _removePrivacyShield();
    _openingRequest?.cancel();
    if (_readingData case final data?) {
      if (identical(widget.nutstoreSync?.readingData, data)) {
        widget.nutstoreSync?.attachReadingData(null);
      }
      if (identical(widget.icloudDriveSync?.readingData, data)) {
        widget.icloudDriveSync?.attachReadingData(null);
      }
      data.dispose();
    }
    _appPreferences.removeListener(_refreshDisplayPreferences);
    _appPreferences.removeListener(_publishMenuShortcuts);
    _lightNovels.removeListener(_refreshLightNovels);
    if (widget.lightNovelStore == null) _lightNovels.dispose();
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
    _seriesNotesRevision.dispose();
    _notesWindowCount.dispose();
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
      _showMessage(tr('请先在网盘浏览器中打开所属目录，再设置该文件夹。'));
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

  Widget _seriesActivity(SeriesSummary summary, {bool readingHome = false}) {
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
        final remarks = !readingHome && _catalog is LibraryRemarksStore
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
              if (readingHome) ...[
                Text(
                  tr('我的感受'),
                  style: CNTypography.headline.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                review,
              ] else ...[
                Divider(height: 1, color: palette.separator),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ListenableBuilder(
                      listenable: _readingStatistics,
                      builder: (context, _) => Tooltip(
                        message: tr('阅读时间 · 查看统计'),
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
                                privacy: widget.privacy,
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
    LibrarySort? sort,
    bool preferNativeSettings = true,
    bool management = false,
  }) async {
    _cancelStartupRestore();
    if (value == '在线漫画' || value == '在线收藏') {
      // l10n-ignore
      AdaptiveLibraryNavigation.maybeOf(context)?.controller.close();
      await _openWebComics(favoritesOnly: value == '在线收藏'); // l10n-ignore
      return;
    }
    if (value == _privateSpaceSection && _filter == _privateSpaceSection) {
      return;
    }
    if (!_sectionIsVisible(value)) {
      value = '主页'; // l10n-ignore
      management = false;
    }
    if (value == '文件') value = _fileSection; // l10n-ignore
    if (value == '设置' && preferNativeSettings && _useNativeSettings) {
      // l10n-ignore
      await _openSettings();
      return;
    }
    if (_filter == '笔记' && value != '笔记') {
      // l10n-ignore
      if (!(await _notesKey.currentState?.confirmLeave() ?? true) || !mounted) {
        return;
      }
    }
    if (value == _privateSpaceSection) {
      if (!await _authorizePrivacySpace() || !mounted) return;
    } else {
      _lockPrivacySection();
    }
    // Navigation intent is synchronous; disposal happens in a later frame.
    ++_navigation;
    _cancelReaderOpening();
    if (_filter == '网盘来源') widget.sources?.leave(); // l10n-ignore
    if (_filter == '搜索' && value != '搜索') {
      // l10n-ignore
      if (value == '主页') _globalSearch.clear(); // l10n-ignore
      _globalSearch.focusNode.unfocus();
    }
    if (_filter != '搜索' && value == '搜索') {
      // l10n-ignore
      _beforeSearch = _filter;
      _beforeSearchManagement = _sectionManagement;
    }
    if (value != '主页' && !_usesMediaLayout(value, management)) {
      // l10n-ignore
      _releaseMediaSnapshot();
    }
    if (_filter != '笔记' && value == '笔记') {
      _notesWindowCount.value = null; // l10n-ignore
    }
    setState(() {
      _filter = value;
      _sectionManagement = management;
      _readingFilter = reading;
      _publicationFilter = publication;
      _authorFilter = author;
      _tableFilters = const [];
      _batchSelection = null;
      if (sort != null) {
        _sort = sort;
        _listSortRevision++;
      }
      if (value == '欲读清单') _classicSingleBooks = false; // l10n-ignore
      if (_storageShelf) {
        _fileSection = value;
        _classicSingleBooks = true;
      }
    });
    if (value == '搜索') {
      // l10n-ignore
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _filter == '搜索') {
        _globalSearch.focusNode.requestFocus(); // l10n-ignore
      }
    }
  }

  void _closeSearch() {
    _globalSearch.clear();
    unawaited(
      _selectSection(_beforeSearch, management: _beforeSearchManagement),
    );
  }

  void _toggleSectionManagement() {
    unawaited(_selectSection(_filter, management: !_sectionManagement));
  }

  void _toggleBrowseUnit() {
    setState(() {
      if (_canToggleMediaUnit) {
        final state = _mediaViewState;
        state.singleBooks = !state.singleBooks;
      } else {
        _classicSingleBooks = !_classicSingleBooks;
        _tableFilters = const [];
      }
    });
    _noteLibraryAction('changeUnit');
  }

  bool _isAssignedLightNovel(LibraryEntry entry) =>
      entry.document.format == DocumentFormat.epub &&
      !PublicationSection.isArtbookOrReference(entry) &&
      _lightNovels.isLightNovelSeries(entry.series.id);

  bool _isLightNovel(LibraryEntry entry) =>
      _lightNovels.enabled && _isAssignedLightNovel(entry);

  bool _sectionIsVisible(String section) => switch (section) {
    _privateSpaceSection => widget.privacy != null,
    '画集' => _appPreferences.value.showArtbookSection, // l10n-ignore
    '轻小说' => _appPreferences.value.showLightNovelSection, // l10n-ignore
    _ => true,
  };

  bool get _allLibrarySectionsVisible =>
      _appPreferences.value.showArtbookSection &&
      _appPreferences.value.showLightNovelSection;

  Iterable<LibraryEntry> _visibleLibraryEntries(
    Iterable<LibraryEntry> entries,
  ) {
    if (_allLibrarySectionsVisible) return entries;
    final preferences = _appPreferences.value;
    return entries.where(
      (entry) =>
          (preferences.showArtbookSection ||
              !PublicationSection.isArtbookOrReference(entry)) &&
          (preferences.showLightNovelSection || !_isAssignedLightNovel(entry)),
    );
  }

  Iterable<LibraryEntry> _browseSectionEntries(
    String section,
    Iterable<LibraryEntry> entries, {
    bool includeRelatedReferences = false,
  }) => switch (section) {
    '全部' || '漫画' => _visibleLibraryEntries(entries).where(
      // l10n-ignore
      (entry) =>
          !_isLightNovel(entry) &&
          !PublicationSection.artbook.includes(entry) &&
          (includeRelatedReferences ||
              !PublicationSection.reference.includes(entry)),
    ),
    '画集' => entries.where(
      PublicationSection.isArtbookOrReference,
    ), // l10n-ignore
    '轻小说' => entries.where(_isLightNovel), // l10n-ignore
    '所有作品' => _visibleLibraryEntries(entries), // l10n-ignore
    _ when section.startsWith('tag:') => _visibleLibraryEntries(entries),
    _ => entries,
  };

  Future<void> _openSettings({SettingsCategory? category}) async {
    _cancelStartupRestore();
    if (_managingRemoteFolders) return;
    _lockPrivacySection();
    if (_useNativeSettings) {
      try {
        if (await _settingsWindow.show(category: category)) return;
      } catch (_) {
        if (mounted) _showMessage(tr('设置窗口未能打开，请关闭当前面板后重试。'));
        return;
      }
    }
    if (!await _returnToLibrary(tr('设置'))) return;
    _initialSettingsCategory = category;
    await _selectSection('设置', preferNativeSettings: false); // l10n-ignore
  }

  Future<void> _openAuthor(String author) async {
    if (!await _returnToLibrary(tr('作者作品'))) return;
    await _selectSection(
      '所有作品',
      author: LibraryAuthorFilter([author]),
    ); // l10n-ignore
    _noteLibraryAction('authorFromDetails');
  }

  Future<void> _openDownloadQueue() async {
    final queue = widget.downloadQueue;
    if (queue == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: LibraryCompactWindowToolbar(
            onBack: () => Navigator.pop(context),
            title: Text(tr('下载队列')),
            actions: const [],
          ),
          body: DownloadQueuePanel(
            queue: queue,
            catalog: _catalog,
            privacy: widget.privacy,
            showTitle: false,
          ),
        ),
      ),
    );
  }

  Future<void> _openSearch() async {
    _cancelStartupRestore();
    if (!await _returnToLibrary(tr('搜索'))) return;
    await _selectSection('搜索'); // l10n-ignore
  }

  Future<void> _openPhoneShelves() async {
    final value = await showPhoneLibraryShelves(
      context,
      selected: _filter,
      showArtbooks: _appPreferences.value.showArtbookSection,
      showLightNovels: _appPreferences.value.showLightNovelSection,
      shelves: _catalog.shelves,
      shelfIcons: widget.androidPhone
          ? _appPreferences.value.shelfIcons
          : const {},
      onCreateShelf: widget.androidPhone ? _createShelf : null,
      onShelfAction: widget.androidPhone ? _managePhoneShelf : null,
    );
    if (mounted && value != null && value != _filter) {
      await _selectSection(value);
    }
  }

  Future<bool> _returnToLibrary(String destination) async {
    if (ModalRoute.of(context)?.isCurrent != false) return true;
    final popped = await Navigator.of(context).maybePop();
    if (!mounted) return false;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return false;
    if (!popped || ModalRoute.of(context)?.isCurrent == false) {
      _showMessage(
        trf('请先保存并关闭当前编辑区，再打开{destination}。', {'destination': destination}),
      );
      return false;
    }
    return true;
  }

  Future<void> _openSearchNote(Annotation note) async {
    if (note.kind == AnnotationKind.bookmark) {
      final entry = _entryForSource(note.documentId);
      if (entry == null) {
        _showMessage(tr('这条书签的原作暂不可用。'));
        return;
      }
      await _openEntry(entry, targetAnnotation: note, lookupOnly: true);
      return;
    }
    await _selectSection('笔记'); // l10n-ignore
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && _filter == '笔记') {
      // l10n-ignore
      await _notesKey.currentState?.openAnnotation(note.id);
    }
  }

  Future<void> _openVocabulary() async {
    final catalog = _catalog;
    if (catalog is! SqliteLibraryCatalog) return;
    await showVocabularyDialog(
      context,
      store: catalog.vocabulary,
      onOpenSource: (vocabulary) async {
        if (!mounted) return;
        try {
          final target = resolveVocabularyTextSource(_catalog, vocabulary);
          await _openEntry(
            target.entry,
            targetTextAnchor: target.anchor,
            lookupOnly: true,
          );
        } on VocabularySourceUnavailable catch (error) {
          if (mounted) _showMessage(error.message);
        }
      },
    );
  }

  Widget _buildPrivacySpace() {
    final privacy = widget.privacy!;
    final title = Text(tr('隐私空间'));
    final compactToolbar =
        CNCompactWindowToolbar.usesCompactLayout(context) &&
        !CNTheme.usesTouchLayout(context);
    final actions = [
      privacySpaceLockButton(context, onLock: privacy.lock),
      const SizedBox(width: CNSpace.xs),
    ];
    final series = summarizeSeries(
      _catalog.browseEntries.where(
        (entry) => privacy.isPrivate(entry.series.id),
      ),
    )..sort((a, b) => a.series.title.compareTo(b.series.title));
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) privacy.lock();
      },
      child: Scaffold(
        appBar: compactToolbar
            ? LibraryCompactWindowToolbar(
                title: title,
                onBack: privacy.lock,
                actions: actions,
              )
            : AppBar(
                title: title,
                leading: BackButton(onPressed: privacy.lock),
                actions: actions,
              ),
        body: SafeArea(
          top: false,
          child: _LibraryOpeningRow(
            includeStatusBarInset: false,
            includeSideInsets: false,
            openingTitle: _openingTitle,
            onCancel: _cancelReaderOpening,
            children: [
              Expanded(
                child: series.isEmpty
                    ? CNEmptyState(
                        title: tr('隐私空间还是空的'),
                        description: tr('在作品详情的操作菜单中选择「移入隐私空间」。'),
                      )
                    : LibrarySeriesGrid(
                        coverWidth: _coverWidth,
                        covers: _covers,
                        showPublicationStatusOnCovers:
                            _appPreferences.value.showPublicationStatusOnCovers,
                        volumeCountMode:
                            _appPreferences.value.seriesVolumeCountMode,
                        series: series,
                        wantToRead: _catalog.wantToReadSeriesIds,
                        onToggleWantToRead: (summary) =>
                            _toggleWantToRead(summary.series.id),
                        selectedReadingScope: _selectedReadingScope,
                        onRead: _openSeriesReading,
                        onOpen: _showSeries,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final privateSpace =
        _filter == _privateSpaceSection && widget.privacy?.unlocked == true;
    final chrome = widget.windowsLibraryChrome;
    chrome?.setWorkspaceEnabled(!privateSpace);
    if (privateSpace) return _buildPrivacySpace();
    if (chrome == null) return _buildWorkspace(context);
    return ValueListenableBuilder(
      valueListenable: chrome.metrics,
      builder: (context, metrics, _) =>
          _buildWorkspace(context, windowsTitlebar: metrics),
    );
  }

  Widget _buildWorkspace(
    BuildContext context, {
    WindowsLibraryTitlebarMetrics? windowsTitlebar,
  }) {
    final windowsChrome = windowsTitlebar != null;
    final windowsRoute = windowsChrome ? ModalRoute.of(context) : null;
    // Each destination derives only the catalog data it displays in this build.
    late final allEntries = _catalog.browseEntries.where(_publicEntry).toList();
    late final visibleEntries = _visibleLibraryEntries(allEntries);
    late final media = _readMediaSnapshot();
    late final storage = LibraryStorage(allEntries, offline: widget.offline);
    late final wantToRead = _catalog.wantToReadSeriesIds;
    final navigation = _navigation;
    final artbookShelf = _filter == '画集'; // l10n-ignore
    final importType = artbookShelf ? PublicationType.artbook : null;
    final importTooltip = artbookShelf ? tr('导入画集') : tr('导入漫画');
    Future<void> importFiles() => _importCbz(publicationType: importType);
    Future<void> importFolder() => _importFolder(publicationType: importType);
    final rescanLocalFolder =
        _desktopLocalImports && _localImportDirectory.last != null
        ? _rescanLocalFolder
        : null;
    Future<void> addPublication() =>
        _addPublication(publicationType: importType);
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
      for (final id in {for (final entry in visibleEntries) entry.series.id}) {
        for (final tag in tagsBySeries[id.value] ?? const <String>{}) {
          counts.update(tag, (count) => count + 1, ifAbsent: () => 1);
        }
      }
      return counts;
    }

    late final sectionEntries = _browseSectionEntries(_filter, allEntries);
    late final entries =
        filterLibraryEntries(
          selectedShelf == null
              ? sectionEntries
              : _catalog.entriesOnShelf(
                  selectedShelf.id,
                  candidates: allEntries,
                ),
          _filter,
          tagsBySeries: _filter.startsWith('tag:') ? tagsBySeries : const {},
          downloaded: _storageShelf ? storage.downloaded : const {},
          imported: _storageShelf ? storage.imported : const {},
          wantToRead: _filter == '欲读清单' ? wantToRead : const {}, // l10n-ignore
          reading: _readingFilter,
          publication: _publicationFilter,
          author: _authorFilter,
        )..sort((a, b) {
          int order;
          switch (_sort) {
            case LibrarySort.title:
              order = a.series.title.compareTo(b.series.title);
              if (order == 0) {
                order = a.publication.sortOrder.compareTo(
                  b.publication.sortOrder,
                );
              }
              if (order == 0) {
                order = a.publication.title.compareTo(b.publication.title);
              }
            case LibrarySort.recentAdded:
              order = b.document.createdAt.compareTo(a.document.createdAt);
            case LibrarySort.recentRead:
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
          case LibrarySort.title:
            compared = a.series.title.toLowerCase().compareTo(
              b.series.title.toLowerCase(),
            );
          case LibrarySort.recentAdded:
            compared = _addedAt(b).compareTo(_addedAt(a));
          case LibrarySort.recentRead:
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
    final phone = _usesPhoneLayout;
    final touch = phone || CNTheme.usesTouchLayout(context);
    final homePrivacyAccess =
        _filter == '主页' && _hasPrivacySpace && !_opening; // l10n-ignore
    final collapsed = _appPreferences.value.sidebarCollapsed;
    final showsMedia = _showsMediaLibrary;
    final novelShelf = _filter == '轻小说'; // l10n-ignore
    final managementAction =
        !widget.iPhone && _manageableMediaSections.contains(_filter)
        ? IconButton(
            key: const ValueKey('library-section-management'),
            tooltip: _sectionManagement
                ? tr('返回浏览')
                : novelShelf
                ? tr('轻小说管理')
                : tr('管理视图'),
            onPressed: _toggleSectionManagement,
            style: touch
                ? LibraryPageTools.buttonStyle(context)
                : LibraryWindowToolbar.buttonStyle(context),
            icon: CNSystemSymbol(
              _sectionManagement ? 'photo.on.rectangle' : 'tablecells',
              fallback: _sectionManagement
                  ? CupertinoIcons.photo_on_rectangle
                  : CupertinoIcons.table,
              size: libraryBrowseSymbolSize(context),
            ),
          )
        : null;
    final VoidCallback? openSources = widget.sources == null
        ? null
        : () => _selectSection('网盘来源'); // l10n-ignore
    final VoidCallback? openOnlineCatalogs =
        OnlineCatalogService.maybeOf(_catalog) == null
        ? null
        : _openOnlineCatalogs;
    final destinations = LibraryToolbarDestinations(
      selected: _filter,
      onSelected: _selectSection,
      showSources: openSources != null,
    );
    final search =
        _filter ==
            '搜索' // l10n-ignore
        ? GlobalSearchField(
            controller: _globalSearch,
            compact: !touch,
            onClear: _closeSearch,
          )
        : null;
    final LibraryPageToolsBuilder? pageTools = phone
        ? (actions) => PhoneLibraryTools(
            actions: [if (_sectionManagement) ?managementAction, ...actions],
            search: search,
            onCloseSearch: _closeSearch,
            onSearch: showsMedia || _filter == '阅读统计'
                ? null
                : _openSearch, // l10n-ignore
            onShelves:
                _filter == '主页' ||
                    _filter ==
                        '阅读统计' // l10n-ignore
                ? null
                : _openPhoneShelves,
            onStatistics: _filter == '主页'
                ? () => _selectSection('阅读统计')
                : null, // l10n-ignore
            onImport: _filter == '阅读统计' ? null : importFiles, // l10n-ignore
            importTooltip: importTooltip,
            onOpenLocal: _pickLocalToOpen,
            onImportFolder: importFolder,
            onRescanLocalFolder: rescanLocalFolder,
            onAdd: widget.androidPhone ? addPublication : null,
            onSources: openSources,
            onOnlineCatalogs: openOnlineCatalogs,
            onWebComics: _openWebComics,
          )
        : touch
        ? (actions) => LibraryPageTools(
            collapsed: collapsed,
            onToggleSidebar: _toggleSidebar,
            onImport: importFiles,
            importTooltip: importTooltip,
            onOpenLocal: _pickLocalToOpen,
            onImportFolder: importFolder,
            onRescanLocalFolder: rescanLocalFolder,
            onReceiveFromComputer:
                Theme.of(context).platform == TargetPlatform.iOS &&
                    widget.documentsDirectory != null
                ? _receiveFromComputer
                : null,
            onAdd: addPublication,
            onSources: openSources,
            onOnlineCatalogs: openOnlineCatalogs,
            onWebComics: _openWebComics,
            onSearch: showsMedia ? null : _openSearch,
            search: search,
            actions: [if (_sectionManagement) ?managementAction, ...actions],
            destinations: destinations,
          )
        : null;

    final pageTitle =
        selectedShelf?.title ??
        switch (_filter) {
          '已下载' || '本地导入' => tr('文件'), // l10n-ignore
          '全部' => tr('漫画'), // l10n-ignore
          '笔记' => tr('笔记工作区'), // l10n-ignore
          '媒体库' when phone => tr('书库'), // l10n-ignore
          final tag when tag.startsWith('tag:') => tag.substring(4),
          final filter => tr(filter),
        };
    final browsePage =
        !showsMedia &&
        !const {
          '主页', // l10n-ignore
          '搜索', // l10n-ignore
          '设置', // l10n-ignore
          '阅读统计', // l10n-ignore
          '笔记', // l10n-ignore
          '题材标签', // l10n-ignore
          '轻小说', // l10n-ignore
        }.contains(_filter) &&
        (_filter != '网盘来源' || widget.sources == null); // l10n-ignore
    late final browseCount = _singleBooks
        ? entries.length
        : visibleSeries.length;
    final unitAction =
        (browsePage || _canToggleMediaUnit) && batchSelection == null
        ? LibraryUnitButton(
            singleBooks: _singleBooks,
            onPressed: _toggleBrowseUnit,
          )
        : null;
    final browseActions = browsePage
        ? LibraryBrowseActions(
            pageTools: pageTools,
            unitAction: touch ? unitAction : null,
            title: pageTitle,
            count: browseCount,
            onDownloadQueue:
                _filter == '已下载' &&
                    widget.downloadQueue !=
                        null // l10n-ignore
                ? _openDownloadQueue
                : null,
            onBatch: batchSelection != null
                ? _finishSelection
                : entries.isEmpty || _opening
                ? null
                : () => setState(() => _batchSelection = {}),
            selecting: batchSelection != null,
            filterCount:
                libraryQuickFilterCount(_quickFilters) + _tableFilters.length,
            onFilter: _openLibraryFilters,
            singleBooks: _singleBooks,
            listView: _listView,
            sort: _sort,
            coverWidth: _coverWidth,
            onToggleView: widget.iPhone
                ? null
                : () {
                    try {
                      _appPreferences.setLibraryListView(!_listView);
                    } catch (_) {
                      _showMessage(tr('显示方式未能保存，请检查本机存储权限后重试。'));
                      return;
                    }
                    setState(() => _tableFilters = const []);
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
          )
        : null;
    final batchActions = batchSelection == null || !browsePage
        ? null
        : _batchActionBar(
            batchSelection,
            batchCandidates,
            entries: selectedEntries,
            onManage: () => _openBatchActions(selectedEntries, selectedShelf),
          );
    final hasTagBack = _filter.startsWith('tag:');
    Widget fileTabLabel(String label, String id) {
      final palette = CNPalette.of(context);
      final selected = label == _filter;
      return Text(
        tr(label),
        key: ValueKey('library-files-$id'),
        style: TextStyle(
          color: selected ? palette.textPrimary : palette.textSecondary,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      );
    }

    final fileTabs = _storageShelf
        ? CNSegmentedButton<String>(
            segments: [
              ButtonSegment(
                value: '已下载', // l10n-ignore
                label: fileTabLabel('已下载', 'downloaded'), // l10n-ignore
              ),
              ButtonSegment(
                value: '本地导入', // l10n-ignore
                label: fileTabLabel('本地导入', 'imported'), // l10n-ignore
              ),
            ],
            selected: {_filter},
            showSelectedIcon: false,
            onSelectionChanged: (value) {
              if (value.single != _filter) _selectSection(value.single);
            },
          )
        : null;
    final browseHeader =
        !browsePage ||
            (!hasTagBack && !touch && fileTabs == null && batchActions == null)
        ? null
        : Padding(
            padding: phone
                ? const EdgeInsets.fromLTRB(20, 12, 20, 8)
                : _listView
                ? const EdgeInsets.fromLTRB(24, 12, 24, 8)
                : const EdgeInsets.fromLTRB(32, 12, 24, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                if (hasTagBack)
                  TextButton.icon(
                    onPressed: () => _selectSection('题材标签'), // l10n-ignore
                    icon: const Icon(CupertinoIcons.chevron_left, size: 13),
                    label: Text(tr('全部题材标签')),
                  ),
                if (touch) browseActions!,
                ?fileTabs,
                ?batchActions,
              ],
            ),
          );

    late final publicMedia = media.series
        .where((s) => _publicSeries(s.series.id))
        .toList();
    late final mediaDocuments = publicMedia.expand(
      (summary) => summary.documents,
    );
    late final visibleMedia = _allLibrarySectionsVisible
        ? publicMedia
        : summarizeSeries(_visibleLibraryEntries(mediaDocuments));
    late final mediaSectionSeries = switch (_filter) {
      '全部' || // l10n-ignore
      '画集' || // l10n-ignore
      '轻小说' => summarizeSeries(
        _browseSectionEntries(_filter, mediaDocuments),
      ), // l10n-ignore
      '欲读清单' => // l10n-ignore
        visibleMedia
            .where((summary) => media.wantToRead.contains(summary.series.id))
            .toList(),
      _ => visibleMedia,
    };
    Widget? mediaEmptyState() => switch (_filter) {
      '全部' => CNEmptyState(
        // l10n-ignore
        title: tr('把喜欢的漫画放进书库'),
        primaryAction: FilledButton(
          onPressed: importFiles,
          child: Text(tr('导入漫画')),
        ),
      ),
      '画集' => CNEmptyState(
        // l10n-ignore
        title: tr('还没有画集'),
        primaryAction: FilledButton(
          onPressed: importFiles,
          child: Text(tr('导入画集')),
        ),
      ),
      '轻小说' when !_lightNovels.enabled => CNEmptyState(
        // l10n-ignore
        title: tr('开启轻小说书架'),
        description: tr('启用后可导入 EPUB、管理译本并保存文字笔记。'),
        primaryAction: FilledButton(
          onPressed: () => showLightNovelModulePanel(context, _lightNovels),
          child: Text(tr('启用轻小说模块')),
        ),
      ),
      '轻小说' => CNEmptyState(
        // l10n-ignore
        title: tr('把轻小说加入书架'),
        primaryAction: FilledButton(
          onPressed: _importLightNovels,
          child: Text(tr('导入 EPUB')),
        ),
        secondaryAction: TextButton(
          onPressed: _toggleSectionManagement,
          child: Text(tr('轻小说管理')),
        ),
      ),
      '欲读清单' => CNEmptyState(
        // l10n-ignore
        title: tr('欲读清单还是空的'),
        description: tr('用封面的书签按钮收藏想读的作品。'),
      ),
      _ => null,
    };

    late final singleBookView = SingleBookView(
      showPublicationStatusOnCovers:
          _appPreferences.value.showPublicationStatusOnCovers,
      downloadAction: (entry) => _bookDownloadAction(context, entry, storage),
      onSendToKindle: _kindleAvailable
          ? (entry) => _sendToKindle(context, entry)
          : null,
      onReview: _reviewPublication,
      onRemark: _remarkPublication,
      onFolderSettings: _entryFolderSettings,
      onRenameVolume: _renamePublication,
      onEditEdition: _editEditionFromList,
      onEditSeries: (entry) => _editSeriesFromList(
        entry.series.id,
        showPublicationStatus: entry.hasPublicationStatus,
      ),
      onEditFileMetadata: _catalog is SqliteLibraryCatalog
          ? (entry) => _editEditorial(context, entry, startInMetadata: true)
          : null,
      onEditEditorial: _catalog is SqliteLibraryCatalog
          ? (entry) => _editEditorial(context, entry)
          : null,
      loadFilePaths: _loadFilePaths,
      onCropCover: _canCropCovers ? (entry) => _cropCover(entry) : null,
      onResetCover: _resetBookCover,
      batchSelection: batchSelection,
      onToggleBatchItem: _toggleBatchItem,
      openMetadataDocument: widget.openDocument,
      loadMetadata: _bookMetadata.load,
      wantToRead: wantToRead,
      onToggleWantToRead: (entry) => _toggleWantToRead(entry.series.id),
      downloaded: storage.downloaded,
      imported: storage.imported,
      onRemoveDownload: widget.offline == null ? null : _removeDownload,
      onRemoveLocal: _localRemoval == null ? null : _removeLocal,
      onPermanentlyDelete: _catalog is SqliteLibraryCatalog
          ? _permanentlyDelete
          : null,
      remoteRelocationAction: _remoteRelocationAction,
      entries: showsMedia ? const [] : entries,
      listView: _listView,
      visibleColumns: _appPreferences.value.visibleSingleBookColumns,
      columnStyles: _appPreferences.value.singleBookColumnStyles,
      columnWidths: _appPreferences.value.singleBookColumnWidths,
      onColumnWidthsChanged: (widths) => _saveListColumnWidths(true, widths),
      columnOrder: _appPreferences.value.singleBookColumnOrder,
      previewWidth: _appPreferences.value.libraryPreviewWidth,
      onPreviewWidthChanged: _saveListPreviewWidth,
      tableKey: _singleBookTable,
      tableFilters: _tableFilters,
      onFilterColumn: _openLibraryFilters,
      buildRelatedLinks: _buildListRelatedLinks,
      buildLinkCell: (id) => _buildListRelatedLinks(id, inTable: true),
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
        mediaScope: novelShelf ? '轻小说' : null, // l10n-ignore
      ),
    );

    MediaLibraryScreen buildMediaLibrary({
      MediaLibraryLayoutBuilder? desktopLayout,
    }) {
      final singleBooks = _singleBooks;
      final viewState = _mediaViewState;
      return MediaLibraryScreen(
        key: ValueKey(viewState),
        phone: phone,
        viewState: viewState,
        pageTools: pageTools,
        title: pageTitle,
        emptyState: mediaEmptyState(),
        combineSearchAndStatus:
            _filter == '全部' && // l10n-ignore
            !touch &&
            Theme.of(context).platform == TargetPlatform.macOS,
        showWantedCategory: _filter != '欲读清单', // l10n-ignore
        extraActions: [
          if (touch) ?unitAction,
          ?managementAction,
          if (novelShelf && _lightNovels.enabled)
            IconButton(
              tooltip: tr('导入 EPUB'),
              onPressed: _importLightNovels,
              style: touch
                  ? LibraryPageTools.buttonStyle(context)
                  : LibraryWindowToolbar.buttonStyle(context),
              icon: CNSystemSymbol(
                'arrow.down.doc',
                fallback: CupertinoIcons.arrow_down_doc,
                size: libraryBrowseSymbolSize(context),
              ),
            ),
        ],
        series: mediaSectionSeries,
        selectedReadingScope: _selectedReadingScope,
        wantToRead: media.wantToRead,
        metadataFor: _mediaMetadataFor,
        personalRatingFor: _mediaPersonalRatingFor,
        personalTagsFor: _mediaPersonalTagsFor,
        metadataRevision: media.metadataRevision,
        personalRevision: _mediaPersonalRevision,
        preferences: _appPreferences.value,
        covers: _covers,
        singleBooks: singleBooks,
        bookEditionLabels: singleBooks && novelShelf
            ? {
                for (final summary in mediaSectionSeries)
                  for (final entry in summary.documents)
                    entry.document.id: lightNovelEditionLabel(
                      _lightNovels.editionFor(entry.document.id),
                    ),
              }
            : const {},
        onShowBookMenu: singleBooks
            ? (context, entry, position) =>
                  singleBookView.showBookMenu(context, entry, position)
            : null,
        onShowSeries: (summary) => _showSeries(
          summary,
          mediaScope: switch (_filter) {
            '全部' when !singleBooks => '漫画', // l10n-ignore
            '轻小说' => '轻小说', // l10n-ignore
            _ => null,
          },
        ),
        onRead: _openEntry,
        onReadFromBeginning: _openFromBeginning,
        onToggleWantToRead: (summary) => _toggleWantToRead(summary.series.id),
        showHeading: touch,
        desktopLayout: desktopLayout,
        onCoverWidthChanged: widget.iPhone ? null : _setMediaCoverWidth,
        onToggleCardField: widget.iPhone ? null : _toggleMediaCardField,
        opening: _opening,
      );
    }

    final classicActions = _sectionManagement
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [?managementAction, ?browseActions],
          )
        : browseActions;

    final shortcutPreferences = _appPreferences.value.shortcuts;
    final applicationShortcuts = <SingleActivator, VoidCallback>{
      for (final binding in AppShortcut.settings.bindings(shortcutPreferences))
        binding: _openSettings,
      for (final binding in AppShortcut.search.bindings(shortcutPreferences))
        binding: _openSearch,
      for (final binding in AppShortcut.importFiles.bindings(
        shortcutPreferences,
      ))
        binding: importFiles,
    };

    Widget buildShellFrame({
      required Widget? mediaContent,
      required String? countLabel,
      required Widget? actions,
      required Widget? trailing,
    }) => CallbackShortcuts(
      bindings: {
        ...applicationShortcuts,
        if (homePrivacyAccess)
          for (final binding in const [
            SingleActivator(
              LogicalKeyboardKey.keyP,
              meta: true,
              shift: true,
              includeRepeats: false,
            ),
            SingleActivator(
              LogicalKeyboardKey.keyP,
              control: true,
              shift: true,
              includeRepeats: false,
            ),
          ])
            if (!applicationShortcuts.keys.any(
              (other) =>
                  ShortcutChord.encode(other) == ShortcutChord.encode(binding),
            ))
              binding: _openPrivacySpaceFromHome,
        if (batchSelection != null)
          const SingleActivator(LogicalKeyboardKey.escape): _finishSelection,
        if (_filter == '搜索') // l10n-ignore
          const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
      child: Focus(
        autofocus: true,
        debugLabel: 'library-shell',
        child: Scaffold(
          extendBody: phone && (_filter == '主页' || showsMedia), // l10n-ignore
          backgroundColor: phone
              ? switch (_filter) {
                  '主页' => libraryHomeCanvas(
                    CNPalette.of(context),
                  ), // l10n-ignore
                  '设置' => CNPalette.of(context).sidebar, // l10n-ignore
                  _ => CNPalette.of(context).canvas,
                }
              : null,
          bottomNavigationBar:
              phone && MediaQuery.viewInsetsOf(context).bottom == 0
              ? PhoneLibraryNavigation(
                  section: _filter == '搜索'
                      ? _beforeSearch
                      : _filter, // l10n-ignore
                  showSources: openSources != null,
                  onSelect: (value) {
                    if (value == _filter) return;
                    if (value == '设置') {
                      _initialSettingsCategory = null; // l10n-ignore
                    }
                    _selectSection(value);
                  },
                )
              : null,
          appBar: touch
              ? null
              : LibraryWindowToolbar(
                  title: pageTitle,
                  quietDestinations: _filter == '主页', // l10n-ignore
                  countLabel: countLabel,
                  liveCount: _filter == '笔记'
                      ? _notesWindowCount
                      : null, // l10n-ignore
                  windowsTitlebar: windowsTitlebar,
                  onWindowsDragRegionChanged: windowsRoute == null
                      ? null
                      : (region) => widget.windowsLibraryChrome
                            ?.updateDragRegion(windowsRoute, region),
                  collapsed: collapsed,
                  onToggleSidebar: _toggleSidebar,
                  onImport: importFiles,
                  importTooltip: importTooltip,
                  onOpenLocal: _pickLocalToOpen,
                  onImportFolder: importFolder,
                  onRescanLocalFolder: rescanLocalFolder,
                  onAdd: addPublication,
                  onSources: openSources,
                  onOnlineCatalogs: openOnlineCatalogs,
                  onWebComics: _openWebComics,
                  onSearch: windowsChrome || (!showsMedia && search == null)
                      ? _openSearch
                      : null,
                  search: search,
                  unitAction: unitAction,
                  destinations: destinations,
                  actions: actions,
                  trailing: trailing,
                ),
          body: _LibraryOpeningRow(
            includeStatusBarInset: touch,
            includeSideInsets: phone,
            openingTitle: _openingTitle,
            onCancel: _cancelReaderOpening,
            children: [
              if (!phone)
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
                    windowsWorkspace: windowsChrome,
                    showSources: openSources != null,
                    selected: _filter,
                    onSelected: _selectSection,
                    showArtbookSection:
                        _appPreferences.value.showArtbookSection,
                    showLightNovelSection:
                        _appPreferences.value.showLightNovelSection,
                    shelvesExpanded:
                        _appPreferences.value.sidebarShelvesExpanded,
                    onToggleShelves: _toggleSidebarShelves,
                    shelves: _catalog.shelves,
                    shelfIcons: _appPreferences.value.shelfIcons,
                    onChangeShelfIcon: _changeShelfIcon,
                    onCreateShelf: () {
                      AdaptiveLibraryNavigation.maybeOf(
                        context,
                      )?.controller.close();
                      _createShelf();
                    },
                    onRenameShelf: _renameShelf,
                    onMoveShelf: _moveShelf,
                    onDeleteShelf: _deleteShelf,
                  ),
                ),
              _LibraryWorkspacePane(
                heading:
                    windowsChrome &&
                        (_filter != '笔记' || trailing != null) // l10n-ignore
                    ? WindowsLibraryPageHeading(
                        key: const ValueKey('library-page-header'),
                        title: _filter == '笔记'
                            ? null
                            : pageTitle, // l10n-ignore
                        countLabel: countLabel,
                        actions: actions,
                        trailing: trailing,
                        search: search,
                        unitAction: unitAction,
                        alignWithMediaContent: mediaContent != null,
                      )
                    : null,
                child:
                    _filter ==
                        '设置' // l10n-ignore
                    ? SettingsPage(
                        phone: phone,
                        showHeading: touch,
                        pageTools: phone ? null : pageTools,
                        initialCategory: _initialSettingsCategory,
                        appPreferences: _appPreferences,
                        readerPreferences: _readerPreferences,
                        readStatuses: _readSettingsStatuses,
                        statusChanges: _settingsStatusChanges,
                        onAccounts: widget.onAccounts,
                        onBangumi: _bangumi == null ? null : _openBangumi,
                        onDeepLSettings: _openDeepLSettings,
                        onAiTranslationSettings: _openAiTranslationSettings,
                        onOpdsConnections:
                            OnlineCatalogService.maybeOf(_catalog) == null
                            ? null
                            : _manageOpdsConnections,
                        onKindle: _kindleAvailable
                            ? () => showKindleSettings(
                                _kindleMail,
                                context: context,
                              )
                            : null,
                        onICloudDriveSync: _openICloudDriveSync(),
                        onBaiduUpload: _openBaiduUpload(),
                        onNutstoreSync: _openNutstoreSync(),
                        onNutstoreSyncNow: _syncNutstoreNow,
                        onAgentSettings: _openAgentSettings(),
                        onLocalStorage: _openLocalStorage(),
                        onPrivacySpace: _hasPrivacySpace
                            ? _openPrivacySpaceFromSettings
                            : null,
                        onThirdPartyLicenses: () =>
                            showThirdPartyLicenses(context),
                        onUserGuide: () => showUserGuide(context),
                        onGuideWebsite: _openGuideWebsite,
                        onLibraryFolders: _openLibraryFolders(),
                        onLightNovelModule: () =>
                            showLightNovelModulePanel(context, _lightNovels),
                        onFileAssociations:
                            touch ||
                                defaultTargetPlatform == TargetPlatform.windows
                            ? () => showFileAssociations(context, phone: phone)
                            : null,
                        onBackup: widget.documentsDirectory == null
                            ? null
                            : () => showBackupPanel(
                                context,
                                LibraryBackup(
                                  p.dirname(widget.documentsDirectory!),
                                  beforeCreate: _readerPreferences.flush,
                                ),
                                _downloadBusy,
                                privacy: widget.privacy,
                              ),
                        onNotes: () => _selectSection('笔记'), // l10n-ignore
                      )
                    : showsMedia
                    ? mediaContent ?? buildMediaLibrary()
                    : novelShelf
                    ? LightNovelLibraryPage(
                        catalog: _catalog,
                        store: _lightNovels,
                        isSeriesVisible: _publicSeries,
                        covers: _covers,
                        pageTools: pageTools,
                        showHeading: touch,
                        onRead: _openEntry,
                        onReadNote: (entry, note) => _openEntry(
                          entry,
                          targetTextAnchor: note.anchor,
                          lookupOnly: true,
                        ),
                        onImport: _importLightNovels,
                        onManageModule: () =>
                            showLightNovelModulePanel(context, _lightNovels),
                        onOpenVocabulary: _catalog is SqliteLibraryCatalog
                            ? _openVocabulary
                            : null,
                        onShowBookDetails: _showSeries,
                      )
                    : _filter ==
                          '阅读统计' // l10n-ignore
                    ? ReadingStatisticsPage(
                        privacy: widget.privacy,
                        showHeading: touch,
                        store: _readingStatistics,
                        pageTools: pageTools,
                      )
                    : _filter ==
                          '主页' // l10n-ignore
                    ? LibraryHome(
                        phone: phone,
                        showHeading: touch,
                        pageTools: pageTools,
                        series: visibleMedia,
                        selectedReadingScope: _selectedReadingScope,
                        layout: phone
                            ? HomeLayout.readingFocus
                            : _appPreferences.value.homeLayout,
                        coverWidth: phone
                            ? 124
                            : _appPreferences.value.homeCoverWidth,
                        showComicTitles:
                            _appPreferences.value.showHomeComicTitles,
                        progressStyle: _appPreferences.value.homeProgressStyle,
                        volumeCountMode: volumeCountMode,
                        showPublicationStatusOnCovers:
                            _appPreferences.value.showPublicationStatusOnCovers,
                        wantToRead: media.wantToRead,
                        covers: _covers,
                        activitySummary: LibraryHomeActivity(
                          statistics: _readingStatistics,
                          catalog: _catalog,
                          annotations: widget.annotationStore,
                          privacy: widget.privacy,
                          annotationChanges: _seriesNotesRevision,
                          onShowStatistics: () =>
                              _selectSection('阅读统计'), // l10n-ignore
                          onShowNotes: () =>
                              _selectSection('笔记'), // l10n-ignore
                          onOpenNote: _openSearchNote,
                        ),
                        onRead: _openEntry,
                        onReadFromBeginning: _openFromBeginning,
                        onShowSeries: _showSeries,
                        onToggleWantToRead: (summary) =>
                            _toggleWantToRead(summary.series.id),
                        onShowLibrary: () =>
                            _selectSection('媒体库'), // l10n-ignore
                        onImport: importFiles,
                        onBrowseSources: openSources,
                        onTitleLongPress: touch && homePrivacyAccess
                            ? _openPrivacySpaceFromHome
                            : null,
                        onShowWantToRead: () =>
                            _selectSection('欲读清单'), // l10n-ignore
                        onShowReading: () => _selectSection(
                          '所有作品', // l10n-ignore
                          reading: LibraryReadingFilter.reading,
                          sort: LibrarySort.recentRead,
                        ),
                        onShowRecentAdded: () => _selectSection(
                          '所有作品', // l10n-ignore
                          sort: LibrarySort.recentAdded,
                        ),
                        opening: _opening,
                      )
                    : _filter ==
                          '搜索' // l10n-ignore
                    ? GlobalSearchPage(
                        privacy: widget.privacy,
                        pageTools: pageTools,
                        catalog: _catalog,
                        store: widget.annotationStore,
                        controller: _globalSearch,
                        covers: _covers,
                        tagsBySeries: tagsBySeries,
                        onOpenBook: _openEntry,
                        onOpenNote: _openSearchNote,
                        contentSearch: widget.contentSearch,
                        onOpenContent: _openSearchContent,
                        embedded: true,
                      )
                    : _filter ==
                          '笔记' // l10n-ignore
                    ? NotesGallery(
                        privacy: widget.privacy,
                        phone: phone,
                        showHeading: touch || windowsChrome,
                        windowCount: touch || windowsChrome
                            ? null
                            : _notesWindowCount,
                        onOpenVocabulary: _catalog is SqliteLibraryCatalog
                            ? _openVocabulary
                            : null,
                        pageTools: phone ? null : pageTools,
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
                    : _filter ==
                          '题材标签' // l10n-ignore
                    ? GenreTagsPage(
                        showHeading: touch,
                        pageTools: pageTools,
                        searchController: _genreSearch,
                        tagCounts: countTags(),
                        onSelected: (tag) => _selectSection('tag:$tag'),
                      )
                    : _filter == '网盘来源' &&
                          widget.sources !=
                              null // l10n-ignore
                    ? SourcesScreen(
                        privacy: widget.privacy,
                        phone: phone,
                        showHeading: touch,
                        pageTools: phone ? null : pageTools,
                        controller: widget.sources!,
                        onOnlineCatalogs: openOnlineCatalogs,
                        onReadTemporary: _openTemporarySource,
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
                            // l10n-ignore
                            return;
                          }
                          _selectSection('全部'); // l10n-ignore
                          final summary = _catalog.seriesSummaries.firstWhere(
                            (s) => s.series.id == entry.series.id,
                          );
                          _showSeries(summary);
                        },
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ?browseHeader,
                          Expanded(
                            child: entries.isEmpty
                                ? artbookShelf
                                      ? CNEmptyState(
                                          icon: const Icon(
                                            CupertinoIcons.photo_on_rectangle,
                                            size: 38,
                                          ),
                                          title:
                                              allEntries.any(
                                                PublicationSection
                                                    .artbook
                                                    .includes,
                                              )
                                              ? tr('没有符合当前筛选条件的画集')
                                              : tr('还没有画集'),
                                          description: tr(
                                            '导入画集时可以指定所属作品或独立系列。',
                                          ),
                                          primaryAction: FilledButton(
                                            onPressed: importFiles,
                                            child: Text(tr('导入画集')),
                                          ),
                                        )
                                      : LibraryEmptyState(
                                          storageScope: _storageShelf
                                              ? _filter
                                              : null,
                                          wantToRead:
                                              _filter == '欲读清单', // l10n-ignore
                                          readingFilter: _readingFilter,
                                          publicationFilter: _publicationFilter,
                                          authorFiltered: !_authorFilter.isAll,
                                          onAll: () => _selectSection(
                                            '全部',
                                          ), // l10n-ignore
                                          filtered:
                                              _filter != '全部', // l10n-ignore
                                          onAddToShelf: selectedShelf == null
                                              ? null
                                              : () => _openShelfAdd(
                                                  selectedShelf,
                                                ),
                                        )
                                : _singleBooks
                                ? singleBookView
                                : _listView
                                ? LibrarySeriesList(
                                    artbooks: artbookShelf,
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
                                    selectedReadingScope: _selectedReadingScope,
                                    onRead: _openSeriesReading,
                                  )
                                : LibrarySeriesGrid(
                                    artbooks: artbookShelf,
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
                                    selectedReadingScope: _selectedReadingScope,
                                    onRead: _openSeriesReading,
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

    Widget buildShell({
      Widget? mediaContent,
      Widget? mediaActions,
      int? mediaCount,
    }) {
      final countLabel = mediaCount != null
          ? (_singleBooks
                ? trf('{count} 本', {'count': mediaCount})
                : trf('{count} 部作品', {'count': mediaCount}))
          : browsePage
          ? (_singleBooks
                ? trf('{count} 本', {'count': browseCount})
                : trf('{count} 个系列', {'count': browseCount}))
          : null;
      final actions =
          mediaActions ??
          (_filter ==
                  '阅读统计' // l10n-ignore
              ? ReadingStatisticsHelpButton(
                  style: LibraryWindowToolbar.buttonStyle(context),
                )
              : classicActions);
      final trailing = _kindleJob == null
          ? null
          : ListenableBuilder(
              listenable: _kindleJob!,
              builder: (context, _) {
                final job = _kindleJob!;
                return IconButton(
                  tooltip: 'Kindle · ${job.status}',
                  style: CNCompactWindowToolbar.buttonStyle(context),
                  onPressed: () => _showKindleJob(context, job),
                  icon: Badge(
                    isLabelVisible:
                        job.stage == KindleSendStage.failed ||
                        job.stage == KindleSendStage.sent,
                    child: job.running
                        ? const SizedBox.square(
                            dimension: 15,
                            child: CircularProgressIndicator(strokeWidth: 1.6),
                          )
                        : const Icon(CupertinoIcons.paperplane, size: 17),
                  ),
                );
              },
            );

      return buildShellFrame(
        mediaContent: mediaContent,
        countLabel: countLabel,
        actions: actions,
        trailing: trailing,
      );
    }

    if (!touch && showsMedia) {
      return buildMediaLibrary(
        desktopLayout: (content, actions, count) => buildShell(
          mediaContent: content,
          mediaActions: actions,
          mediaCount: count,
        ),
      );
    }
    final shell = buildShell();
    if (widget.iPhone) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: CNPalette.of(context).dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: shell,
      );
    }
    if (Theme.of(context).platform != TargetPlatform.android || !touch) {
      return shell;
    }
    return PopScope<Object?>(
      canPop:
          _filter == '主页' && batchSelection == null && !_opening, // l10n-ignore
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final navigation = AdaptiveLibraryNavigation.maybeOf(context);
        if (navigation?.controller.scaffoldKey.currentState?.isDrawerOpen ==
            true) {
          navigation!.controller.close();
        } else if (_opening) {
          _cancelReaderOpening();
        } else if (batchSelection != null) {
          _finishSelection();
        } else if (_filter == '搜索') {
          // l10n-ignore
          _closeSearch();
        } else if (_filter.startsWith('tag:')) {
          unawaited(_selectSection('题材标签')); // l10n-ignore
        } else if (_sectionManagement) {
          _toggleSectionManagement();
        } else if (_filter != '主页') {
          // l10n-ignore
          final root = widget.androidPhone
              ? PhoneLibraryNavigation.rootSection(_filter)
              : _filter;
          unawaited(
            _selectSection(root == _filter ? '主页' : root),
          ); // l10n-ignore
        }
      },
      child: shell,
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
    final iconSize = libraryBrowseSymbolSize(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          _singleBooks
              ? trf('已选 {count} 本', {'count': selected.length})
              : trf('已选 {count} 个系列', {'count': selected.length}),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        if (!_listView)
          TextButton(
            onPressed: candidates.isEmpty
                ? null
                : () => setState(
                    () => _batchSelection = allSelected ? {} : {...candidates},
                  ),
            child: Text(allSelected ? tr('取消全选') : tr('全选')),
          ),
        FilledButton(
          onPressed: selected.isEmpty ? null : onManage,
          child: Text(tr('管理所选…')),
        ),
        IconButton(
          tooltip: tr('批量修改卷名'),
          style: CNCompactWindowToolbar.buttonStyle(context),
          onPressed: entries.isEmpty
              ? null
              : () async {
                  if (await _renamePublications(entries) && mounted) {
                    _finishSelection();
                  }
                },
          icon: CNSystemSymbol(
            'pencil',
            fallback: CupertinoIcons.pencil,
            size: iconSize,
          ),
        ),
        if (_canCropCovers)
          IconButton(
            tooltip: tr('批量裁剪封面'),
            style: CNCompactWindowToolbar.buttonStyle(context),
            onPressed: entries.isEmpty
                ? null
                : () async {
                    if (await _cropPublications(entries) && mounted) {
                      _finishSelection();
                    }
                  },
            icon: CNSystemSymbol(
              'crop',
              fallback: CupertinoIcons.crop,
              size: iconSize,
            ),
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
      _showMessage(tr('正在识别目录版别。'));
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
          trf('补齐 {count} 个文件', {'count': result.updated}),
          trf('跳过 {count} 个', {'count': result.unchanged}),
          if (result.unable > 0)
            trf('无法确认目录或版别 {count} 个', {'count': result.unable}),
          if (result.failed > 0) trf('失败 {count} 个', {'count': result.failed}),
        ].join(' · '),
      );
      return result.updated > 0;
    } catch (_) {
      _showMessage(tr('未能完成目录版别补齐，请重试。'), kind: CNNoticeKind.error);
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
          entries: _catalog.browseEntries.where(_publicEntry).toList(),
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
      _showMessage(tr('欲读清单未能更新，请重试。'));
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
      _showMessage(tr('列宽未能保存，请重试。'));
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
      _showMessage(tr('详情栏宽度未能保存，请重试。'));
    }
  }

  void _refreshDisplayPreferences() {
    if (!mounted) return;
    if (!_sectionIsVisible(_filter)) {
      unawaited(_selectSection('主页')); // l10n-ignore
      return;
    }
    setState(() {});
  }

  void _refreshLightNovels() {
    if (mounted) setState(() {});
  }

  Future<void> _importLightNovels() async {
    final imported = <LibraryEntry>[];
    await _importCbz(onlyEpub: true, onImported: imported.add);
    if (!mounted || !_lightNovels.enabled) return;
    final added = imported.where((entry) => entry.document.isReflowableEpub);
    try {
      _lightNovels.setSeriesIds({
        ..._lightNovels.seriesIds,
        for (final entry in added) entry.series.id,
      });
    } catch (_) {
      _showMessage(tr('EPUB 已导入，轻小说分类未能保存。可从“管理轻小说系列”重新添加。'));
    }
    await _selectSection('轻小说'); // l10n-ignore
  }

  void _setCoverWidth(double value) {
    try {
      _appPreferences.setLibraryCoverWidth(value);
    } catch (_) {
      _showMessage(tr('封面尺寸未能保存，请检查本机存储权限后重试。'));
    }
  }

  void _setMediaCoverWidth(double value) {
    try {
      _appPreferences.setMediaLibraryCoverWidth(value);
    } catch (_) {
      _showMessage(tr('封面尺寸未能保存，请检查本机存储权限后重试。'));
    }
  }

  void _toggleMediaCardField(MediaLibraryCardField field) {
    try {
      _appPreferences.toggleMediaLibraryCardField(field);
    } catch (_) {
      _showMessage(tr('卡片显示设置未能保存，请检查本机存储权限后重试。'));
    }
  }

  void _toggleSidebar() {
    try {
      _appPreferences.setSidebarCollapsed(
        !_appPreferences.value.sidebarCollapsed,
      );
    } catch (_) {
      _showMessage(tr('侧栏状态未能保存，请检查本机存储权限后重试。'));
    }
  }

  void _toggleSidebarShelves() {
    try {
      _appPreferences.setSidebarShelvesExpanded(
        !_appPreferences.value.sidebarShelvesExpanded,
      );
    } catch (_) {
      _showMessage(tr('书架展开状态未能保存，请检查本机存储权限后重试。'));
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
                              ? tr('作品')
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
        _browseSectionEntries(
          _filter,
          _catalog.browseEntries.where(_publicEntry),
        ).map((entry) => entry.series),
      ),
      columns: fields,
      filters: _listView ? _tableFilters : const [],
      initialColumn: initialColumn,
      showPublicationStatus: _filter != '画集', // l10n-ignore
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
      showPublicationStatus: _filter != '画集', // l10n-ignore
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
      _showMessage(tr('栏目设置未能保存，请重试。'));
    }
  }

  Future<void> _removeDownload(LibraryEntry entry) async {
    final offline = widget.offline;
    if (offline == null) return;
    try {
      if (await removeDownloadedCopy(context, offline, entry.document.id) &&
          mounted) {
        _showMessage(tr('已移除下载，书库记录、笔记和阅读进度已保留。'), kind: CNNoticeKind.success);
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          error is OfflineException && error.code == 'inUse'
              ? tr('请先关闭正在打开或阅读的漫画，再删除文件。')
              : tr('移除下载未完成，请重试。'),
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
    final entries = [...selected]
      ..sort(
        (a, b) => compareSeriesVolumes(SeriesVolumeSort.numberAscending, a, b),
      );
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
        if (removed > 0) trf('已移除 {count} 个下载。', {'count': removed}),
        if (remaining > 0) trf('{count} 个下载未移除。', {'count': remaining}),
        if (inUse) tr('请先关闭正在打开或阅读的卷册。'),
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
      _showMessage(tr('请先完成或取消当前阅读、下载，再删除书库记录。'));
      return;
    }
    final syncEnabled = widget.readingProgressSync?.librarySyncEnabled == true;
    final confirmed = await cnConfirm(
      context,
      title: tr('永久删除书库记录？'),
      message: [
        volumeDisplayName(entry, includeSeries: true),
        syncEnabled
            ? tr('这本漫画会从已开启书库同步的 Mac 上移除。')
            : tr('这本漫画会从此 Mac 的书库中移除。开启书库同步后，删除也会同步。'),
        tr('原文件和笔记会保留。'),
      ].join('\n'),
      confirm: tr('永久删除书库记录'),
      destructive: true,
    );
    if (!confirmed || !mounted || inUse()) return;
    try {
      catalog.permanentlyDeleteLibraryDocument(id);
      widget.downloadQueue?.remove(id);
      widget.baiduImportUpload?.remove(id);
      _refreshStorage();
      _showMessage(tr('已永久删除书库记录。'), kind: CNNoticeKind.success);
    } catch (_) {
      _showMessage(tr('书库记录未能删除，请重试。'), kind: CNNoticeKind.error);
    }
  }

  Future<void> _removeLocal(LibraryEntry entry) async {
    final removal = _localRemoval;
    if (removal == null) return;
    final imports = removal.importedReplicas(entry.document.id);
    final hasReference = imports.any(isReferencedLocalReplica);
    final hasCopy = imports.any(
      (replica) => !isReferencedLocalReplica(replica),
    );
    final confirmed = await cnConfirm(
      context,
      title: hasReference ? tr('移除本地来源？') : tr('删除本地导入文件？'),
      message: hasReference
          ? [
              tr('移除此书与外部原文件的关联。原文件、书库记录、笔记和阅读进度均会保留。'),
              if (hasCopy) tr('复制到漫笺的副本也会移除。'),
            ].join('\n')
          : tr('仅移除应用内的导入文件，保留书库记录、笔记和阅读进度。你当初选择的外部原文件不会删除。若没有其他副本，之后将暂时无法阅读。'),
      confirm: hasReference ? tr('移除本地来源') : tr('仅删除本地文件'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      final result = await removal.remove(entry.document.id);
      if (mounted) {
        _showMessage(
          result.deletedFiles > 0
              ? tr('已删除本地导入文件，笔记和阅读进度已保留。')
              : tr('已移除本地来源，原文件、笔记和阅读进度均保留。'),
        );
      }
    } catch (error) {
      if (mounted) {
        final partial =
            error is LocalImportRemovalException &&
                (error.deletedFiles > 0 || error.detachedFiles > 0)
            ? trf(
                '已删除 {deleted} 个文件，已移除 {detached} 个本地来源；其余操作未完成，可重试。书库记录、笔记和进度已保留。',
                {
                  'deleted': error.deletedFiles,
                  'detached': error.detachedFiles,
                },
              )
            : null;
        _showMessage(
          (error is OfflineException && error.code == 'inUse') ||
                  (error is LocalImportRemovalException &&
                      error.code == 'inUse')
              ? tr('请先关闭正在打开或阅读的漫画，再删除文件。')
              : partial ?? tr('本地文件移除未完成，请重试；书库记录、笔记和阅读进度已保留。'),
        );
      }
    } finally {
      _refreshStorage();
    }
  }

  SeriesSummary _seriesForView(
    SeriesSummary current,
    LibraryStorage storage,
    String? scope,
  ) {
    if (scope == null) return current;
    final entries = filterLibraryEntries(
      _browseSectionEntries(
        scope,
        current.documents,
        includeRelatedReferences: true,
      ),
      scope,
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

  final _readingScopes =
      Expando<
        ({
          SeriesEditionFilter? choice,
          String? preferred,
          SeriesSummary reading,
        })
      >();

  SeriesSummary? _selectedReadingScope(SeriesSummary summary) =>
      _readingScopeFor(
        summary,
        media: switch (_filter) {
          '画集' || '轻小说' => _filter, // l10n-ignore
          _ => null,
        },
      );

  SeriesSummary? _readingScopeFor(SeriesSummary summary, {String? media}) {
    final scope = (seriesId: summary.series.id.value, media: media);
    final prefs = _appPreferences.value;
    final choice = prefs.readingEditionFor(scope);
    final preferred = prefs.seriesReadingEditions[scope.seriesId];
    final cinematic = prefs.seriesDetailStyle == SeriesDetailStyle.cinematic;
    if (choice == null && preferred == null && !cinematic) return null;
    final cached = _readingScopes[summary];
    if (cached != null &&
        cached.choice == choice &&
        cached.preferred == preferred) {
      return cached.reading;
    }
    final reading = choice == null
        ? selectSeriesReadingEdition(
            seriesReadingEditions(primarySeriesReadingScope(summary).documents),
            preferredKey: preferred,
          )?.summary
        : resourceReadingScope(summary, choice);
    if (reading == null) return null;
    _readingScopes[summary] = (
      choice: choice,
      preferred: preferred,
      reading: reading,
    );
    return reading;
  }

  Future<void> _openSeriesReading(SeriesSummary summary) {
    final reading =
        _selectedReadingScope(summary) ?? primarySeriesReadingScope(summary);
    final resume = resolveSeriesResume(reading);
    if (resume == null) return _openEntry(firstSeriesEntry(reading));
    return resume.startsAtBeginning
        ? _openFromBeginning(resume.entry)
        : _openEntry(resume.entry);
  }

  Future<void> _openFromBeginning(LibraryEntry entry) =>
      _openEntry(entry, targetPageIndex: 0);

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
        title: Text(tr('离线下载')),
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
            child: Text(tr('关闭')),
          ),
        ],
      ),
    );
  }

  static const _kindleMail = KindleMail();
  KindleSendJob? _kindleJob;
  bool _kindleOpening = false, _kindleDialogOpen = false;
  bool get _kindleAvailable =>
      (_useNativeSettings || defaultTargetPlatform == TargetPlatform.windows) &&
      widget.documentsDirectory != null;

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
      if (mounted) _showMessage(tr('无法打开 Kindle 发送窗口，请检查本机保存的发件设置。'));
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
      cnShowNotice(
        context,
        CNNotice(title: tr('阅读状态未能保存，请重试。'), kind: CNNoticeKind.error),
        replaceCurrent: true,
      );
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
        _showMessage(tr('请先在设置中选择百度网盘上传目录。'));
      } else {
        await showBaiduImportUploadPanel(context, upload, sources: sources);
      }
      return;
    }
    final confirmed = await cnConfirm(
      context,
      title: tr('上传到百度网盘？'),
      message: trf('将「{title}」上传到「{account} · {directory}」。', {
        'title': volumeDisplayName(entry, includeSeries: true),
        'account': upload.accountLabel(destination.sourceId),
        'directory': destination.directory,
      }),
      confirm: tr('加入上传队列'),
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
        _showMessage(tr('已加入百度网盘上传队列。'), kind: CNNoticeKind.success);
        return;
      }
    } catch (_) {
      // The source or import can change while the confirmation is open.
    }
    _showMessage(tr('未能加入上传队列，请检查当前文件与上传目录。'), kind: CNNoticeKind.error);
  }

  bool get _canCropCovers =>
      _covers != null && widget.documentsDirectory != null;

  Future<void> _editSeriesFromList(
    SeriesId id, {
    bool? showPublicationStatus,
  }) async {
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
      showPublicationStatus: _filter == '画集'
          ? false
          : showPublicationStatus, // l10n-ignore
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
      if (mounted) _showMessage(tr('卷名未能保存，请重试。'));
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

  Future<Uint8List> _readSeriesBackgroundCover(
    SeriesSummary summary,
    CoverCache covers,
  ) async {
    final document = seriesCoverEntry(summary).document;
    final cover = seriesArtworkUri(summary);
    if (cover?.scheme == 'file') {
      try {
        return await File.fromUri(cover!).readAsBytes();
      } on FileSystemException {
        // The cover may already be displaying the fallback thumbnail.
      }
    }
    try {
      return await readCoverCropSource(covers, document.id);
    } catch (_) {
      final cached = await covers.readCachedBytes(document);
      if (cached == null) rethrow;
      return cached;
    }
  }

  Future<void> _showSeries(
    SeriesSummary summary, {
    bool fullSeries = false,
    String? mediaScope,
    SeriesWorkspacePage initialPage = SeriesWorkspacePage.reading,
  }) async {
    final seriesId = summary.series.id;
    if (!_canOpenSeries(seriesId)) return;
    final privateWorkspace = !_publicSeries(seriesId);
    bool canPresent() =>
        _canOpenSeries(seriesId) && _publicSeries(seriesId) != privateWorkspace;
    _cancelStartupRestore();
    final navigation = ++_navigation;
    final storageScope = fullSeries || privateWorkspace
        ? null
        : mediaScope ??
              (_storageShelf || _filter == '画集'
                  ? _filter
                  : null); // l10n-ignore
    final editionScope = (
      seriesId: seriesId.value,
      media: switch (storageScope) {
        '画集' || '轻小说' => storageScope, // l10n-ignore
        _ => null,
      },
    );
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
    final backgroundSelection = ValueNotifier<SeriesBackgroundSelection>(
      const SeriesBackgroundSelection(),
    );
    var backgroundClosed = false;
    var choosingBackground = false;
    final backgroundLoaded = backgrounds
        ?.loadSelection(summary.series.id)
        .then(
          (selection) {
            if (!backgroundClosed) backgroundSelection.value = selection;
          },
          onError: (Object error, StackTrace _) {
            debugPrint('Failed to load series background: $error');
          },
        );
    unawaited(backgroundLoaded);
    final catalog = _catalog;
    final snapshot = SeriesDetailSnapshot(catalog, summary, widget.offline);
    DocumentId? privateVolumeGroupAnchor;
    SeriesSummary? indexedSummary;
    late SeriesEditionCatalog editionCatalog;

    void removeFromPrivacySpace() {
      if (canPresent()) unawaited(_setSeriesPrivate(seriesId, false));
    }

    _cancelReaderOpening();
    final windowsChrome = privateWorkspace ? null : widget.windowsLibraryChrome;
    final route = _seriesPageRoute<_SeriesReadingTarget>(
      settings: windowsChrome == null
          ? null
          : WindowsLibraryWindowChrome.seriesRouteSettings,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => ListenableBuilder(
          listenable: Listenable.merge([
            widget.privacy,
            widget.preparations,
            widget.sources?.discovery,
            _storageRevision,
            _appPreferences,
            snapshot,
          ]),
          builder: (context, _) {
            if (!canPresent()) {
              return const ColoredBox(color: Colors.black);
            }
            final (summary: fullSummary, :storage, :shelves, :seriesShelves) =
                snapshot.read();
            final currentSummary = _seriesForView(
              fullSummary,
              storage,
              storageScope,
            );
            final primaryReading = primarySeriesReadingScope(currentSummary);
            if (!identical(indexedSummary, currentSummary)) {
              editionCatalog = SeriesEditionCatalog(
                currentSummary.documents,
                lastRead: primaryReading.lastRead?.document.id,
              );
              indexedSummary = currentSummary;
            }
            final editionFilter = editionCatalog.resolve(
              _appPreferences.value.seriesResourceEditions[editionScope],
            );
            final volumeSummary = filterSeriesEdition(
              currentSummary,
              editionFilter,
              catalog: editionCatalog,
            );
            final savedReadingEdition = _appPreferences.value.readingEditionFor(
              editionScope,
            );
            final readingFilter = editionCatalog.resolve(savedReadingEdition);
            final linkedReading = savedReadingEdition == null
                ? null
                : readingFilter == editionFilter
                ? volumeSummary
                : filterSeriesEdition(
                    currentSummary,
                    readingFilter,
                    catalog: editionCatalog,
                  );
            final filteredPublications = volumeSummary.documents
                .map((entry) => entry.publication.id)
                .toSet();
            final visibleFileIds = {
              for (final entry in volumeSummary.documents) entry.document.id,
            };
            final hiddenVersionPublications = <PublicationId>{
              if (!editionFilter.isAll)
                for (final entry in fullSummary.documents)
                  if (filteredPublications.contains(entry.publication.id) &&
                      !visibleFileIds.contains(entry.document.id))
                    entry.publication.id,
            };
            String? sharedScopeNotice(
              Iterable<LibraryEntry> entries,
              String field,
            ) {
              final editedDocuments = entries
                  .map((entry) => entry.document.id)
                  .toSet();
              final publications = entries
                  .map((entry) => entry.publication.id)
                  .toSet();
              return fullSummary.documents.any(
                    (entry) =>
                        publications.contains(entry.publication.id) &&
                        !editedDocuments.contains(entry.document.id),
                  )
                  ? trf('同一卷册的其他版本也会使用此{field}。', {'field': field})
                  : null;
            }

            final volumeSort = privateWorkspace
                ? SeriesVolumeSort.numberAscending
                : _volumeSort;
            final groupKey = (
              summary.series.id,
              volumeSort,
              storageScope,
              storageScope == null ? null : _readingFilter,
              editionFilter,
            );
            Future<void> open(
              LibraryEntry entry, {
              int? pageIndex,
              Annotation? annotation,
            }) async {
              if (!canPresent()) return;
              if (_shouldShowFileLocations(entry) &&
                  !await _showFileLocations(entry)) {
                return;
              }
              if (!context.mounted ||
                  ModalRoute.of(context)?.isCurrent != true ||
                  !canPresent()) {
                return;
              }
              Navigator.of(context).pop((
                entry: entry,
                pageIndex: pageIndex,
                annotation: annotation,
              ));
            }

            if (privateWorkspace &&
                _appPreferences.value.seriesDetailStyle ==
                    SeriesDetailStyle.classic) {
              return PrivateSeriesDetailScreen(
                summary: fullSummary,
                covers: _covers,
                fileAvailability: _fileAvailability,
                descriptionPosition:
                    _appPreferences.value.seriesDescriptionPosition,
                readingStyle: _appPreferences.value.volumeReadingStyle,
                onOpen: open,
                onOpenFromBeginning: (entry) => open(entry, pageIndex: 0),
                onRemoveFromPrivacySpace: removeFromPrivacySpace,
                onLock: widget.privacy!.lock,
              );
            }

            Future<void> openChapters(
              LibraryEntry? entry, {
              SeriesSummary? readingScope,
            }) async {
              if (!canPresent()) return;
              final preparations = widget.preparations;
              final cancellable = preparations?.openRawCancellable;
              final editorial = EditorialAccessScope.maybeOf(context);
              final selected = await showSeriesChapters(
                context,
                summary:
                    readingScope ??
                    (editionFilter.isExact ? volumeSummary : currentSummary),
                initialEditionScope: readingScope ?? volumeSummary,
                initialVolume: entry,
                onAddDirectory: editorial?.supported == true
                    ? (dialog, entry) =>
                          editorial!.edit(dialog, entry.document.id)
                    : null,
                onBatchChapters: editorial?.supported == true
                    ? editorial!.openBatchChapters
                    : null,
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

            final batchOperations = catalog is LibrarySeriesBatchOperations
                ? catalog as LibrarySeriesBatchOperations
                : null;
            bool markVolumes(List<LibraryEntry> entries, bool isRead) {
              if (!canPresent() || !identical(_catalog, catalog)) return false;
              try {
                final ids = entries.map((entry) => entry.document.id);
                if (batchOperations != null) {
                  batchOperations.setSeriesDocumentsRead(seriesId, ids, isRead);
                } else {
                  for (final id in ids) {
                    catalog.setDocumentRead(id, isRead);
                  }
                }
              } catch (_) {
                cnShowNotice(
                  context,
                  CNNotice(
                    title: tr('阅读状态未能全部保存，请重试。'),
                    kind: CNNoticeKind.error,
                  ),
                  replaceCurrent: true,
                );
                return false;
              }
              if (context.mounted) refresh(() {});
              return true;
            }

            Future<bool> moveVolumes(
              List<LibraryEntry> entries, {
              bool merge = false,
            }) async {
              if (batchOperations == null) return false;
              final moved = await transferSeriesVolumes(
                context,
                catalog: catalog,
                operations: batchOperations,
                source: fullSummary.series,
                selected: entries,
                isSeriesVisible: (id) =>
                    identical(_catalog, catalog) && _publicSeries(id),
                merge: merge,
              );
              if (!moved || !context.mounted) return moved;
              if (snapshot.read().summary.documents.isEmpty &&
                  ModalRoute.of(context)?.isCurrent == true) {
                Navigator.of(context).pop();
              } else {
                refresh(() {});
              }
              return true;
            }

            return SeriesDetailScreen(
              windowsChrome: windowsChrome,
              phone: widget.iPhone,
              onLockPrivacySpace: privateWorkspace
                  ? widget.privacy!.lock
                  : null,
              onRemoveFromPrivacySpace: privateWorkspace
                  ? removeFromPrivacySpace
                  : null,
              initialPage: initialPage,
              annotationStore: widget.annotationStore,
              annotationChanges: _seriesNotesRevision,
              annotationDocumentIds: {
                for (final entry in fullSummary.documents) entry.document.id,
              },
              onOpenAnnotation: (note) {
                final entry = catalog.browseDocument(note.documentId);
                if (entry != null && entry.series.id == summary.series.id) {
                  unawaited(open(entry, annotation: note));
                }
              },
              readingActivityBuilder: (_) =>
                  _seriesActivity(fullSummary, readingHome: true),
              onBrowseAuthor: _openAuthor,
              personalActivity: Builder(
                builder: (_) => _seriesActivity(fullSummary),
              ),
              downloadAction: (entry) =>
                  _bookDownloadAction(context, entry, storage),
              onSendToKindle: !privateWorkspace && _kindleAvailable
                  ? (entry) => _sendToKindle(context, entry)
                  : null,
              onReviewVolume: _reviewPublication,
              onRemarkVolume: _remarkPublication,
              onFolderSettingsVolume: _entryFolderSettings,
              onRenameVolume: (entry) => _renamePublication(
                entry,
                scopeNotice: sharedScopeNotice([entry], tr('卷名')),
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
                scopeNotice: sharedScopeNotice(entries, tr('卷名')),
              ),
              onCropVolumes: _canCropCovers
                  ? (entries) => _cropPublications(
                      entries,
                      scopeNotice: sharedScopeNotice(entries, tr('封面')),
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
              background: backgroundSelection,
              onManageSeriesBackground: backgrounds == null
                  ? null
                  : (previewBuilder, previewViewport, artworkViewport) async {
                      if (choosingBackground) return;
                      choosingBackground = true;
                      try {
                        // A slow managed directory must not open the editor
                        // with the provisional automatic choice.
                        await backgroundLoaded;
                        if (!context.mounted || backgroundClosed) return;
                        final series = fullSummary.series;
                        final metadata = widget.sources?.discovery?.store
                            .metadata(series.id.value);
                        final choice = await chooseSeriesBackground(
                          context,
                          seriesId: series.id,
                          title: series.title,
                          searchAliases: [
                            ?series.originalTitle,
                            if (metadata != null)
                              ...SeriesMetadata(metadata).names,
                          ],
                          store: backgrounds,
                          currentBackground: backgroundSelection.value.uri,
                          currentSelection: backgroundSelection.value,
                          previewBuilder: previewBuilder,
                          previewViewport: previewViewport,
                          artworkViewport: artworkViewport,
                          loadCover: switch (_covers) {
                            final covers?
                                when fullSummary.publications.isNotEmpty =>
                              () => _readSeriesBackgroundCover(
                                fullSummary,
                                covers,
                              ),
                            _ => null,
                          },
                        );
                        if (!backgroundClosed && choice != null) {
                          backgroundSelection.value = choice.selection;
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
                      scopeNotice: sharedScopeNotice([entry], tr('封面')),
                    )
                  : null,
              onResetBookCover: _resetBookCover,
              openMetadataDocument: widget.openDocument,
              loadMetadata: _bookMetadata.load,
              hasEditedFileMetadata: catalog is SqliteLibraryCatalog
                  ? (id) {
                      final content = catalog.editorialContent(id);
                      return content != null &&
                          (content.metadata.isNotEmpty ||
                              content.chapters.isNotEmpty);
                    }
                  : null,
              onShowChapters:
                  volumeSummary.documents.any(supportsSeriesChapters)
                  ? openChapters
                  : null,
              onShowReadingChapters: (entry, scope) =>
                  openChapters(entry, readingScope: scope),
              wantToRead: _catalog.wantToReadSeriesIds.contains(
                summary.series.id,
              ),
              onMoveToPrivacySpace: privateWorkspace || widget.privacy == null
                  ? null
                  : () => _setSeriesPrivate(summary.series.id, true),
              onToggleWantToRead: () {
                _toggleWantToRead(summary.series.id);
                refresh(() {});
              },
              storageScope: storageScope,
              storage: storage,
              onUpload: privateWorkspace || widget.baiduImportUpload == null
                  ? null
                  : (entry, replica) =>
                        _uploadImportedVolume(context, entry, replica),
              onRemoveLocal: _localRemoval == null ? null : _removeLocal,
              onRemoveDownload: widget.offline == null ? null : _removeDownload,
              onPermanentlyDelete: _catalog is SqliteLibraryCatalog
                  ? _permanentlyDelete
                  : null,
              remoteRelocationAction: _remoteRelocationAction,
              discovery:
                  fullSummary.documents.any(
                    (entry) =>
                        PublicationSection.main.includes(entry) ||
                        PublicationSection.special.includes(entry),
                  )
                  ? widget.sources?.discovery
                  : null,
              relatedLinks: widget.buildSeriesRelatedLinks?.call(
                summary.series.id,
              ),
              appPreferences: _appPreferences,
              sort: volumeSort,
              onSort: (value) {
                if (!privateWorkspace) refresh(() => _volumeSort = value);
              },
              volumeGroupAnchor: privateWorkspace
                  ? privateVolumeGroupAnchor
                  : _volumeGroupAnchors[groupKey],
              onVolumeGroupChanged: (anchor) => refresh(() {
                if (privateWorkspace) {
                  privateVolumeGroupAnchor = anchor;
                } else {
                  _volumeGroupAnchors[groupKey] = anchor;
                }
              }),
              editionCatalog: editionCatalog,
              linkedReading: linkedReading == null
                  ? null
                  : (
                      summary: linkedReading,
                      group: readingFilter.isAll
                          ? editionCatalog.groups.singleOrNull ?? readingFilter
                          : readingFilter,
                      fallback: savedReadingEdition != readingFilter,
                    ),
              onResetReadingEdition: () =>
                  _appPreferences.resetResourceReadingEdition(editionScope),
              editionFilter: editionFilter,
              hiddenVersionPublications: hiddenVersionPublications,
              onEditionFilterChanged: (filter) {
                try {
                  _appPreferences.setSeriesResourceEdition(
                    editionScope,
                    filter,
                  );
                } on FileSystemException {
                  cnShowNotice(
                    context,
                    CNNotice(
                      title: tr('版本选择未能保存，请检查本机存储权限后重试。'),
                      kind: CNNoticeKind.error,
                    ),
                    replaceCurrent: true,
                  );
                }
              },
              summary: currentSummary,
              seriesDocuments: fullSummary.documents,
              filteredDocuments: volumeSummary.documents,
              fileAvailability: _fileAvailability,
              onEdit: () async {
                final current = _catalog.findSeries(summary.series.id);
                if (current == null) return;
                if (await editSeries(
                      context,
                      _catalog,
                      current,
                      showPublicationStatus:
                          storageScope ==
                              '画集' // l10n-ignore
                          ? false
                          : null,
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
              onMarkVolumesRead: (entries) => markVolumes(entries, true),
              onMarkVolumesUnread: batchOperations == null
                  ? null
                  : (entries) => markVolumes(entries, false),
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
                          (a, b) => compareSeriesVolumes(
                            SeriesVolumeSort.numberAscending,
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
                              if (storageScope != null) tr(storageScope),
                              if (!editionFilter.isAll) editionFilter.label,
                              if (storageScope == null && editionFilter.isAll)
                                tr('全系列'),
                            ].join(' · '),
                          ) &&
                          context.mounted) {
                        refresh(() {});
                      }
                    },
              onMove: privateWorkspace
                  ? null
                  : (entry) async {
                      if (await moveToSeries(
                            context,
                            _catalog,
                            entry,
                            isSeriesVisible: _publicSeries,
                          ) &&
                          context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
              onMoveVolumes: privateWorkspace || batchOperations == null
                  ? null
                  : moveVolumes,
              onMergeSeries:
                  privateWorkspace ||
                      batchOperations == null ||
                      fullSummary.documents.isEmpty
                  ? null
                  : () => moveVolumes(fullSummary.documents, merge: true),
              covers: _covers,
              coverRefresh: coverRefresh,
              repairingCovers: repairingCovers,
              onRepairCovers: widget.preparations?.covers == null
                  ? null
                  : () async {
                      if (repairingCovers) return;
                      refresh(() => repairingCovers = true);
                      try {
                        final result = await widget.preparations!.repairCovers(
                          fullSummary.documents.map(
                            (entry) => entry.document.id,
                          ),
                        );
                        if (!context.mounted) return;
                        refresh(() => coverRefresh++);
                        _showMessage(
                          result.failed == 0
                              ? trf('卷册封面已就绪 {ready} 张', {
                                  'ready': result.ready,
                                })
                              : trf('卷册封面已就绪 {ready} 张 · {failed} 张未能取得', {
                                  'ready': result.ready,
                                  'failed': result.failed,
                                }),
                        );
                      } catch (_) {
                        if (context.mounted) {
                          _showMessage(
                            tr('卷册封面修复失败，请重试。'),
                            kind: CNNoticeKind.error,
                          );
                        }
                      } finally {
                        if (context.mounted) {
                          refresh(() => repairingCovers = false);
                        }
                      }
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
                            trf(
                              '补齐 {updated} 卷 · 无需更新 {unchanged} 卷 · 无可用侧车 {missing} 卷 · 失败 {failed} 卷',
                              {
                                'updated': result.updated,
                                'unchanged': result.unchanged,
                                'missing': result.missing,
                                'failed': result.failed,
                              },
                            ),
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
              canDeleteLocalVolume: (entry) =>
                  storage.imported.contains(entry.document.id),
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
              onDeleteLocalVolumes: switch (_localRemoval) {
                final removal? => (entries) async {
                  try {
                    return await removeSeriesLocalImports(
                      context,
                      removal: removal,
                      catalog: catalog,
                      seriesId: seriesId,
                      selected: entries,
                      canRemove: () =>
                          canPresent() && identical(_catalog, catalog),
                    );
                  } finally {
                    _refreshStorage();
                  }
                },
                null => null,
              },
              onOpen: open,
              onOpenFromBeginning: (entry) => open(entry, pageIndex: 0),
              shelves: shelves,
              seriesShelves: seriesShelves,
              onToggleShelf: (shelfId) {
                final seriesId = summary.series.id;
                try {
                  final included = catalog
                      .shelfIdsForSeries(seriesId)
                      .contains(shelfId);
                  _catalog.updateShelfMembership(
                    shelfId,
                    series: [seriesId],
                    included: !included,
                  );
                  refresh(() {});
                } catch (_) {
                  cnShowNotice(
                    context,
                    CNNotice(
                      title: tr('书架操作失败，请重试。'),
                      kind: CNNoticeKind.error,
                    ),
                    replaceCurrent: true,
                  );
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
    _privateDetailSeries = privateWorkspace ? seriesId : null;
    _SeriesReadingTarget? selected;
    try {
      selected = await Navigator.of(context).push(route);
    } finally {
      snapshot.dispose();
      backgroundClosed = true;
      backgroundSelection.dispose();
      unawaited(backgrounds?.dispose());
      if (identical(_seriesRoute, route)) {
        _seriesRoute = null;
        _privateDetailSeries = null;
      }
    }
    if (selected != null &&
        mounted &&
        navigation == _navigation &&
        canPresent()) {
      await _openEntry(
        selected.entry,
        targetAnnotation: selected.annotation,
        targetPageIndex: selected.annotation == null
            ? selected.pageIndex
            : null,
        lookupOnly: selected.annotation != null,
      );
    }
    if (mounted) setState(() {});
  }

  PageRoute<T> _seriesPageRoute<T>({
    required WidgetBuilder builder,
    RouteSettings? settings,
  }) {
    if (widget.iPhone) {
      return CupertinoPageRoute<T>(builder: builder);
    }
    return PageRouteBuilder<T>(
      settings: settings,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => builder(context),
    );
  }

  void _managePhoneShelf(Shelf shelf, LibraryShelfAction action) {
    switch (action) {
      case LibraryShelfAction.rename:
        unawaited(_renameShelf(shelf));
      case LibraryShelfAction.changeIcon:
        unawaited(_changeShelfIcon(shelf));
      case LibraryShelfAction.moveUp:
        _moveShelf(shelf, -1);
      case LibraryShelfAction.moveDown:
        _moveShelf(shelf, 1);
      case LibraryShelfAction.delete:
        _deleteShelf(shelf);
    }
  }

  Future<void> _renameShelf(Shelf shelf) async {
    await renameLibraryShelf(context, _catalog, shelf);
    if (mounted) setState(() {});
  }

  void _moveShelf(Shelf shelf, int offset) {
    _catalog.moveShelf(shelf.id, offset);
    setState(() {});
  }

  void _deleteShelf(Shelf shelf) {
    _catalog.deleteShelf(shelf.id);
    setState(() {
      if (_filter == 'shelf:${shelf.id.value}') {
        _filter = widget.androidPhone ? '媒体库' : '全部'; // l10n-ignore
        _sectionManagement = false;
        _batchSelection = null;
      }
    });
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
        title: tr('新建书架'),
        inlineTitle: true,
        submit: tr('创建'),
        fields: [
          {
            'id': 'title',
            'label': tr('书架名称'),
            'required': true,
            'placeholder': tr('例如：想读的漫画'),
          },
        ],
      );
      title = values?['title'] as String? ?? '';
    } else {
      await showDialog<void>(
        context: formContext,
        builder: (context) {
          return CNDialog(
            title: Text(tr('新建书架')),
            content: Form(
              key: formKey,
              child: TextFormField(
                autofocus: true,
                decoration: InputDecoration(
                  labelText: tr('书架名称'),
                  hintText: tr('例如：想读的漫画'),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? tr('请输入书架名称')
                    : null,
                onSaved: (value) => title = value?.trim() ?? '',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('取消')),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  formKey.currentState!.save();
                  Navigator.pop(context);
                },
                child: Text(tr('创建')),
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
      cnShowNotice(
        formContext,
        CNNotice(title: tr('新建书架失败，请重试。'), kind: CNNoticeKind.error),
        replaceCurrent: true,
      );
      return;
    }
    if (initialSeries == null) _selectSection('shelf:${shelf.id.value}');
  }

  Future<void> _addPublication({PublicationType? publicationType}) async {
    _cancelStartupRestore();
    PublicationDraft? draft;
    if (CNNativeForms.available) {
      final data = await CNNativeForms.show(
        title: tr('添加条目'),
        submit: tr('添加到书库'),
        message: tr('建立书目信息；阅读漫画请使用“导入漫画”。'),
        fields: [
          {'id': 'series', 'label': tr('系列名称'), 'required': true},
          {'id': 'title', 'label': tr('卷册名称'), 'required': true},
          {'id': 'author', 'label': tr('作者（可选）')},
          {
            'id': 'pages',
            'label': tr('页数'),
            'value': '1',
            'positiveInteger': true,
          },
          {
            'id': 'format',
            'label': tr('格式'),
            'value': 'cbz',
            'options': [
              for (final format in DocumentFormat.values)
                {'value': format.name, 'label': format.name.toUpperCase()},
            ],
          },
        ],
      );
      if (data != null) {
        draft = PublicationDraft(
          series: data['series'] as String,
          title: data['title'] as String,
          author: data['author'] as String,
          pageCount: int.parse(data['pages'] as String),
          format: DocumentFormat.values.byName(data['format'] as String),
        );
      }
    } else {
      draft = await showDialog<PublicationDraft>(
        context: context,
        builder: (_) => const AddPublicationDialog(),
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
          type: publicationType ?? PublicationType.volume,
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
    _selectSection(
      publicationType == PublicationType.artbook ? '画集' : '全部',
    ); // l10n-ignore
  }

  LocalComicImporter _localImporter({
    bool temporarySources = false,
    bool identifyOnline = false,
    bool freshDownload = false,
  }) {
    final discovery = widget.sources?.discovery;
    return LocalComicImporter(
      catalog: _catalog,
      directory: widget.documentsDirectory!,
      replicaStore: widget.offline?.replicas,
      covers: _covers,
      importCopy: widget.importCbz,
      copyFile: temporarySources ? null : _localFiles.copyFile,
      readSidecar: Platform.isAndroid ? _localFiles.readMangaTagSidecar : null,
      androidDocumentIdentity: Platform.isAndroid && !temporarySources
          ? _localFiles.androidDocumentIdentity
          : null,
      listDirectory: _localFiles.listDirectory,
      allowPathReference: !temporarySources && _windowsPathReference,
      onMetadata: _bookMetadata.remember,
      temporarySources: temporarySources,
      freshDownload: freshDownload,
      batchSeriesMetadata: discovery == null || !freshDownload
          ? null
          : (ids) => discovery.store
                .metadataForSeries(ids.map((id) => id.value))
                .map(
                  (id, data) => MapEntry(SeriesId(id), SeriesMetadata(data)),
                ),
      seriesMetadata: discovery == null
          ? null
          : (id) {
              final data = discovery.store.metadata(id.value);
              return data == null ? null : SeriesMetadata(data);
            },
      lookupSeriesMetadata: identifyOnline ? discovery?.metadata.search : null,
    );
  }

  void _rememberImportedFolders(LocalComicImporter importer) {
    if (importer.importedOrigins.isEmpty) return;
    try {
      _readerPreferences.rememberDocumentFolders({
        for (final entry in importer.importedOrigins.entries)
          entry.key: FolderLocation.local(p.dirname(entry.value)),
      });
    } catch (_) {
      _showMessage(tr('漫画已导入，文件夹阅读设置未能保存。'));
    }
  }

  Future<void> _folderSettings(String path) async {
    await editFolderSettings(
      context,
      _readerPreferences,
      FolderLocation.local(path),
    );
  }

  bool get _desktopLocalImports => switch (Theme.of(context).platform) {
    TargetPlatform.macOS || TargetPlatform.windows => true,
    _ => false,
  };

  bool get _windowsPathReference =>
      Theme.of(context).platform == TargetPlatform.windows;

  String? _referenceLease(LocalFileSelection selection) =>
      switch ((Theme.of(context).platform, selection.canReference)) {
        (TargetPlatform.iOS || TargetPlatform.macOS, true) => selection.lease,
        _ => null,
      };

  Future<LibraryEntry?> _readableLocalImport(String path) async {
    if (widget.documentsDirectory == null) return null;
    final importer = _localImporter();
    final id = importer.knownPaths[normalizedLocalComicPath(path)];
    if (id == null || !await importer.isReadable(id)) return null;
    return _catalog.browseDocument(id);
  }

  Future<void> _importFolder({PublicationType? publicationType}) async {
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
        publicationType: publicationType,
        folderSelection: selection,
      );
    } catch (_) {
      if (mounted) _showMessage(tr('无法打开本地文件夹，请重新选择并检查访问权限。'));
    } finally {
      if (selection != null) await _localFiles.release(selection);
      _importingLocal = false;
    }
  }

  Future<void> _rescanLocalFolder() async {
    final previous = _localImportDirectory.last;
    if (_importingLocal || previous == null) return;
    _cancelStartupRestore();
    _importingLocal = true;
    LocalFileSelection? selection;
    try {
      final bookmark = previous.bookmark;
      selection = bookmark == null
          ? LocalFileSelection([previous.path])
          : await _localFiles.reopenImportFolder(bookmark);
      if (!mounted) return;
      final path = selection?.paths.singleOrNull;
      if (path == null || !await Directory(path).exists()) {
        _showMessage(tr('上次导入的文件夹无法访问，请重新选择目录并检查权限。'));
        return;
      }
      if (normalizedLocalComicPath(path) != previous.path) {
        _showMessage(tr('上次导入的文件夹位置已变化，请重新选择目录后再扫描。'));
        return;
      }
      if (mounted) {
        await _importBatch(
          folder: path,
          folderSelection: selection,
          referenceLease: _referenceLease(selection!),
          publicationType: previous.publicationType,
          initialMode: previous.mode,
          initialRecursive: previous.recursive,
          rescan: true,
        );
      }
    } catch (_) {
      if (mounted) _showMessage(tr('上次导入的文件夹无法访问，请重新选择目录并检查权限。'));
    } finally {
      if (selection != null) await _localFiles.release(selection);
      _importingLocal = false;
    }
  }

  Future<void> _importBatch({
    String? folder,
    List<String> files = const [],
    String? referenceLease,
    LocalFileSelection? folderSelection,
    bool temporarySources = false,
    PublicationType? publicationType,
    ValueChanged<LibraryEntry>? onImported,
    LocalImportMode initialMode = LocalImportMode.copy,
    bool initialRecursive = true,
    bool rescan = false,
  }) async {
    if (widget.documentsDirectory == null) {
      _showMessage(tr('当前预览未配置漫画存储位置'));
      return;
    }
    final importer = _localImporter(temporarySources: temporarySources);
    ({LocalImportMode mode, bool recursive})? importedFolder;
    await showLocalImportDialog(
      context,
      importer: importer,
      folder: folder,
      files: files,
      referenceLease: referenceLease,
      initialMode: initialMode,
      initialRecursive: initialRecursive,
      rescan: rescan,
      onFolderImported: (mode, recursive) {
        importedFolder = (mode: mode, recursive: recursive);
      },
      initialPublicationType: publicationType,
      onImported: onImported == null
          ? null
          : (result) => onImported(result.entry),
      includeExisting: onImported != null,
      onChanged: () {
        if (mounted) _refreshStorage();
      },
      onFolderSettings: temporarySources ? null : _folderSettings,
    );
    _rememberImportedFolders(importer);
    final options = importedFolder;
    if (mounted && _desktopLocalImports && folder != null && options != null) {
      try {
        final bookmark =
            Theme.of(context).platform == TargetPlatform.macOS &&
                folderSelection != null
            ? await _localFiles.bookmarkImportFolder(folderSelection)
            : null;
        await _localImportDirectory.remember(
          LocalImportDirectory(
            path: normalizedLocalComicPath(folder),
            mode: options.mode,
            recursive: options.recursive,
            publicationType: publicationType,
            bookmark: bookmark,
          ),
        );
      } catch (_) {
        if (mounted) _showMessage(tr('漫画已导入，未能保存此文件夹的重扫权限。'));
      }
    }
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

  Future<void> _pickLocalToOpen() async {
    if (_importingLocal) return;
    _cancelStartupRestore();
    _importingLocal = true;
    LocalFileSelection? selection;
    try {
      selection = await _localFiles.pick(forReading: true);
    } catch (_) {
      _showMessage(tr('无法选择本地漫画，请检查文件位置和访问权限。'));
    } finally {
      _importingLocal = false;
    }
    if (selection != null) {
      await _localFiles.openSelection(
        selection,
        (selected) => _openExternalFiles(selected, temporary: true),
      );
    }
  }

  Future<({Future<void> closed})?> _openExternalFiles(
    LocalFileSelection selection, {
    bool temporary = false,
  }) async {
    _cancelStartupRestore();
    if (!mounted || _importingLocal) {
      if (mounted) _showMessage(tr('请完成当前导入，再打开这批文件。'));
      return null;
    }
    _importingLocal = true;
    var mode = LocalImportMode.copy;
    try {
      final referenceLease = _referenceLease(selection);
      final selected = selection.paths.singleOrNull;
      final folder = selected != null && await Directory(selected).exists()
          ? selected
          : null;
      if (!mounted) return null;
      final files = selection.paths.where(isLocalComicPath).toList();
      if (folder != null || files.length > 1) {
        if (temporary) {
          _showMessage(tr('临时阅读时，请选择一本漫画。'));
          return null;
        }
        if (await _leaveForSource() && mounted) {
          _lockPrivacySection();
          await _importBatch(
            folder: folder,
            files: files,
            referenceLease: referenceLease,
            folderSelection: folder != null ? selection : null,
          );
        }
        return null;
      }
      if (files.isEmpty) {
        _showMessage(tr('请选择 CBZ、PDF、EPUB 或 MOBI 文件。'));
        return null;
      }

      final path = files.single;
      final openMode = temporary
          ? LocalOpenMode.readOnly
          : await chooseLocalOpenMode(context, path: path);
      if (openMode == null ||
          !mounted ||
          !await _leaveForSource() ||
          !mounted) {
        return null;
      }
      _lockPrivacySection();
      final shown = Completer<void>();
      if (openMode == LocalOpenMode.readOnly) {
        final closed = _openTemporaryLocal(
          path,
          referenceLease: referenceLease,
          onReaderShown: shown.complete,
        );
        await Future.any([shown.future, closed]);
        return (closed: closed);
      }
      final canReference = referenceLease != null || _windowsPathReference;
      final existing = canReference ? await _readableLocalImport(path) : null;
      if (!mounted) return null;
      if (canReference && existing == null) {
        final chosen = await chooseLocalImportMode(
          context,
          filename: p.basename(path),
        );
        if (chosen == null || !mounted) return null;
        mode = chosen;
      } else if (existing?.replica case final replica?
          when isReferencedLocalReplica(replica)) {
        mode = LocalImportMode.reference;
      }
      final result = await _importSingle(
        path,
        offerUpload: true,
        readAfterImport: true,
        mode: mode,
        selectionLease: referenceLease,
      );
      if (result != null && mounted) {
        final closed = _openEntry(result.entry, onReaderShown: shown.complete);
        await Future.any([shown.future, closed]);
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          mode == LocalImportMode.reference
              ? _referenceImportMessage(error)
              : tr('无法打开所选漫画，请检查文件是否完整及访问权限。'),
        );
      }
    } finally {
      _importingLocal = false;
    }
    return null;
  }

  Future<void> _importCbz({
    DocumentId? reattachTo,
    bool onlyEpub = false,
    PublicationType? publicationType,
    ValueChanged<LibraryEntry>? onImported,
  }) async {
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
      final files = selection.paths
          .where(
            (path) =>
                isLocalComicPath(path) &&
                (!onlyEpub || p.extension(path).toLowerCase() == '.epub'),
          )
          .toList();
      if (files.isEmpty) {
        _showMessage(
          onlyEpub ? tr('请选择 EPUB 小说文件。') : tr('请选择 CBZ、PDF、EPUB 或 MOBI 文件。'),
        );
        return;
      }
      if (reattachTo != null && files.length != 1) {
        _showMessage(tr('重新关联文件时，请只选择一本漫画。'));
        return;
      }
      if (files.length > 1 || (publicationType != null && reattachTo == null)) {
        await _importBatch(
          files: files,
          referenceLease: referenceLease,
          publicationType: publicationType,
          onImported: onImported,
        );
        return;
      }
      final path = files.single;
      final previousReplica = reattachTo == null
          ? null
          : _catalog.browseDocument(reattachTo)?.replica;
      final wasReference =
          previousReplica != null && isReferencedLocalReplica(previousReplica);
      if (referenceLease != null || _windowsPathReference) {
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
          (Theme.of(context).platform == TargetPlatform.iOS ||
              Theme.of(context).platform == TargetPlatform.macOS)) {
        final copy = await cnConfirm(
          context,
          title: tr('复制到漫笺？'),
          message: tr('所选位置未提供可保存的文件授权。复制后，这本漫画可在漫笺中离线阅读。'),
          confirm: tr('复制到漫笺'),
        );
        if (!copy || !mounted) return;
      }
      final result = await _importSingle(
        path,
        reattachTo: reattachTo,
        offerUpload: true,
        mode: mode,
        selectionLease: referenceLease,
      );
      if (result != null) onImported?.call(result.entry);
    } catch (error) {
      if (mounted) {
        _showMessage(
          mode == LocalImportMode.reference
              ? _referenceImportMessage(error)
              : error is ComicDocumentException
              ? error.message
              : tr('导入未完成，请检查文件、权限和剩余空间。'),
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
    bool readAfterImport = false,
    LocalImportMode mode = LocalImportMode.copy,
    String? selectionLease,
  }) async {
    if (widget.documentsDirectory == null) {
      _showMessage(tr('当前预览未配置漫画存储位置'));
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
    final importer = _localImporter(identifyOnline: reattachTo == null);
    final LocalComicImportResult result;
    try {
      result = await importer.importFile(
        path,
        reattachTo: reattachTo,
        mode: mode,
        selectionLease: selectionLease,
        reviewDuplicate: reattachTo == null
            ? (review) async {
                if (!mounted) return null;
                final visible = review.matches
                    .where((match) => _publicEntry(match.entry))
                    .toList();
                if (visible.isEmpty) {
                  return const LocalDuplicateDecision.importAsNew();
                }
                return reviewLocalDuplicate(
                  context,
                  LocalDuplicateReview(
                    path: review.path,
                    title: review.title,
                    matches: visible,
                    publicationType: review.publicationType,
                  ),
                  readAfterImport: readAfterImport,
                );
              }
            : null,
      );
    } on SourceException catch (error) {
      if (error.kind == SourceErrorKind.cancelled) return null;
      rethrow;
    }
    _rememberImportedFolders(importer);
    if (!mounted) return result;
    if (!_publicEntry(result.entry) &&
        !_canOpenSeries(result.entry.series.id)) {
      _showMessage(tr('无法在此处打开所选文件。'));
      return null;
    }
    if (reattachTo == null) _selectSection('全部'); // l10n-ignore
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
          message = tr('已加入百度网盘上传队列。');
        }
      } catch (_) {
        message = tr('未能加入上传队列，本机导入已保存。');
      }
    }
    _showMessage(
      message ??
          (result.existing
              ? tr('这本漫画已在书库中。')
              : result.entry.document.isReflowableEpub
              ? trf('已导入 {title} · {count} 节', {
                  'title': volumeDisplayName(result.entry, includeSeries: true),
                  'count': result.entry.document.pageCount,
                })
              : trf('已导入 {title} · {count} 页', {
                  'title': volumeDisplayName(result.entry, includeSeries: true),
                  'count': result.entry.document.pageCount,
                })),
    );
    return result;
  }

  String _referenceImportMessage(Object error) => switch (error) {
    ComicDocumentException() => error.message,
    SourceException() || DocumentCapabilityException() => sourceMessage(error),
    _ => tr('无法直接读取所选原文件，请检查文件位置和访问权限。'),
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
      if (recovered && isCurrent()) _showMessage(tr('已恢复此卷，可以继续阅读。'));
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
            ? tr('夸克网盘')
            : tr('百度网盘'),
    };
    final label = providers.length == 1 ? providers.single : tr('网盘');
    return (
      label: trf('更换{label}来源…', {'label': label}),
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
              title: Text(tr('选择要更换的网盘来源')),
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
                              tr('网盘来源'),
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
                  child: Text(tr('取消')),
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
    if (changed && isCurrent()) _showMessage(tr('已更换网盘来源。'));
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
      title: tr('此文件暂时无法在线读取'),
      message: tr('来源不支持分段读取。可以下载整册后在本机阅读。'),
      confirm: tr('加入下载队列'),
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

  Future<void> _openWebComics({bool favoritesOnly = false}) async {
    final directory = widget.documentsDirectory;
    late final WebComicStore store;
    store = WebComicStore(
      directory == null
          ? null
          : p.join(p.dirname(directory), 'web-comics.sqlite'),
      pageCache: widget.localStorage?.webComicPages,
      importDownload: directory == null
          ? null
          : (path, token, parts) async {
              final imported = await _localImporter(
                temporarySources: true,
                freshDownload: true,
              ).importFile(path, cancellation: token);
              final document = imported.entry.document;
              store.archives.record(
                document.id.value,
                document.fingerprint!,
                parts,
              );
              _refreshStorage();
            },
    );
    try {
      final route = webComicEntryRoute<void>(
        (_) => WebComicScreen(
          favoritesOnly: favoritesOnly,
          offline: WebOfflineLibrary(
            store,
            _catalog,
            _publicSeries,
            (entry, page) => _openEntry(entry, targetPageIndex: page),
          ),
          store: store,
          preferences: _readerPreferences,
          appPreferences: _appPreferences.value,
        ),
      );
      await Navigator.push(context, route);
      await route.completed;
    } finally {
      store.close();
    }
  }

  Future<void> _openOnlineCatalogs() async {
    final online = OnlineCatalogService.maybeOf(_catalog);
    if (online == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (catalogContext) => OnlineCatalogScreen(
          service: online,
          isSeriesVisible: _publicSeries,
          onDownloads: _openDownloadQueue,
          onOpenCollection: (documentId) async {
            if (!online.store.isInCollection(documentId)) return;
            final entry = _catalog.browseDocument(documentId);
            if (!mounted || entry == null) return;
            await _showSeries(
              summarizeSeries([entry]).single,
              fullSeries: true,
              initialPage: SeriesWorkspacePage.resources,
            );
          },
          onRead: (request) async {
            final entry = _catalog.browseDocument(request.documentId);
            if (mounted && entry != null) {
              await _openEntry(
                entry,
                targetPageIndex: request.pageIndex,
                routeIsActive: () =>
                    catalogContext.mounted &&
                    ModalRoute.of(catalogContext)?.isActive == true,
              );
            }
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openSearchContent(ContentSearchHit hit) async {
    final entry = _catalog.browseDocument(DocumentId(hit.documentId));
    if (entry == null || entry.document.fingerprint != hit.fingerprint) {
      try {
        widget.contentSearch?.forget(hit.id);
      } catch (_) {
        // A disposable index failure cannot authorize another file version.
      }
      _showMessage(tr('这条正文结果的原文件已变化或不在书库，请重新收录后再搜索。'));
      return;
    }
    await _openEntry(entry, targetContent: hit, lookupOnly: true);
  }

  ReaderLauncher _readerLauncher() {
    final preparations = widget.preparations;
    return ReaderLauncher(
      privacy: widget.privacy,
      iPhone: widget.iPhone,
      lightNovels: _lightNovels,
      contentSearch: widget.contentSearch,
      preferences: _readerPreferences,
      appPreferences: _appPreferences,
      editorialSuggestionsForSeries: (seriesId) => editorialSourceSuggestions(
        widget.sources?.discovery?.store.metadata(seriesId.value),
      ),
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
    );
  }

  Future<void> _openTemporaryLocal(
    String path, {
    String? referenceLease,
    required VoidCallback onReaderShown,
  }) async {
    final navigation = ++_navigation;
    _cancelReaderOpening();
    final request = _openingRequest = CancellationController();
    Future<bool> Function()? closeForSource;
    Directory? staged;
    Future<RandomAccessDataSource> openAndroidSelection() async {
      final cache = await getTemporaryDirectory();
      request.token.throwIfCancelled();
      final directory = staged = await cache.createTemp('manjian-local-read-');
      final target = p.join(directory.path, p.basename(path));
      request.token.throwIfCancelled();
      await _localFiles.copyFile(path, target);
      request.token.throwIfCancelled();
      return LocalFileDataSource.open(target);
    }

    try {
      await _readerLauncher().openTemporaryLocal(
        context,
        path,
        openSource: LocalFileAccess.isAndroidSelection(path)
            ? openAndroidSelection
            : referenceLease == null
            ? null
            : () => const IPadOriginalFiles().openSelection(
                path,
                referenceLease,
                cancellation: request.token,
              ),
        openingCancellation: request,
        isCurrent: () => mounted && navigation == _navigation,
        onReaderShown: () {
          if (identical(_openingRequest, request)) _openingRequest = null;
          onReaderShown();
        },
        onSourceCloseAvailable: (close) {
          _closeReaderForSource = closeForSource = close;
        },
        onLoading: (loading) {
          if (mounted && identical(_openingRequest, request)) {
            setState(() => _openingTitle = loading ? p.basename(path) : null);
          }
        },
      );
    } finally {
      if (identical(_openingRequest, request)) _openingRequest = null;
      if (identical(_closeReaderForSource, closeForSource)) {
        _closeReaderForSource = null;
      }
      if (staged case final directory?) {
        try {
          await directory.delete(recursive: true);
        } on FileSystemException {
          // The Android cache may already have been cleared by the system.
        }
      }
    }
  }

  Future<void> _openTemporarySource(
    SourceBinding binding,
    SourceEntry file,
    bool Function() sourceIsCurrent,
  ) async {
    final sources = widget.sources;
    if (sources == null || !sourceIsCurrent()) return;
    _cancelStartupRestore();
    final navigation = ++_navigation;
    _cancelReaderOpening();
    final request = _openingRequest = CancellationController();
    Future<bool> Function()? closeForSource;
    bool isCurrent() =>
        mounted &&
        navigation == _navigation &&
        !request.token.isCancelled &&
        sourceIsCurrent();
    try {
      final session = await sources.temporaryReading(
        binding,
        file,
        cancellation: request.token,
      );
      if (!mounted || !isCurrent()) return;
      await _readerLauncher().openTemporary(
        context,
        session.entry,
        load: session.load,
        openingCancellation: request,
        isCurrent: isCurrent,
        onReaderShown: () {
          if (identical(_openingRequest, request)) _openingRequest = null;
        },
        onSourceCloseAvailable: (close) {
          _closeReaderForSource = closeForSource = close;
        },
        onLoading: (loading) {
          if (mounted && identical(_openingRequest, request)) {
            setState(() => _openingTitle = loading ? file.name : null);
          }
        },
      );
    } catch (error) {
      if (isCurrent()) _showMessage(sourceMessage(error));
    } finally {
      if (identical(_openingRequest, request)) _openingRequest = null;
      if (identical(_closeReaderForSource, closeForSource)) {
        _closeReaderForSource = null;
      }
    }
  }

  Future<void> _openEntry(
    LibraryEntry entry, {
    Annotation? targetAnnotation,
    PageId? targetPageId,
    int? targetPageIndex,
    LightNovelTextAnchor? targetTextAnchor,
    ContentSearchHit? targetContent,
    bool lookupOnly = false,
    bool fromStart = false,
    bool restoreAtStartup = false,
    VoidCallback? onReaderShown,
    bool Function()? routeIsActive,
  }) async {
    if (!_canOpenSeries(entry.series.id) || routeIsActive?.call() == false) {
      return;
    }
    if (!restoreAtStartup) _cancelStartupRestore();
    final unsupported = DocumentCapabilities.all.unavailableReason(
      entry.document.format,
    );
    if (unsupported != null) {
      if (!restoreAtStartup) _showMessage(unsupported);
      return;
    }
    if (_shouldShowFileLocations(entry)) {
      if (!await _showFileLocations(entry) ||
          !mounted ||
          !_canOpenSeries(entry.series.id) ||
          routeIsActive?.call() == false) {
        return;
      }
    }
    final navigation = ++_navigation;
    _cancelReaderOpening();
    final request = _openingRequest = CancellationController();
    _readerSeries = entry.series.id;
    if (restoreAtStartup) _startupRestoreNavigation = navigation;
    Future<bool> Function()? closeForSource;
    DocumentId? catalogNewVersion;
    var readerShown = false;
    await _readerLauncher().open(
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
      targetTextAnchor: targetTextAnchor,
      targetContent: targetContent,
      lookupOnly: lookupOnly,
      fromStart: fromStart,
      onReturnHome: () {
        if (mounted) unawaited(_selectSection('主页')); // l10n-ignore
      },
      onUnavailableFile: (entry) async {
        await _showFileLocations(entry);
      },
      onOpenFailure: (context, entry, error) async {
        // Failed automatic recovery leaves the library usable. Once the
        // reader is shown, later user-initiated volume changes keep recovery.
        if (_startupRestoreNavigation == navigation) return false;
        bool isCurrent() =>
            mounted &&
            navigation == _navigation &&
            routeIsActive?.call() != false;
        final online = OnlineCatalogService.maybeOf(_catalog);
        if (online?.ownsDocument(entry.document.id) == true &&
            isCatalogContentChanged(error)) {
          if (readerShown) {
            // A failed in-reader volume switch keeps the current reader and
            // its draft alive. Do not schedule a surprise open when it closes.
            _showMessage(tr('在线文件版本已变化，旧记录已保留。请从在线书库详情确认新的阅读版本。'));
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
                  _showMessage(tr('来源没有提供原阅读格式。请在在线书库中重新选择入口。'));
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
              _showMessage(tr('已加入下载队列；可在“已下载”中启动和查看。'));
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
              title: tr('网盘会话失效'),
              message: trf('更新「{name}」的授权后可继续阅读。', {'name': source.name}),
              confirm: tr('更新授权'),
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
          _canOpenSeries(entry.series.id) &&
          routeIsActive?.call() != false &&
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
      _readerSeries = null;
    }
    if (mounted) setState(() {});
    // Finish releasing the old reader/preparation before opening the explicitly
    // confirmed version. Old note/page targets must never cross this boundary.
    if (mounted &&
        navigation == _navigation &&
        routeIsActive?.call() != false &&
        catalogNewVersion != null) {
      final next = _catalog.browseDocument(catalogNewVersion!);
      if (next != null) await _openEntry(next, routeIsActive: routeIsActive);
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
          _showMessage(tr('这份原作不在当前漫笺资料库中。已保存的摘录仍可在笔记工作区查看。'));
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
          _showMessage(tr('来源链接与当前笔记不一致，未跳转到其他页面。'));
          return;
        }
        if (entry.document.id != link.documentId && note == null) {
          _showMessage(tr('这则笔记尚未同步到本机，无法核实本机副本中的页面。'));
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
            if (!_publicSeries(seriesId)) {
              _showMessage(tr('当前漫笺资料库中找不到链接对应的作品。'));
              return;
            }
            final summary = _catalog.seriesSummaries
                .where((summary) => summary.series.id == seriesId)
                .firstOrNull;
            final series = summary?.series ?? _catalog.findSeries(seriesId);
            if (series == null) {
              _showMessage(tr('当前漫笺资料库中找不到链接对应的作品。'));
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
              _showMessage(tr('当前漫笺资料库中找不到链接指定的单本文件。'));
              return;
            }
            open = () => _openEntry(entry, fromStart: true);
        }
      }
    } on FormatException {
      _showMessage(tr('无法识别这个漫笺链接。请重新复制链接。'));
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
    _lockPrivacySection();
    final opening = open();
    _activeSource = (uri: uri, request: request, navigation: _navigation);
    try {
      await opening;
    } finally {
      if (_activeSource?.request == request) _activeSource = null;
    }
  }

  LibraryEntry? _entryForSource(DocumentId id) {
    final entry = _catalog.browseDocument(
      _catalog.resolveDocumentAlias(id) ?? id,
    );
    return entry != null && _publicEntry(entry) ? entry : null;
  }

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
      _showMessage(tr('当前书库找不到指定卷册。'));
      return;
    }
    _lockPrivacySection();
    final section = switch (workflow) {
      AgentWorkflow.home => '主页', // l10n-ignore
      AgentWorkflow.library => '所有作品', // l10n-ignore
      AgentWorkflow.wantToRead => '欲读清单', // l10n-ignore
      AgentWorkflow.downloaded => '已下载', // l10n-ignore
      AgentWorkflow.localImports => '本地导入', // l10n-ignore
      AgentWorkflow.tags => '题材标签', // l10n-ignore
      AgentWorkflow.notes => '笔记', // l10n-ignore
      AgentWorkflow.statistics => '阅读统计', // l10n-ignore
      AgentWorkflow.sources => '网盘来源', // l10n-ignore
      AgentWorkflow.search => '搜索', // l10n-ignore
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
        if (_kindleAvailable) {
          await showKindleSettings(_kindleMail, context: context);
        }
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
            LibraryBackup(
              p.dirname(directory),
              beforeCreate: _readerPreferences.flush,
            ),
            _downloadBusy,
            privacy: widget.privacy,
          );
        }
      case AgentWorkflow.localStorage:
        await _openLocalStorage()?.call();
      case AgentWorkflow.fileAssociations:
        if (_useNativeSettings ||
            defaultTargetPlatform == TargetPlatform.windows) {
          await showFileAssociations(context, phone: widget.iPhone);
        }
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
        if (await editSeries(
              context,
              _catalog,
              entry!.series,
              showPublicationStatus: entry.hasPublicationStatus,
            ) &&
            mounted) {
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
          _showMessage(tr('请先导入要上传的本机文件。'));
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
        await _selectSection('笔记'); // l10n-ignore
        await WidgetsBinding.instance.endOfFrame;
        if (mounted && _filter == '笔记') {
          // l10n-ignore
          await _notesKey.currentState?.openAgentAction(workflow.name);
        }
      default:
        return;
    }
  }

  Future<bool> _leaveForSource() async {
    bool blocked() {
      _showMessage(tr('请先完成当前操作，再打开漫笺链接。'));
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
      _showMessage(tr('无法保存书架图标，请重试。'));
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

DateTime _addedAt(SeriesSummary summary) => summary.documents
    .map((entry) => entry.document.createdAt)
    .reduce((a, b) => a.isAfter(b) ? a : b);

class _LibraryWorkspacePane extends StatelessWidget {
  const _LibraryWorkspacePane({required this.child, this.heading});

  final Widget child;
  final Widget? heading;

  @override
  Widget build(BuildContext context) => Expanded(
    child: heading == null
        ? child
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading!,
              Expanded(child: child),
            ],
          ),
  );
}

class _LibraryOpeningRow extends StatelessWidget {
  const _LibraryOpeningRow({
    required this.openingTitle,
    required this.onCancel,
    required this.children,
    required this.includeStatusBarInset,
    this.includeSideInsets = false,
  });

  final String? openingTitle;
  final VoidCallback onCancel;
  final List<Widget> children;
  final bool includeStatusBarInset;
  final bool includeSideInsets;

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
        ? SafeArea(
            bottom: false,
            left: includeSideInsets,
            right: includeSideInsets,
            child: workspace,
          )
        : workspace;
  }
}
