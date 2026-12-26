import '../features/library/series_related_links_bar.dart';
import '../features/folders/folder_settings_scope.dart';
import '../features/editorial/editorial_quick_access.dart';
import '../features/editorial/editorial_entry.dart'
    show editorialSourceSuggestions;
import '../features/sources/remote_preparation_controller.dart';
import '../features/offline/download_queue.dart';
import '../features/documents/local_document_factory.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../features/sources/sources_controller.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'dart:io';
import 'dart:async';
import 'dart:ui' show AppExitResponse;
import 'package:path/path.dart' as p;

import '../features/library/adaptive_library_navigation.dart';
import '../features/library/library_macos_chrome.dart';
import '../features/library/library_screen.dart';
import '../features/library/windows_library_window_chrome.dart';
import '../features/accounts/account_model.dart';
import '../features/accounts/account_sheet.dart';
import '../features/accounts/cloud_accounts.dart';
import '../features/manjian_cloud/cloud_account.dart';
import '../features/automation/agent_settings.dart';
import '../features/settings/app_preferences.dart';
import '../features/settings/local_storage_service.dart';
import '../features/settings/native_appearance.dart';
import '../features/reader/reader_preferences_store.dart';
import '../features/translation/translation_settings.dart';
import '../features/translation/translation_settings_scope.dart';
import '../features/reading_stats/reading_statistics_store.dart';
import '../features/reviews/personal_review_store.dart';
import '../features/search/content_search_store.dart';
import '../features/privacy/privacy_space_controller.dart';
import '../features/privacy/privacy_space_scope.dart';
import '../features/sync/reading_progress_sync.dart';
import '../features/sync/icloud_drive_sync.dart';
import '../features/sync/portable_library_archive.dart';
import '../platform/library_folder_locations.dart';
import '../features/sync/nutstore_sync.dart';
import '../features/upload/baidu_import_upload.dart';

class ComicNotesApp extends StatefulWidget {
  ComicNotesApp({
    super.key,
    required this.catalog,
    AnnotationStore? annotationStore,
    this.documentsDirectory,
    this.localStorage,
    this.selectCbzPath,
    this.importCbz,
    this.openDocument,
    this.openVolumeDocument,
    this.chapterOpener,
    this.accounts,
    this.cloudAccounts,
    this.sources,
    this.offline,
    this.downloadQueue,
    this.preparations,
    this.appPreferences,
    this.readerPreferences,
    this.readingStatistics,
    this.personalReviews,
    this.contentSearch,
    this.privacy,
    this.readingProgressSync,
    this.manjianAccount,
    this.baiduImportUpload,
    this.nutstoreSync,
    this.icloudDriveSync,
    this.libraryFolders,
    this.portableArchive,
    this.agentSettings,
    this.agentResourceLinks,
    this.buildSeriesRelatedLinks,
    this.iPhone = false,
    this.androidTablet = false,
  }) : annotationStore = annotationStore ?? MemoryAnnotationStore();

  final AccountModel? accounts;
  final CloudAccounts? cloudAccounts;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String? documentsDirectory;
  final LocalStorageService? localStorage;
  final Future<String?> Function()? selectCbzPath;
  final Future<ImportedComicDocument> Function(String, String, DocumentId)?
  importCbz;
  final Future<ComicDocument> Function(DocumentId)? openDocument;
  final Future<ComicDocument> Function(DocumentId, CancellationToken)?
  openVolumeDocument;
  final OpenDocumentUseCase? chapterOpener;
  final SourcesController? sources;
  final OfflineCoordinator? offline;
  final DownloadQueue? downloadQueue;
  final RemotePreparationController? preparations;
  final AppPreferencesStore? appPreferences;
  final ReaderPreferencesStore? readerPreferences;
  final ReadingStatisticsStore? readingStatistics;
  final PersonalReviewStore? personalReviews;
  final ContentSearchStore? contentSearch;
  final PrivacySpaceController? privacy;
  final ReadingProgressSyncController? readingProgressSync;
  final CloudAccount? manjianAccount;
  final BaiduImportUploadController? baiduImportUpload;
  final NutstoreSyncController? nutstoreSync;
  final ICloudDriveSyncController? icloudDriveSync;
  final LibraryFolderLocations? libraryFolders;
  final PortableLibraryArchive? portableArchive;
  final AgentSettings? agentSettings;
  final Stream<Uri>? agentResourceLinks;
  final SeriesRelatedLinksBuilder? buildSeriesRelatedLinks;
  final bool iPhone;
  final bool androidTablet;

  @override
  State<ComicNotesApp> createState() => _ComicNotesAppState();
}

class _ComicNotesAppState extends State<ComicNotesApp>
    with WidgetsBindingObserver {
  File? _preferenceFile(String name) => widget.documentsDirectory == null
      ? null
      : File(p.join(p.dirname(widget.documentsDirectory!), name));

  late final _appPreferences =
      widget.appPreferences ??
      AppPreferencesStore(
        file: _preferenceFile('app-preferences.json'),
        defaultLiquidGlass: widget.iPhone,
      );
  late final _readerPreferences =
      widget.readerPreferences ??
      ReaderPreferencesStore(
        file: _preferenceFile('reader-preferences.json'),
        defaultSplitWide: widget.iPhone,
      );
  late final _translationSettings = TranslationSettingsStore.forPreferencesFile(
    _readerPreferences.file,
  );
  TranslationSettingsStore _readTranslationSettings() => _translationSettings;

  final _nativeAppearance = const NativeAppearance();
  final _macLibraryWindowLayout =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS
      ? MacLibraryWindowLayout()
      : null;
  late final _windowsLibraryChrome =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
      ? WindowsLibraryWindowChrome()
      : null;
  ThemeMode? _nativeTheme;
  AppLanguage? _nativeLanguage;
  CNSkin? _nativeWindowsSkin;
  bool? _nativeLiquidGlass;
  bool _windowMaterialRequested = false;
  bool _windowMaterialActive = false;
  int _windowMaterialRevision = 0;
  bool _windowHidden = false;
  static const _privacyWindow = MethodChannel('comicnotes/privacy-window');
  bool get _usesNativePrivacyWindow =>
      widget.privacy != null &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);
  bool get _usesWindowLifecycle =>
      widget.androidTablet ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _appPreferences.addListener(_syncNativeAppearance);
    CNNativeGlass.systemAllowsGlass.addListener(_syncWindowMaterial);
    _syncNativeAppearance();
    if (_usesNativePrivacyWindow) {
      _privacyWindow.setMethodCallHandler((call) async {
        if (call.method == 'lock') widget.privacy?.lock();
      });
    }
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    if (binding.lifecycleState case final state?) {
      didChangeAppLifecycleState(state);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final hidden =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    widget.manjianAccount?.setPollingPaused(hidden);
    if (hidden) {
      unawaited(_readerPreferences.flushBestEffort());
      if (_usesWindowLifecycle) widget.privacy?.lock();
    }
    if (!_usesWindowLifecycle || state == AppLifecycleState.detached) return;
    if (_windowHidden == hidden) return;
    _windowHidden = hidden;
    widget.preparations?.setWindowHidden(hidden);
    widget.readingProgressSync?.setPollingPaused(hidden);
    widget.nutstoreSync?.setPollingPaused(hidden);
    widget.icloudDriveSync?.setPollingPaused(hidden);
    if (hidden) PaintingBinding.instance.imageCache.clear();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _readerPreferences.flushBestEffort();
    return AppExitResponse.exit;
  }

  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
  }

  @override
  void didChangeAccessibilityFeatures() => _syncWindowMaterial();

  @override
  void didChangeLocales(List<Locale>? locales) {
    final previous = AppLocale.current;
    _syncLanguage();
    if (AppLocale.current != previous && mounted) {
      setState(() {});
    }
  }

  AppLanguage _resolvedLanguage() {
    final locales = WidgetsBinding.instance.platformDispatcher.locales;
    return _appPreferences.value.language.resolve(
      locales.map((locale) => locale.toLanguageTag()),
    );
  }

  void _syncLanguage() {
    final language = _resolvedLanguage();
    AppLocale.current = language;
    if (language != _nativeLanguage) {
      _nativeLanguage = language;
      unawaited(
        _applyNativeAppearance(_nativeAppearance.setLanguage(language)),
      );
    }
  }

  void _syncWindowMaterial() {
    final requested =
        _appPreferences.value.liquidGlassBackground &&
        CNNativeGlass.supportsWindowBackground(defaultTargetPlatform) &&
        CNNativeGlass.systemAllowsGlass.value &&
        !WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .highContrast;
    if (_windowMaterialRequested == requested) return;
    _windowMaterialRequested = requested;
    if (!requested && _windowMaterialActive) {
      setState(() => _windowMaterialActive = false);
    }
    unawaited(_applyWindowMaterial(requested, ++_windowMaterialRevision));
  }

  Future<void> _applyWindowMaterial(bool requested, int revision) async {
    final bool active;
    try {
      active = await CNNativeGlass.setWindowBackgroundMaterial(requested);
    } on PlatformException catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'comicnotes appearance',
          context: ErrorDescription(
            'while updating the native window material',
          ),
        ),
      );
      return;
    }
    if (!mounted || revision != _windowMaterialRevision) return;
    final useMaterial = requested && active;
    if (_windowMaterialActive != useMaterial) {
      setState(() => _windowMaterialActive = useMaterial);
    }
  }

  void _syncNativeAppearance() {
    _syncLanguage();
    _syncWindowMaterial();
    final skin = _appPreferences.value.skin;
    if (defaultTargetPlatform == TargetPlatform.windows &&
        skin != _nativeWindowsSkin) {
      _nativeWindowsSkin = skin;
      unawaited(
        _applyNativeAppearance(_nativeAppearance.setWindowsTitlebar(skin)),
      );
    }
    final liquidGlass = _appPreferences.value.liquidGlass;
    if (_nativeLiquidGlass != liquidGlass) {
      _nativeLiquidGlass = liquidGlass;
      unawaited(
        CNNativeGlass.setEnabled(liquidGlass).catchError((
          Object error,
          StackTrace stack,
        ) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'comicnotes appearance',
              context: ErrorDescription(
                'while updating the native Liquid Glass preference',
              ),
            ),
          );
        }),
      );
    }
    final theme = _appPreferences.value.theme;
    if (theme == _nativeTheme) return;
    _nativeTheme = theme;
    unawaited(_applyNativeAppearance(_nativeAppearance.setTheme(theme)));
  }

  Future<void> _applyNativeAppearance(Future<void> update) async {
    try {
      await update;
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'comicnotes appearance',
          context: ErrorDescription('while updating the native app appearance'),
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _windowsLibraryChrome?.dispose();
    _macLibraryWindowLayout?.dispose();
    if (_usesNativePrivacyWindow) {
      _privacyWindow.setMethodCallHandler(null);
    }
    _appPreferences.removeListener(_syncNativeAppearance);
    CNNativeGlass.systemAllowsGlass.removeListener(_syncWindowMaterial);
    if (_windowMaterialRequested) {
      unawaited(_applyWindowMaterial(false, ++_windowMaterialRevision));
    }
    if (widget.appPreferences == null) _appPreferences.dispose();
    if (widget.readerPreferences == null) _readerPreferences.dispose();
    widget.agentSettings?.dispose();
    widget.manjianAccount?.dispose();
    super.dispose();
  }

  Future<ComicDocument> _open(
    DocumentId id, {
    CancellationToken? cancellation,
  }) {
    if (cancellation != null && widget.openVolumeDocument != null) {
      return widget.openVolumeDocument!(id, cancellation);
    }
    if (widget.openDocument != null) return widget.openDocument!(id);
    return _localOpener().execute(id, cancellation: cancellation);
  }

  OpenDocumentUseCase _localOpener() {
    final store = MemoryDocumentStore(
      documents: widget.catalog.entries.map((e) => e.document),
      replicas: widget.catalog.entries
          .map((e) => e.replica)
          .whereType<DocumentReplica>(),
    );
    return OpenDocumentUseCase(
      factory: const LocalDocumentFactory(),
      documents: store,
      replicas: store,
      pageMaps: widget.catalog,
      sources: SourceRegistry([const LocalStorageSource()]),
    );
  }

  void _editorialChanged() {
    if (mounted) setState(() {});
  }

  ThemeData _windowTheme(ThemeData theme) {
    if (widget.androidTablet) {
      final iconBrightness = theme.brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark;
      return theme.copyWith(
        appBarTheme: theme.appBarTheme.copyWith(
          systemOverlayStyle: SystemUiOverlayStyle(
            statusBarColor: theme.scaffoldBackgroundColor,
            statusBarIconBrightness: iconBrightness,
            systemNavigationBarColor: theme.scaffoldBackgroundColor,
            systemNavigationBarIconBrightness: iconBrightness,
          ),
        ),
      );
    }
    return _windowMaterialActive
        ? theme.copyWith(scaffoldBackgroundColor: Colors.transparent)
        : theme;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _appPreferences,
    builder: (context, _) {
      final language = _resolvedLanguage();
      AppLocale.current = language;
      return FolderSettingsScope(
        store: _readerPreferences,
        catalog: widget.catalog,
        child: MaterialApp(
          title: tr('漫笺'),
          locale: switch (language) {
            AppLanguage.ja => const Locale('ja'),
            AppLanguage.zh =>
              _appPreferences.value.language == AppLanguagePreference.zh
                  ? const Locale('zh', 'CN')
                  : null,
          },
          supportedLocales: const [
            Locale('en', 'US'),
            Locale('zh', 'CN'),
            Locale('ja'),
          ],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          debugShowCheckedModeBanner: false,
          navigatorObservers: [?_windowsLibraryChrome],
          theme: _windowTheme(
            CNTheme.light(
              skin: _appPreferences.value.skin,
              androidTablet: widget.androidTablet,
            ),
          ),
          darkTheme: _windowTheme(
            CNTheme.dark(
              skin: _appPreferences.value.skin,
              androidTablet: widget.androidTablet,
            ),
          ),
          themeMode: _appPreferences.value.theme,
          builder: (context, child) {
            final navigation = CNLiquidGlassScope(
              enabled: _appPreferences.value.liquidGlass,
              child: CNNoticeTheme(
                child: TranslationSettingsScope(
                  read: _readTranslationSettings,
                  child: EditorialAccessScope(
                    catalog: widget.catalog,
                    openDocument: _open,
                    onChanged: _editorialChanged,
                    editorialSuggestionsForSeries: (seriesId) =>
                        editorialSourceSuggestions(
                          widget.sources?.discovery?.store.metadata(
                            seriesId.value,
                          ),
                        ),
                    child: widget.privacy == null
                        ? child ?? const SizedBox.shrink()
                        : PrivacySpaceScope(
                            privacy: widget.privacy!,
                            catalog: widget.catalog,
                            child: child ?? const SizedBox.shrink(),
                          ),
                  ),
                ),
              ),
            );
            final workspace = CNWindowGlassScope(
              enabled: _windowMaterialActive,
              child: switch ((_macLibraryWindowLayout, _windowsLibraryChrome)) {
                (final layout?, _) => ValueListenableBuilder(
                  valueListenable: layout,
                  child: navigation,
                  builder: (context, state, child) => MacLibraryFullscreenScope(
                    fullscreen: state.fullscreen,
                    child: Padding(
                      padding: EdgeInsets.only(top: state.topInset),
                      child: child,
                    ),
                  ),
                ),
                (_, final chrome?) => WindowsLibraryWindowChromeScope(
                  chrome: chrome,
                  child: navigation,
                ),
                _ => navigation,
              },
            );
            final overlayStyle = widget.androidTablet
                ? Theme.of(context).appBarTheme.systemOverlayStyle
                : null;
            return overlayStyle == null
                ? workspace
                : AnnotatedRegion<SystemUiOverlayStyle>(
                    value: overlayStyle,
                    child: workspace,
                  );
          },
          home: Builder(
            builder: (context) {
              var androidPhone = false;
              if (widget.androidTablet &&
                  Theme.of(context).platform == TargetPlatform.android) {
                final size = MediaQuery.sizeOf(context);
                androidPhone = size.width < 600 && size.width < size.height;
              }
              final phone = widget.iPhone || androidPhone;
              final workspace = LibraryScreen(
                windowsLibraryChrome: _windowsLibraryChrome,
                iPhone: widget.iPhone,
                androidPhone: androidPhone,
                onAccounts: widget.accounts == null
                    ? null
                    : () => showAccountPanel(
                        context,
                        widget.accounts!,
                        cloud: widget.cloudAccounts,
                        phone: phone,
                      ),
                onSettingsAccounts: widget.accounts == null
                    ? null
                    : () => showAccountPanel(
                        context,
                        widget.accounts!,
                        cloud: widget.cloudAccounts,
                        parentSettings: true,
                        phone: phone,
                      ),
                onReconnectSource: widget.accounts == null
                    ? null
                    : (sourceId) => showAccountPanel(
                        context,
                        widget.accounts!,
                        cloud: widget.cloudAccounts,
                        reconnectSource: sourceId,
                        phone: phone,
                      ),
                catalog: widget.catalog,
                annotationStore: widget.annotationStore,
                documentsDirectory: widget.documentsDirectory,
                localStorage: widget.localStorage,
                selectCbzPath: widget.selectCbzPath,
                importCbz: widget.importCbz,
                openDocument: _open,
                openVolumeDocument: (id, token) =>
                    _open(id, cancellation: token),
                chapterOpener: widget.chapterOpener != null
                    ? () => widget.chapterOpener!
                    : widget.openDocument == null &&
                          widget.openVolumeDocument == null
                    ? _localOpener
                    : null,
                sources: widget.sources,
                offline: widget.offline,
                downloadQueue: widget.downloadQueue,
                preparations: widget.preparations,
                appPreferences: _appPreferences,
                readerPreferences: _readerPreferences,
                contentSearch: widget.contentSearch,
                privacy: widget.privacy,
                readingStatistics: widget.readingStatistics,
                personalReviews: widget.personalReviews,
                readingProgressSync: widget.readingProgressSync,
                manjianAccount: widget.manjianAccount,
                baiduImportUpload: widget.baiduImportUpload,
                nutstoreSync: widget.nutstoreSync,
                icloudDriveSync: widget.icloudDriveSync,
                libraryFolders: widget.libraryFolders,
                portableArchive: widget.portableArchive,
                agentSettings: widget.agentSettings,
                agentResourceLinks: widget.agentResourceLinks,
                buildSeriesRelatedLinks: widget.buildSeriesRelatedLinks,
              );
              return widget.iPhone
                  ? workspace
                  : AdaptiveLibraryFrame(phone: androidPhone, child: workspace);
            },
          ),
        ),
      );
    },
  );
}
