import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, listEquals, precisionErrorTolerance;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        RenderCustomPaint,
        RenderImage,
        RenderMetaData,
        ScrollCacheExtent;
import 'package:flutter/services.dart';

import 'annotation_canvas.dart';
import 'reader_controls.dart';
import 'reader_core.dart';
import 'reader_drag_turn.dart';
import 'reader_gutter.dart';
import 'reader_gutter_dialog.dart';
import 'reader_image.dart';
import 'reader_image_geometry.dart';
import 'reader_line_enhancement.dart';
import 'reader_navigator.dart';
import 'reader_opening_indicator.dart';
import 'archive_image_quality.dart';
import 'archive_read_ahead.dart';
import 'reader_page_cache.dart';
import 'reader_page_curl.dart';
import 'reader_page_rotation.dart';
import 'reader_phone_toolbar.dart';
import 'reader_page_slide.dart';
import 'reader_page_transition.dart';
import 'reader_page_viewport.dart';
import 'reader_preferences.dart';
import 'reader_preview_cache.dart';
import 'reader_share_image.dart';
import 'reader_session_exit.dart';
import 'reader_shortcut_hints.dart';
import 'reader_shortcuts.dart';
import 'reader_slider.dart';
import 'reader_super_resolution.dart';
import 'reader_toolbar.dart';
import 'reader_translation.dart';
import 'reader_wheel_paging.dart';
import 'reader_zoom.dart';
import 'translation_overlay.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Owns fullscreen for a reading route, including its in-place volume changes.
class ReaderFullscreenSession {
  static const _channel = MethodChannel('comicnotes/reader-window');
  static const _presentation = MethodChannel('comicnotes/reader-presentation');
  static int _nextOwner = 0;
  static ReaderFullscreenSession? _observer;

  int? _presentationOwner;

  bool _controlsHidden = false;
  bool _ownsFullscreen = false;
  bool _opening = false;
  bool _closed = false;
  int _intent = 0;

  void _observeWindow() {
    if (identical(_observer, this)) return;
    _observer = this;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'fullscreenChanged' && call.arguments == false) {
        _ownsFullscreen = false;
        _intent++;
      }
    });
  }

  Future<void> _exit() async {
    _intent++;
    _ownsFullscreen = false;
    await _channel.invokeMethod<bool>('exitFullscreen');
  }

  /// Keep the window in reader mode across chapter and volume changes.
  void beginReading() {
    if (_closed ||
        _presentationOwner != null ||
        defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    final owner = _presentationOwner = ++_nextOwner;
    unawaited(_setPresentation(owner, true));
  }

  static Future<void> _setPresentation(int owner, bool active) async {
    try {
      await _presentation.invokeMethod<void>('setActive', {
        'owner': owner,
        'active': active,
      });
    } on MissingPluginException {
      // Other embedders manage their own window.
    } on PlatformException catch (error) {
      debugPrint('Unable to update macOS reader presentation: ${error.code}');
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (identical(_observer, this)) {
      _observer = null;
      _channel.setMethodCallHandler(null);
    }
    final owner = _presentationOwner;
    final restored = owner == null ? null : _setPresentation(owner, false);
    if (_ownsFullscreen) unawaited(_exit().catchError((Object _) {}));
    await restored;
  }
}

typedef ReaderAnnotationDestination = ({int page, Annotation annotation});
typedef _PageDecode = ({
  int page,
  Uint8List bytes,
  ReaderViewportDecode target,
  ReaderPageCrop? crop,
  int flex,
});
typedef _NavigatorChapters = ({
  List<ComicChapter> entries,
  String? status,
  bool canRetry,
});

/// The host can warm the opening spread using the same pixel budget as
/// the mounted reader. Continuous scrolling always displays a single page.
int archiveScreenWidth(
  double logicalWidth,
  double devicePixelRatio, {
  required bool doublePage,
}) => logicalWidth * devicePixelRatio <= (doublePage ? 1600 : 800) ? 800 : 1024;

enum _ArchiveQuality {
  automatic,
  economy,
  high,
  original;

  static _ArchiveQuality fromWidth(int? width) => switch (width) {
    800 => economy,
    1024 => high,
    0 => original,
    _ => automatic,
  };

  String get label => switch (this) {
    automatic => tr('自动'),
    economy => tr('节省流量'),
    high => tr('高清'),
    original => tr('原图'),
  };
}

class ComicReaderScreen extends StatefulWidget {
  const ComicReaderScreen({
    super.key,
    required this.document,
    this.initialPage = 0,
    this.conserveNetwork = false,
    this.prefetchRemotePages = false,
    this.initialScreenWidth,
    this.preparedScreenWidth,
    this.takeInitialPages,
    this.initialSplitHalfFromLeft,
    this.sourceAnnotation,
    this.lookupOnly = false,
    this.onContinueReading,
    this.onLookupPageChanged,
    this.title,
    this.subtitle,
    this.onPageChanged,
    this.onPageFrameReady,
    this.showOpeningIndicator = false,
    this.onCancelOpening,
    this.openPageClock,
    this.onProgressChanged,
    this.onReadingPositionChanged,
    this.annotations = const [],
    this.navigatorAnnotations,
    this.onNavigateToAnnotation,
    this.onRevealAnnotation,
    this.chapterProvider,
    this.onEditDocument,
    this.onMarkChapter,
    this.onDownloadChapter,
    this.onTranslate,
    this.onRegionCreated,
    this.createAnnotation,
    this.createPointAnnotation,
    this.createSpreadAnnotation,
    this.onSpreadImageCaptured,
    this.onSaveAnnotation,
    this.onQuickAnnotationSaved,
    this.annotationEditorBuilder,
    this.confirmDiscardAnnotation,
    this.preferences = const ReaderPreferences(),
    this.controlsAutoHideSeconds = 3,
    this.keyboardShortcuts = const {},
    this.onPreferencesChanged,
    this.onAnnotationDisplayChanged,
    this.onSetDefaults,
    this.onResetPreferences,
    this.pageRotations = const {},
    this.onPageRotationChanged,
    this.gutterMarks = const {},
    this.onGutterMarkChanged,
    this.onPreviousVolume,
    this.onNextVolume,
    this.onChooseVolume,
    this.previousVolumeTitle,
    this.nextVolumeTitle,
    this.nextVolumeWarning,
    this.showVolumeEnd = false,
    this.continueOnEndTurn = false,
    this.onAutomaticEndTurn,
    this.continueOnEndTurnPreference,
    this.volumeLoadingLabel,
    this.onCancelVolume,
    this.onReturnFromVolumeEnd,
    this.onReturnHome,
    this.onReadingPausedChanged,
    this.fullscreenSession,
  }) : assert(
         initialSplitHalfFromLeft == null ||
             initialSplitHalfFromLeft == 0 ||
             initialSplitHalfFromLeft == 1,
       );

  final ReaderPreferences preferences;

  /// Inactivity before controls revealed by tapping the page are hidden.
  final int controlsAutoHideSeconds;

  /// Keys absent from the map use reader defaults. A null binding disables an action.
  final Map<ReaderShortcut, SingleActivator?> keyboardShortcuts;
  final ValueChanged<ReaderPreferences>? onPreferencesChanged, onSetDefaults;
  final ValueChanged<ReaderAnnotationDisplay>? onAnnotationDisplayChanged;
  final ReaderPreferences Function()? onResetPreferences;
  final Map<PageId, ReaderPageRotation> pageRotations;
  final void Function(PageId page, ReaderPageRotation? rotation)?
  onPageRotationChanged;
  final Map<String, ReaderGutterBounds> gutterMarks;
  final void Function(String spread, ReaderGutterBounds? bounds)?
  onGutterMarkChanged;
  final VoidCallback? onPreviousVolume, onNextVolume, onChooseVolume;
  final String? previousVolumeTitle, nextVolumeTitle, nextVolumeWarning;
  final bool showVolumeEnd;

  /// An extra forward turn past the last page can open the next reading item.
  final bool continueOnEndTurn;

  /// Returns false when the candidate is no longer safe to open automatically.
  final bool Function()? onAutomaticEndTurn;
  final ({bool Function() read, ValueChanged<bool> write})?
  continueOnEndTurnPreference;
  final String? volumeLoadingLabel;
  final VoidCallback? onCancelVolume, onReturnFromVolumeEnd;
  final VoidCallback? onReturnHome;

  VoidCallback? get _returnAction => onReturnHome ?? onReturnFromVolumeEnd;

  /// Pauses active reading while an embedded editor or native panel is used.
  /// Modal Flutter routes and application lifecycle are observed by the host.
  final ValueChanged<bool>? onReadingPausedChanged;
  final ReaderFullscreenSession? fullscreenSession;
  final ComicDocument document;
  final bool conserveNetwork;

  /// Permit metered OPDS archives to overlap neighboring transfers. Keep
  /// the normal reader controls and reserve capacity for foreground reads.
  final bool prefetchRemotePages;

  /// This volume only. Null uses the display, 0 selects original images.
  /// Explicit rendition widths are 800 and 1024 physical pixels.
  final int? initialScreenWidth;

  /// Width of [takeInitialPages] (0 for original, null for the current
  /// width). A rotation during handoff can invalidate a prepared spread.
  final int? preparedScreenWidth;

  /// Optional one-time handoff from the host's prepared opening spread.
  /// The page cache assumes ownership instead of retaining a second copy.
  final Map<int, Uint8List> Function()? takeInitialPages;

  /// Show opening feedback until the initial viewport renders or fails.
  final bool showOpeningIndicator;
  final VoidCallback? onCancelOpening;
  final String? title;
  final String? subtitle;
  final int initialPage;

  /// The displayed half of [initialPage] to resume when it is split.
  /// Zero is the physical left half and one is the physical right half.
  final int? initialSplitHalfFromLeft;
  final Annotation? sourceAnnotation;
  final bool lookupOnly;
  final ValueChanged<int>? onContinueReading;

  /// Reports a page change during lookup without recording reading progress.
  final VoidCallback? onLookupPageChanged;
  final ValueChanged<int>? onPageChanged;

  /// Observes the completed Flutter frame for the active, decoded page.
  /// This excludes lookahead and does not measure raster presentation.
  final ValueChanged<({int? fromPage, int page, Duration elapsed})>?
  onPageFrameReady;

  /// A running clock from before the reader was built, if measuring opening.
  final Stopwatch? openPageClock;

  /// Reports the current anchor and whether its group contains the last page
  /// once the entire visible group has a decoded frame, including on open.
  final void Function(int pageIndex, bool completed)? onProgressChanged;

  /// Reports a committed reading position, including turns within a split page.
  /// The half is physical left (0), physical right (1), or null for an unsplit
  /// page. A split-capable page is reported once its geometry is known.
  /// Completion follows [onProgressChanged] at the source-page level.
  final void Function(int pageIndex, bool completed, int? splitHalfFromLeft)?
  onReadingPositionChanged;
  final List<Annotation> annotations;

  /// Reads current bookmarks and notes across the series when navigation opens.
  final List<ReaderNavigatorAnnotation> Function()? navigatorAnnotations;

  /// Returns a page in this document, or null after handling a volume switch.
  final Future<int?> Function(Annotation)? onNavigateToAnnotation;

  /// Returns a verified local annotation, or null after handling a volume switch.
  final Future<ReaderAnnotationDestination?> Function(Annotation)?
  onRevealAnnotation;
  final List<ComicChapter> Function()? chapterProvider;
  final Future<int?> Function(int pageIndex, int quarterTurns)? onEditDocument;
  final Future<bool> Function(int pageIndex)? onMarkChapter;
  final VoidCallback? onDownloadChapter;

  /// Optional, on-demand translation UI. No translation work happens unless
  /// the user chooses an operation under Reading → Japanese reading aid.
  final Future<void> Function(ReaderTranslationRequest request)? onTranslate;
  final Future<Annotation?> Function(
    int pageIndex,
    PageId pageId,
    NormalizedRect region,
  )?
  onRegionCreated;

  /// The draft is created once at selection time and keeps its source anchor
  /// while the reader moves to another page.
  final Annotation Function(
    int pageIndex,
    PageId pageId,
    NormalizedRect? region,
    AnnotationKind kind,
  )?
  createAnnotation;

  /// Saves a point in the original page's coordinate space with a full-page
  /// note attachment.
  final Annotation Function(
    int pageIndex,
    PageId pageId,
    NormalizedPoint point,
  )?
  createPointAnnotation;

  /// Spread notes use an ordinary note anchor plus the two visual page crops.
  final Annotation Function(
    int pageIndex,
    PageId pageId,
    NormalizedRect? region,
    AnnotationKind kind,
    AnnotationSpreadCapture spread,
  )?
  createSpreadAnnotation;

  /// Gives the host the composed PNG before the draft opens. A null payload
  /// releases it after the draft is saved, discarded, or the reader closes.
  final void Function(AnnotationId noteId, Uint8List? png)?
  onSpreadImageCaptured;
  final Future<void> Function(Annotation)? onSaveAnnotation;

  /// Presents an optional non-modal naming prompt after a quick capture has
  /// been persisted. The update callback refreshes saved navigation data only;
  /// it never clears a newer annotation draft or captures the image again.
  final void Function(
    Annotation note,
    ValueChanged<Annotation> onRenamed,
    VoidCallback returnFocus,
  )?
  onQuickAnnotationSaved;
  final Widget Function(
    BuildContext context,
    Annotation draft,
    VoidCallback onCancel,
    ValueChanged<Annotation> onSaved,
  )?
  annotationEditorBuilder;
  final Future<bool> Function()? confirmDiscardAnnotation;

  @override
  State<ComicReaderScreen> createState() => _ComicReaderScreenState();
}

class _ComicReaderScreenState extends State<ComicReaderScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late int _page = widget.initialPage.clamp(0, widget.document.pageCount - 1);
  ({int? fromPage, int page, Stopwatch clock})? _pageTiming;
  final _readerImages = ReaderImageScope();
  ({int page, Uint8List bytes, ResizeImage provider})? _pageDetail;
  Timer? _pageDetailTimer;
  int _pageDetailGeneration = 0;
  bool _decodingPageDetail = false;
  bool _pageDetailRefreshPending = false;
  Timer? _nextDecodeTimer;
  final _warmedPages = <_PageDecode>[];
  bool _decodingNextStep = false;
  int _nextDecodeGeneration = 0;
  bool get _overlapAdjacentPage =>
      widget.conserveNetwork || widget.prefetchRemotePages;
  bool get _hasScreenImages =>
      widget.prefetchRemotePages && widget.document.screenSource != null;
  late _ArchiveQuality _quality = _ArchiveQuality.fromWidth(
    widget.initialScreenWidth,
  );
  int? _screenWidth;
  ArchiveImageQuality? _imageQuality;
  bool _cachesReady = false;
  late ReaderPageCache _pageCache;
  late ReaderPreviewCache _previewCache;

  int? _displayWidth() {
    if (!_hasScreenImages) return null;
    return switch (_quality) {
      _ArchiveQuality.automatic => archiveScreenWidth(
        MediaQuery.sizeOf(context).width,
        MediaQuery.devicePixelRatioOf(context),
        doublePage: _usesSpreads,
      ),
      _ArchiveQuality.economy => 800,
      _ArchiveQuality.high => 1024,
      _ArchiveQuality.original => null,
    };
  }

  // The same volume ID can reopen under a new session. Both the bytes
  // and the callbacks that load more pages belong to one document instance.
  bool _syncScreenImages({bool documentChanged = false}) {
    final width = _displayWidth();
    final automatic = _quality == _ArchiveQuality.automatic;
    if (_cachesReady &&
        !documentChanged &&
        _screenWidth == width &&
        (_imageQuality?.keepForMode(automatic: automatic) ?? true)) {
      return false;
    }
    final opening = !_cachesReady || documentChanged;
    final nextQuality = width == null
        ? null
        : ArchiveImageQuality(widget.document, width, automatic: automatic);
    final target = nextQuality?.currentWidth ?? 0;
    // Reuse the visible page only if its actual rendition matches the new
    // choice. Automatic mode can hold all three sizes at the same time.
    final retained = <int, Uint8List>{};
    if (!opening && _hasScreenImages) {
      for (final page in _pagesFor(_page)) {
        final bytes = _pageCache.cachedPage(page);
        if (bytes == null) continue;
        final previous = _imageQuality;
        final actual = previous == null ? 0 : previous.widthOf(bytes);
        if (actual == (nextQuality?.widthFor(page) ?? 0)) {
          retained[page] = bytes;
          nextQuality?.prepared([bytes], actual);
        }
      }
    }
    if (_cachesReady) {
      if (!documentChanged) _preservePosition();
      _stopPageTurn(resumeReadAhead: false, settlePosition: !documentChanged);
      if (documentChanged) _resetDocumentViewport();
      _clearPageDetail();
      _clearNextDecodes();
      _superResolution.setTargets(const []);
      _openingPainted.clear();
      _scrubPage = null;
      _previewCache.dispose();
      _pageCache.dispose();
      _readerImages.clear();
    }
    final initial = opening ? widget.takeInitialPages?.call() : retained;
    final prepared = opening ? widget.preparedScreenWidth : target;
    _screenWidth = width;
    _imageQuality = nextQuality;
    // Preparing a page can change the speed estimate. In auto mode honor
    // that completed transfer and adjust only subsequent cache misses.
    final compatible =
        prepared == null ||
        prepared == target ||
        (automatic &&
            width != null &&
            (prepared == 0 || prepared == 800 || prepared == width));
    final ready = initial != null && compatible
        ? initial
        : const <int, Uint8List>{};
    if (opening) nextQuality?.prepared(ready.values, prepared);
    _pageCache = _createPageCache(nextQuality, ready);
    _previewCache = ReaderPreviewCache(pages: _pageCache);
    _cachesReady = true;
    _updateReadAheadPause();
    _pageCache.focus(_pagesFor(_page));
    return true;
  }

  void _resetDocumentViewport() {
    _forgetAnchor();
    _transform.value = Matrix4.identity();
    _page = widget.initialPage.clamp(0, widget.document.pageCount - 1);
    _continuousOrigin = _page;
    _continuousLastImageReady = false;
    _pendingReadingPosition = null;
    _sourceAspectRatios.clear();
    _pendingSpreadAspectRatios.clear();
    _scanningGutter = null;
    _detectedGutters.clear();
    _pageRotations
      ..clear()
      ..addAll(widget.pageRotations);
    _gutterMarks
      ..clear()
      ..addAll(widget.gutterMarks);
    _standalonePages = _initialStandalonePages();
    _spreadLayout = null;
    _splitHalf = 0;
    _startOpeningPage();
    _replacePageController();
    _reportReadingPosition(_page, reportProgress: true);
  }

  ReaderPageCache _createPageCache(
    ArchiveImageQuality? quality,
    Map<int, Uint8List> initial,
  ) {
    final document = widget.document;
    final policy = switch (document) {
      final RemoteReadThroughput source when widget.prefetchRemotePages =>
        ArchiveReadAhead(
          pageBytes: (page) => document.pageAt(page).size,
          bytesPerSecond: () => source.recentBytesPerSecond,
          renditionBytes: quality?.estimatedRenditionBytes,
        ),
      _ => null,
    };
    late final ReaderPageCache cache;
    cache = ReaderPageCache(
      initialPages: initial,
      readPage: quality?.read ?? document.readPage,
      readPageCancellable: quality == null
          ? document.cancellablePageRead
          : (page, token) => quality.read(
              page,
              adjacentPage: cache.adjacentHint(page),
              cancellation: token,
            ),
      pageCount: document.pageCount,
      archiveReadAhead: policy,
      ahead: policy != null ? 6 : (_overlapAdjacentPage ? 4 : 6),
      behind: policy != null ? 0 : (_overlapAdjacentPage ? 1 : 2),
      maxConcurrentReads: widget.conserveNetwork ? 2 : 3,
      overlapAdjacentPage: _overlapAdjacentPage,
      overlapDelay: widget.prefetchRemotePages
          ? const Duration(milliseconds: 1500)
          : Duration.zero,
      // Bound the combined image sizes: two medium entries can otherwise
      // compete on a shared slow connection as much as one large entry.
      canOverlapPages: widget.prefetchRemotePages
          ? (visible, neighbor) =>
                document.pageAt(visible).size + document.pageAt(neighbor).size <
                1024 * 1024
          : null,
      onEvicted: _readerImages.evict,
      onCached: _scheduleNextDecode,
    );
    return cache;
  }

  @override
  void initState() {
    super.initState();
    _updateVolumeNotice();
    CNModalActivity.active.addListener(_modalActivityChanged);
    if (_isNativeMacOS) {
      CNNativeGlass.systemAllowsGlass.addListener(_readerGlassPolicyChanged);
    }
    _pageReveal = AnimationController(
      vsync: this,
      value: 1,
      duration: const Duration(milliseconds: 150),
    )..addStatusListener(_pageRevealStatusChanged);
    _returnHomePull = AnimationController.unbounded(vsync: this);
    _transform.addListener(_onZoomChanged);
    WidgetsBinding.instance.addObserver(this);
    _applyPreferences(widget.preferences);
    _startOpeningPage();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _applicationActive =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (_isNativeMacOS) {
      _trackpadSubscription = _trackpadEvents.stream.listen(
        _handleNativeTrackpadGesture,
      );
      _superResolution.addListener(_superResolutionChanged);
      unawaited(_superResolution.initialize());
    }
    _reportReadingPosition(_page, reportProgress: true);
  }

  void _startOpeningPage() {
    _openingPagePending = widget.showOpeningIndicator;
    if (widget.initialSplitHalfFromLeft case final halfFromLeft?
        when _usesSplitWidePages && widget.sourceAnnotation == null) {
      _splitHalf = _firstSplitHalfIsLeft ? halfFromLeft : 1 - halfFromLeft;
    }
    _currentPageIsSplit = _isSplitPage(_page);
    _pageTiming = widget.onPageFrameReady == null
        ? null
        : (
            fromPage: null,
            page: _page,
            clock: widget.openPageClock ?? (Stopwatch()..start()),
          );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Wait for the initial MediaQuery before requesting even the cover.
    _syncScreenImages();
    if (_reducePageMotion &&
        (_animatedPosition != null ||
            _pageTurnFrame != null ||
            _turnReady.waiting ||
            _pageReveal.isAnimating)) {
      _stopPageTurn();
    }
    _controls.scheduleHide();
  }

  @override
  void didChangeAccessibilityFeatures() {
    if (!mounted) return;
    setState(() {
      if (_reducePageMotion) _stopPageTurn();
    });
  }

  @override
  void didUpdateWidget(covariant ComicReaderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final documentChanged = !identical(oldWidget.document, widget.document);
    if (documentChanged) {
      // A new file handle can have the same book and page IDs. Do not let
      // the previous lookup, notes or layout govern its first frame.
      _flushBrightnessSave(oldWidget);
      _applyPreferences(widget.preferences);
      _lookupOnly = widget.lookupOnly;
      _annotations
        ..clear()
        ..addAll(widget.annotations);
      _sourceHighlightTimer?.cancel();
      _sourceHighlightTimer = null;
      _sourceRevealGeneration++;
      _revealingSource = false;
      _sourceHighlightStarted = false;
      _sourceHighlightVisible = true;
      _sourceHighlightIsTranslation = false;
      _highlightedSource = widget.sourceAnnotation;
      _highlightedSourcePage = widget.sourceAnnotation?.pageId;
      if (_draft case final draft? when draft.spread != null) {
        oldWidget.onSpreadImageCaptured?.call(draft.id, null);
      }
      _draft = null;
      _savingCapture = false;
      _annotationMode = false;
    }
    if (documentChanged ||
        widget.initialScreenWidth != oldWidget.initialScreenWidth) {
      _quality = _ArchiveQuality.fromWidth(widget.initialScreenWidth);
    }
    _syncScreenImages(documentChanged: documentChanged);
    if (documentChanged) {
      // The reader owns every handed-off document. Release the old source
      // after detaching its cache, without marking the new session as leaving.
      _observeDocumentClose(Future<void>.sync(oldWidget.document.close));
    }
    if (documentChanged ||
        (oldWidget.onTranslate != null && widget.onTranslate == null)) {
      _translationGeneration++;
      _lastTranslation = null;
      _translationEnabled = false;
      if (_translationSelection || _translationPickPage) {
        _annotationMode = false;
      }
      _translationSelection = false;
      _translationPickPage = false;
      _translationOverlays.clear();
      _collapsedTranslationBubbles.clear();
      _clearTranslationHighlight();
    }
    if (oldWidget._returnAction != null && widget._returnAction == null) {
      _cancelReturnHomeGesture(immediately: true);
    }
    if (_controls.temporary &&
        oldWidget.controlsAutoHideSeconds != widget.controlsAutoHideSeconds) {
      _controls.cancelHide();
    }
    if ((oldWidget.volumeLoadingLabel != null) != _volumeBusy) {
      _updateVolumeNotice();
      if (_volumeBusy) {
        _clearNextDecodes();
        _stopPageTurn();
      }
      _updateReadAheadPause();
      if (_volumeBusy) _focusNode.requestFocus();
    }
  }

  @override
  void didHaveMemoryPressure() {
    if (!mounted) return;
    _pageCache.trimMemory();
    _previewCache.clear();
    _superResolution.setEnabled(false);
    setState(() {
      _pageTurnMemoryPressure = Stopwatch()..start();
      _clearNextDecodes();
      _clearPageDetail();
      _stopPageTurn();
    });
    _readerImages.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _applicationActive = state == AppLifecycleState.resumed;
    if (!_applicationActive) {
      _superResolution.setTargets(const []);
      _clearNextDecodes();
      _clearPageDetail();
      _pointersDown.clear();
      _claimedOverlayPointers.clear();
      _clearPageTap();
      _controls.resetPointers();
      _lastMousePageTapAt = null;
      _lastMousePageTapPosition = null;
      _cancelTrackpadPaging();
      _cancelReturnHomeGesture(immediately: true);
    }
    if (!_applicationActive && mounted) setState(_stopPageTurn);
    if (_applicationActive) _refreshSuperResolution();
    _controls.scheduleHide();
    _updateReadAheadPause();
  }

  void _updateReadAheadPause() => _pageCache.setReadAheadPaused(
    _leavingReader ||
        _volumeBusy ||
        !_applicationActive ||
        // Network latency can overlap the outgoing page's animation. The
        // cache still waits for visible bytes before filling its normal queue.
        (_pageTurnFrame != null && !widget.prefetchRemotePages),
  );

  late PageController _pageController = PageController(
    initialPage: _positionForPage(_page),
  );
  late final AnimationController _pageReveal;
  late final _pageRevealProgress = _pageReveal.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );
  final _turnReady = ReaderTurnReadiness();
  int _turnGeneration = 0;
  int? _animatedPosition;
  final _pageTurnViewportKey = GlobalKey();
  ReaderCurlFrame? _pageTurnFrame;
  Rect _pageTurnBounds = Rect.zero;
  Stopwatch? _pageTurnMemoryPressure;
  bool _pageTurnReverse = false;
  bool _slidingPageTurn = false;
  bool _interactivePageTurn = false;
  // While interacting, null means the finger still owns the preview.
  // Freeze the release decision and its destination before easing starts.
  ({bool commit, bool forward, ({int page, int half})? destination})?
  _interactiveTurnCompletion;
  bool get _interactivePageTurnCompleting => _interactiveTurnCompletion != null;
  bool _rawPageTurnActive = false;
  int _interactiveTurnGeneration = 0;
  bool? _interactiveTurnForward;
  double _interactiveTurnDistance = 0;
  bool _applicationActive = true;
  double _endOverscroll = 0;
  bool _dragStartedAtEnd = false;
  bool _showingVolumeEnd = false;
  int? _pageTapPointer;
  Offset? _pageTapStart;
  int? _rawPageTurnPointer;
  Offset? _rawPageTurnStart;
  VelocityTracker? _rawPageTurnVelocity;
  int? _interactivePreviewPage, _interactivePreviewHalf;
  Duration? _pageTapStartedAt;
  Duration? _lastMousePageTapAt;
  Offset? _lastMousePageTapPosition;
  bool _pageTapMoved = false;
  int _nativePanelDepth = 0;
  bool? _reportedReadingPaused;
  bool _readingPauseScheduled = false;
  final _continuousController = ScrollController(keepScrollOffset: false);
  late final List<Annotation> _annotations = [...widget.annotations];
  bool _annotationMode = false;
  // A reader-local convenience state, independent of selection and work.
  // Merely enabling the aid never reads a page or pauses normal reading.
  bool _translationEnabled = false;
  bool _translationSelection = false;
  bool _translationPickPage = false;
  bool _translationOpen = false;
  int _translationGeneration = 0;
  ReaderTranslationOverlayMode _translationOverlayMode =
      ReaderTranslationOverlayMode.translationOnly;
  ReaderTranslationOverlayMode _lastVisibleTranslationOverlayMode =
      ReaderTranslationOverlayMode.translationOnly;
  ReaderTranslationBubbleBadgeMode _translationBubbleBadgeMode =
      ReaderTranslationBubbleBadgeMode.onHover;
  final Map<PageId, List<ReaderTranslationOverlayEntry>> _translationOverlays =
      {};
  final Map<PageId, Set<String>> _collapsedTranslationBubbles = {};
  ({
    ComicDocument document,
    PageId pageId,
    int page,
    int quarterTurns,
    NormalizedRect? region,
  })?
  _lastTranslation;
  _ReaderCapture _selectionCapture = _ReaderCapture.region;
  bool get _pointCapture =>
      _translationPickPage ||
      (!_translationSelection && _selectionCapture == _ReaderCapture.point);
  Annotation? _draft;
  bool _savingCapture = false;
  bool _allowClose = false;
  final _exit = ReaderSessionExit();
  bool get _leavingReader => _exit.leaving;
  bool _continuousLastImageReady = false;
  // Block repeated turns immediately. Avoid flashing a loading chip over
  // the current page when the next online chapter is already warm.
  Timer? _volumeNoticeDelay;
  void _updateVolumeNotice() {
    _volumeNoticeDelay?.cancel();
    _volumeNoticeDelay = null;
    if (_volumeBusy && widget.conserveNetwork) {
      _volumeNoticeDelay = Timer(const Duration(milliseconds: 150), () {
        setState(() => _volumeNoticeDelay = null);
      });
    }
  }

  bool get _volumeBusy => widget.volumeLoadingLabel != null;
  bool get _canChangeVolume =>
      !_volumeBusy && !_savingCapture && !_translationOpen;
  bool get _canCapture => _canChangeVolume && _draft == null;
  // Preserve the finger-down corner even if the first touch movement crosses
  // the drag threshold in a single frame.
  DragStartBehavior get _annotationDragStart => CNTheme.usesTouchLayout(context)
      ? DragStartBehavior.down
      : DragStartBehavior.start;
  bool get _supportsSpreadCapture =>
      widget.createSpreadAnnotation != null &&
      widget.onSpreadImageCaptured != null;
  bool get _showsSpreadCapture =>
      _supportsSpreadCapture && _pagesFor(_page).length == 2;
  String get _captureHint {
    if (_translationPickPage) {
      return tr('点按要翻译的那一页 · 识别原始整页');
    }
    if (_translationSelection) {
      return tr('拖动框选日文 · 选区限于起始页 · 按 Esc 取消');
    }
    if (_pointCapture) return tr('点按画面选择批注位置 · 按 Esc 取消');
    final target = _showsSpreadCapture ? tr('框选单页或跨两页的画面') : tr('框选画面');
    return _selectionCapture == _ReaderCapture.quick
        ? trf('拖动{target}后直接收藏 · 按 Esc 取消选区', {'target': target})
        : trf('拖动{target}，在侧栏记录笔记 · 按 Esc 取消选区', {'target': target});
  }

  bool get _hasVolumeEnd =>
      widget.showVolumeEnd ||
      widget.onNextVolume != null ||
      widget.onReturnHome != null;
  late bool _lookupOnly = widget.lookupOnly;
  late Annotation? _highlightedSource = widget.sourceAnnotation;
  late PageId? _highlightedSourcePage = widget.sourceAnnotation?.pageId;
  bool _sourceHighlightIsTranslation = false;
  bool _sourceHighlightVisible = true;
  bool _sourceHighlightStarted = false;
  int _sourceRevealGeneration = 0;
  bool _revealingSource = false;
  Timer? _sourceHighlightTimer;
  final _sourceRegionKey = GlobalKey();
  final _sourceCenterKey = GlobalKey();
  late int _continuousOrigin = widget.initialPage.clamp(
    0,
    widget.document.pageCount - 1,
  );
  bool get _sourceCentered =>
      widget.sourceAnnotation != null || widget.lookupOnly;

  ({int page, bool reportProgress})? _pendingReadingPosition;

  void _reportReadingPosition(int page, {bool reportProgress = false}) {
    if ((widget.onReadingPositionChanged == null &&
            widget.onProgressChanged == null) ||
        _lookupOnly ||
        _leavingReader) {
      return;
    }
    _pendingReadingPosition = (
      page: page,
      reportProgress:
          reportProgress || (_pendingReadingPosition?.reportProgress ?? false),
    );
    // Scrolling or a half-page turn can reuse an already mounted image.
    // A fresh decode also checks the pending request after its own frame.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _publishPendingReadingPosition(),
    );
  }

  void _publishPendingReadingPosition() {
    final pending = _pendingReadingPosition;
    if (!mounted ||
        pending == null ||
        pending.page != _page ||
        _interactivePageTurn ||
        _lookupOnly ||
        _leavingReader) {
      return;
    }
    // Lookahead and late callbacks cannot stand in for the actual viewport.
    // Wait for both pages and their geometry: a newly detected wide page can
    // change a spread into a standalone page that no longer includes the end.
    final visible = _pagesFor(_page);
    if (visible.any((page) => _geometryFor(page) == null) ||
        ((_usesSplitWidePages || _usesSpreads) &&
            !visible.every(_sourceAspectRatios.containsKey))) {
      return;
    }
    _pendingReadingPosition = null;
    final completed = visible.contains(widget.document.pageCount - 1);
    if (pending.reportProgress)
      widget.onProgressChanged?.call(_page, completed);
    widget.onReadingPositionChanged?.call(
      _page,
      completed,
      _currentPageIsSplit ? _splitHalfFromLeft(_splitHalf) : null,
    );
  }

  void _continueReading() {
    setState(() => _lookupOnly = false);
    if (widget.onContinueReading case final callback?) {
      callback(_page);
    } else {
      widget.onPageChanged?.call(_page);
    }
    _reportReadingPosition(_page, reportProgress: true);
    _focusNode.requestFocus();
  }

  void _reportPage(int page) {
    if (_canCancelOpening || _leavingReader) return;
    if (_lookupOnly) {
      widget.onLookupPageChanged?.call();
      return;
    }
    widget.onPageChanged?.call(page);
    _reportReadingPosition(page, reportProgress: true);
  }

  Future<void> _capture(
    int pageIndex,
    NormalizedRect? region, {
    AnnotationKind kind = AnnotationKind.region,
  }) async {
    if (_translationSelection) {
      if (region != null) await _translatePage(pageIndex, region);
      return;
    }
    if (!_canCapture) return;
    final create = widget.createAnnotation;
    if (create == null) {
      if (region == null) return;
      final document = widget.document;
      final note = await widget.onRegionCreated?.call(
        pageIndex,
        _pageIdAt(pageIndex),
        region,
      );
      if (mounted && identical(document, widget.document)) {
        setState(() {
          if (note != null) _annotations.add(note);
          _annotationMode = false;
        });
      }
      return;
    }
    await _presentCapture(
      create(pageIndex, _pageIdAt(pageIndex), region, kind),
    );
  }

  Future<void> _presentCapture(Annotation draft) async {
    final kind = draft.kind;
    final saveImmediately =
        (kind == AnnotationKind.region &&
            _selectionCapture == _ReaderCapture.quick) ||
        kind == AnnotationKind.bookmark;
    if (!saveImmediately) _preservePosition();
    setState(() {
      _draft = draft;
      _annotationMode = false;
      _savingCapture = saveImmediately;
    });
    if (!saveImmediately) return;
    final document = widget.document;
    bool isCurrent() => mounted && identical(document, widget.document);
    try {
      await widget.onSaveAnnotation!(draft);
    } catch (_) {
      if (!isCurrent()) return;
      setState(() => _savingCapture = false);
      cnShowNotice(
        context,
        CNNotice(title: tr('未能保存，已保留选区。请在侧栏重试。'), kind: CNNoticeKind.error),
      );
      return;
    }
    if (!isCurrent()) return;
    _savedAnnotation(draft);
    final showNamingPrompt = widget.onQuickAnnotationSaved;
    if (showNamingPrompt != null) {
      showNamingPrompt(
        draft,
        (saved) {
          if (!isCurrent() ||
              saved.id != draft.id ||
              saved.documentId != draft.documentId) {
            return;
          }
          setState(() {
            _annotations.removeWhere((note) => note.id == saved.id);
            _annotations.add(saved);
          });
        },
        () {
          if (isCurrent()) _focusNode.requestFocus();
        },
      );
      return;
    }
    cnShowNotice(
      context,
      CNNotice(
        title: kind == AnnotationKind.bookmark ? tr('已添加页面书签') : tr('已收藏画面'),
        kind: CNNoticeKind.success,
      ),
      fallbackDuration: const Duration(seconds: 2),
    );
  }

  void _capturePoint(int page, Offset position) {
    final create = widget.createPointAnnotation;
    if (create == null || !_canCapture || !_annotationMode || !_pointCapture) {
      return;
    }
    final geometry = _geometryFor(page);
    if (geometry == null || !geometry.containsGlobal(position)) return;
    final source = geometry.pointAt(position);
    unawaited(
      _presentCapture(
        create(page, _pageIdAt(page), NormalizedPoint(source.dx, source.dy)),
      ),
    );
  }

  Future<void> _captureWholeSpread() async {
    final pages = _pagesFor(_page);
    if (!_canCapture || !_supportsSpreadCapture || pages.length != 2) return;
    final sizes = <Size>[];
    for (final page in pages) {
      final size = _geometryFor(page)?.fullGlobalBounds.size;
      if (size == null || size.isEmpty) {
        _showSpreadCaptureError();
        return;
      }
      sizes.add(size);
    }
    final height = math.max(sizes.first.height, sizes.last.height);
    var x = 0.0;
    final parts = <_SpreadCrop>[];
    for (final (index, size) in sizes.indexed) {
      parts.add((
        page: pages[index],
        source: NormalizedRect(0, 0, 1, 1),
        destination: Rect.fromLTWH(
          x,
          (height - size.height) / 2,
          size.width,
          size.height,
        ),
      ));
      x += size.width;
    }
    await _captureSpread(parts, kind: AnnotationKind.pageNote);
  }

  Future<void> _captureSpreadSelection(
    BuildContext selectionContext,
    List<int> pages,
    NormalizedRect selection,
  ) async {
    if (!_canCapture || !listEquals(pages, _pagesFor(_page))) return;
    final box = selectionContext.findRenderObject();
    final viewport = _viewportBox;
    if (box is! RenderBox || viewport == null) return;
    final global = readerSelectionBounds(
      selection,
      box: box,
      viewport: viewport,
    );
    if (global.isEmpty) return;
    final parts = <_SpreadCrop>[];
    for (final page in pages) {
      final geometry = _geometryFor(page);
      if (geometry == null) {
        _showSpreadCaptureError();
        return;
      }
      final destination = global.intersect(geometry.globalBounds);
      if (destination.isEmpty) continue;
      final region = geometry.sourceRegionFor(destination);
      if (region != null) {
        parts.add((page: page, source: region, destination: destination));
      }
    }
    if (parts.length == 1) {
      final part = parts.single;
      await _capture(part.page, part.source);
    } else if (parts.length == 2) {
      await _captureSpread(parts, kind: AnnotationKind.region);
    }
  }

  Future<void> _captureSpread(
    List<_SpreadCrop> parts, {
    required AnnotationKind kind,
  }) async {
    final create = widget.createSpreadAnnotation;
    final deliver = widget.onSpreadImageCaptured;
    if (!_canCapture || create == null || deliver == null) return;
    final primary = parts.firstWhere((part) => part.page == _page);
    final bounds = parts.first.destination.expandToInclude(
      parts.last.destination,
    );
    AnnotationSpreadPage pagePart(_SpreadCrop part) => AnnotationSpreadPage(
      pageId: _pageIdAt(part.page),
      pageIndex: part.page,
      region: part.source,
      quarterTurns: _rotationFor(part.page).quarterTurns,
      placement: NormalizedRect.between(
        NormalizedPoint(
          (part.destination.left - bounds.left) / bounds.width,
          (part.destination.top - bounds.top) / bounds.height,
        ),
        NormalizedPoint(
          (part.destination.right - bounds.left) / bounds.width,
          (part.destination.bottom - bounds.top) / bounds.height,
        ),
      ),
    );
    final spread = AnnotationSpreadCapture(
      left: pagePart(parts.first),
      right: pagePart(parts.last),
      aspectRatio: bounds.width / bounds.height,
    );
    setState(() => _savingCapture = true);
    final document = widget.document;
    bool isCurrent() => mounted && identical(document, widget.document);
    final Annotation draft;
    try {
      final bytes = await Future.wait(
        parts.map((part) => _bytesForPage(part.page)),
      );
      if (!isCurrent()) return;
      final png = await encodeReaderSpreadCapture(bytes, spread);
      if (!isCurrent()) return;
      draft = create(
        primary.page,
        _pageIdAt(primary.page),
        kind == AnnotationKind.region ? primary.source : null,
        kind,
        spread,
      );
      deliver(draft.id, png);
    } catch (_) {
      if (!isCurrent()) return;
      setState(() => _savingCapture = false);
      _showSpreadCaptureError();
      return;
    }
    await _presentCapture(draft);
  }

  void _showSpreadCaptureError() => cnShowNotice(
    context,
    CNNotice(title: tr('未能获取双页画面，请等页面加载后重试。'), kind: CNNoticeKind.error),
  );

  void _savedAnnotation(Annotation note) {
    if (!_savingCapture) _preservePosition();
    _releaseSpreadImage(note);
    setState(() {
      _annotations.removeWhere((value) => value.id == note.id);
      _annotations.add(note);
      _draft = null;
      _savingCapture = false;
    });
    _focusNode.requestFocus();
  }

  void _releaseSpreadImage(Annotation draft) {
    if (draft.spread != null)
      widget.onSpreadImageCaptured?.call(draft.id, null);
  }

  Future<void> _closeReader({VoidCallback? onClose}) async {
    if (_savingCapture || _leavingReader) return;
    final route = ModalRoute.of(context);
    final prepared = await _exit.prepare(
      cancelVolume: () {
        if (_volumeBusy) widget.onCancelVolume?.call();
      },
      confirmDiscard: _draft == null
          ? null
          : () async => await widget.confirmDiscardAnnotation?.call() ?? false,
      stillCurrent: () =>
          mounted && route?.isCurrent != false && !_savingCapture,
    );
    if (!prepared || !mounted) return;
    _pauseReadAheadForExit();
    if (_canCancelOpening) widget.onCancelOpening?.call();
    setState(() => _allowClose = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || route?.isCurrent == false) return;
      if (onClose != null) {
        onClose();
      } else {
        Navigator.of(context).pop();
      }
    });
  }

  void _pauseReadAheadForExit() {
    _exit.markLeaving();
    _clearNextDecodes();
    _stopPageTurn();
    _updateReadAheadPause();
  }

  bool get _readerInteractionBlocked =>
      _annotationMode ||
      _draft != null ||
      _savingCapture ||
      _sharingPage ||
      _editorialOpen ||
      _translationOpen ||
      _volumeBusy ||
      _leavingReader ||
      CNModalActivity.active.value ||
      _nativePanelDepth > 0;

  bool get _readingPaused =>
      _readerInteractionBlocked ||
      _pageTiming != null ||
      _interactivePageTurn ||
      _pageTurnFrame != null;

  void _reportReadingPause() {
    if (widget.onReadingPausedChanged == null ||
        _readingPauseScheduled ||
        _reportedReadingPaused == _readingPaused) {
      return;
    }
    _readingPauseScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readingPauseScheduled = false;
      _publishReadingPause();
    });
  }

  void _publishReadingPause() {
    if (!mounted || _reportedReadingPaused == _readingPaused) return;
    _reportedReadingPaused = _readingPaused;
    widget.onReadingPausedChanged?.call(_readingPaused);
  }

  void _modalActivityChanged() {
    if (CNModalActivity.active.value) {
      _clearPageTap();
      _controls.clearTap();
      _cancelTrackpadPaging();
      _cancelReturnHomeGesture(immediately: true);
    }
    _publishReadingPause();
    if (mounted) _controls.scheduleHide();
  }

  Future<String?> _showNativePanel(CNNativePanel panel) async {
    setState(() => _nativePanelDepth++);
    try {
      return await panel.show();
    } finally {
      if (mounted) setState(() => _nativePanelDepth--);
    }
  }

  static int _nextReaderWindowBackdropOwner = 0;
  late final int _readerWindowBackdropOwner = ++_nextReaderWindowBackdropOwner;
  bool _readerWindowBackdropActive = false;

  void _readerGlassPolicyChanged() => setState(() {});

  void _setReaderWindowBackdrop(bool active) {
    if (_readerWindowBackdropActive == active) return;
    _readerWindowBackdropActive = active;
    unawaited(_sendReaderWindowBackdrop(active));
  }

  Future<void> _sendReaderWindowBackdrop(bool active) async {
    try {
      await ReaderFullscreenSession._channel.invokeMethod<void>(
        'setReaderBackdrop',
        {'owner': _readerWindowBackdropOwner, 'active': active},
      );
    } on MissingPluginException {
      // Reader embedders without a macOS window host retain their own backdrop.
    }
  }

  Widget _readerBody({
    required Widget content,
    required bool liveGlass,
    required double toolbarInset,
  }) {
    final phone = _usesCompactTouchControls;
    final canvasContent = phone
        ? SafeArea(top: false, bottom: false, child: content)
        : content;
    // Keep the matte beneath the viewport, outside of page-turn snapshots.
    final canvas = _isNativeMacOS || phone
        ? ColoredBox(
            key: const ValueKey('reader-canvas-glass'),
            color: _readerWindowBackdropActive
                ? _readerBackground.withValues(alpha: .40)
                : CNWindowGlassScope.color(context, _readerBackground),
            child: canvasContent,
          )
        : CNLiquidGlass(
            key: const ValueKey('reader-canvas-glass'),
            radius: 0,
            enabled: liveGlass,
            fallbackDecoration: BoxDecoration(color: _readerBackground),
            child: canvasContent,
          );
    final reader = _dockPictureTools(canvas, toolbarInset: toolbarInset);
    final draft = _draft;
    final builder = widget.annotationEditorBuilder;
    if (draft == null || builder == null || _savingCapture) return reader;
    final document = widget.document;
    final editor = ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: IgnorePointer(
        ignoring: _volumeBusy,
        child: ExcludeFocus(
          excluding: _volumeBusy,
          child: builder(
            context,
            draft,
            () {
              if (!mounted || !identical(document, widget.document)) return;
              _preservePosition();
              _releaseSpreadImage(draft);
              setState(() => _draft = null);
              _focusNode.requestFocus();
            },
            (note) {
              if (mounted && identical(document, widget.document)) {
                _savedAnnotation(note);
              }
            },
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 680) {
          return Column(
            children: [
              Expanded(child: reader),
              const Divider(height: 1),
              SizedBox(height: constraints.maxHeight * .58, child: editor),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: reader),
            const VerticalDivider(width: 1),
            SizedBox(
              width: (constraints.maxWidth * .32).clamp(280, 380),
              child: SafeArea(
                left: false,
                right: false,
                bottom: false,
                child: editor,
              ),
            ),
          ],
        );
      },
    );
  }

  ReaderFit _fit = ReaderFit.page;
  ReaderLayout _layout = ReaderLayout.horizontal;
  ReaderTurnEffect _turnEffect = ReaderTurnEffect.slide;
  late ComicReadingDirection _direction = widget.document.prefersRightToLeft
      ? ComicReadingDirection.rightToLeft
      : ComicReadingDirection.leftToRight;
  bool _coverAlone = true;
  bool _doublePage = false;
  bool _splitWidePages = false;
  bool _swapSplitHalves = false;
  bool _currentPageIsSplit = false;
  int _splitHalf = 0;
  late final _pageRotations = Map<PageId, ReaderPageRotation>.of(
    widget.pageRotations,
  );
  final _sourceAspectRatios = <int, double>{};
  final _pendingSpreadAspectRatios = <int, double>{};
  late List<int> _standalonePages = _initialStandalonePages();
  List<int> _initialStandalonePages() =>
      _pageRotations.isEmpty
            ? <int>[]
            : [
                for (final page in widget.document.documentPages)
                  if (_pageRotations[page.id]?.isWide ?? false) page.pageIndex,
              ]
        ..sort();
  int _spreadRevision = 0;
  ({(ComicReadingDirection, bool, int) key, ReaderLayoutEngine engine})?
  _spreadLayout;
  late final FocusNode _focusNode = FocusNode(debugLabel: 'comic-reader');
  final _viewportKey = GlobalKey();
  final _pagedImages = ReaderViewportImages();
  final _continuousImages = ReaderViewportImages();
  // Keep the original point across reversible display changes, even when an
  // unzoomed page cannot put that point at the center of the viewport.
  _ReaderAnchor? _heldAnchor, _pendingAnchor, _lastAnchor;
  bool _restoreScheduled = false, _restoringScroll = false;
  final ValueNotifier<int?> _scrubPageNotifier = ValueNotifier<int?>(null);
  int? get _scrubPage => _scrubPageNotifier.value;
  set _scrubPage(int? value) => _scrubPageNotifier.value = value;
  final _claimedOverlayPointers = <int>{};
  final _transform = ReaderWheelTransformationController();
  Size _viewportSize = Size.zero;
  Size _decodeViewportSize = Size.zero;
  static const _continuousPageMaxWidth = 1100.0;
  double _zoomScale = 1, _brightness = 1;
  final ValueNotifier<double> _zoomScaleNotifier = ValueNotifier<double>(1);
  final ValueNotifier<double> _brightnessNotifier = ValueNotifier<double>(1);
  Timer? _brightnessSaveTimer;
  bool _continuousPageUpdateScheduled = false;
  late ReaderTone _tone;
  ReaderLineEnhancement _lineEnhancement = ReaderLineEnhancement.off;
  late ReaderAnnotationDisplay _annotationDisplay;
  late ReaderGutterMode _gutterMode;
  late final _gutterMarks = Map<String, ReaderGutterBounds>.of(
    widget.gutterMarks,
  );
  final _detectedGutters = <String, ReaderGutterBounds?>{};
  String? _scanningGutter;
  final _pointersDown = <int>{};
  late final _controls = ReaderControls(
    initiallyTemporary: _isNativeMacOS,
    initiallyHidden: widget.conserveNetwork && _fullscreen._controlsHidden,
    blocked: () => _controlsHideBlocked,
    delay: () => Duration(seconds: widget.controlsAutoHideSeconds),
    onChanged: _controlsChanged,
  );

  void _controlsChanged() {
    if (widget.conserveNetwork) {
      _fullscreen._controlsHidden = !_controls.visible;
    }
    setState(() {
      if (!_controls.visible) _scrubPage = null;
    });
  }

  bool _sharingPage = false;
  final _shareButtonKey = GlobalKey();
  late final _fullscreen =
      widget.fullscreenSession ?? ReaderFullscreenSession();
  static const _readerShare = MethodChannel('comicnotes/reader-share');
  static const _imageClipboard = MethodChannel('comicnotes/image-clipboard');
  bool get _isNativeMacOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get _desktopReader => _isNativeMacOS || _isWindows;
  bool get _usesTouchLayout => CNTheme.usesTouchLayout(context);
  bool get _usesCompactTouchControls =>
      ReaderPhoneToolbar.usesCompactLayout(context);
  bool get _usesAndroidSharing =>
      defaultTargetPlatform == TargetPlatform.android && _usesTouchLayout;
  bool get _supportsNativeSharing =>
      !kIsWeb &&
      (_desktopReader ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          _usesAndroidSharing);

  ReaderPreferences get _preferences => ReaderPreferences(
    fit: _fit.name,
    layout: _layout.name,
    direction: _direction.name,
    doublePage: _doublePage,
    splitWide: _splitWidePages,
    swapSplitHalves: _swapSplitHalves,
    coverAlone: _coverAlone,
    brightness: _brightness,
    tone: _tone,
    lineEnhancement: _lineEnhancement,
    turnEffect: _turnEffect.name,
    gutterMode: _gutterMode,
    annotationDisplay: _annotationDisplay,
  );
  void _applyPreferences(ReaderPreferences value) {
    _fit = ReaderFit.values.byName(value.fit);
    _layout = ReaderLayout.values.byName(value.layout);
    _direction = value.direction == null
        ? (widget.document.prefersRightToLeft
              ? ComicReadingDirection.rightToLeft
              : ComicReadingDirection.leftToRight)
        : ComicReadingDirection.values.byName(value.direction!);
    _doublePage = value.doublePage;
    _splitWidePages = value.splitWide;
    _swapSplitHalves = value.swapSplitHalves;
    _coverAlone = value.coverAlone;
    _brightness = value.brightness;
    _brightnessNotifier.value = _brightness;
    _tone = value.tone;
    _lineEnhancement = value.lineEnhancement;
    _annotationDisplay = value.annotationDisplay;
    _turnEffect = ReaderTurnEffect.values.byName(value.turnEffect);
    _gutterMode = value.gutterMode;
    _ensureLineEnhancementShader();
  }

  void _savePreferences() => widget.onPreferencesChanged?.call(_preferences);

  ReaderPageRotation _rotationFor(int page) {
    final saved = _pageRotations.isEmpty
        ? null
        : _pageRotations[_pageIdAt(page)];
    return ReaderPageRotation(
      quarterTurns: saved?.quarterTurns ?? 0,
      sourceAspectRatio:
          _sourceAspectRatios[page] ?? saved?.sourceAspectRatio ?? 1,
    );
  }

  bool get _usesSplitWidePages =>
      _splitWidePages && !_usesSpreads && _layout != ReaderLayout.continuous;

  bool _isSplitPage(int page) =>
      _usesSplitWidePages && _rotationFor(page).isWide;

  bool _updateStandalonePage(int page, bool wide) {
    if (_standalonePages.contains(page) == wide) return false;
    _standalonePages = [..._standalonePages];
    wide ? _standalonePages.add(page) : _standalonePages.remove(page);
    _standalonePages.sort();
    _spreadRevision++;
    return true;
  }

  int _halfForSourcePoint(int page, Offset point) {
    final display = _rotationFor(
      page,
    ).toDisplayPoint(NormalizedPoint(point.dx, point.dy));
    return _halfFor(display.x);
  }

  bool get _canRotate =>
      _canCapture &&
      !_annotationMode &&
      !_sharingPage &&
      !_leavingReader &&
      (_sourceAspectRatios.containsKey(_page) ||
          _pageRotations.containsKey(_pageIdAt(_page)));

  void _rotatePage(_ReaderRotation action, {bool restoreFocus = true}) {
    if (!_canRotate) return;
    final page = _layout == ReaderLayout.continuous
        ? _capturePosition()?.page ?? _page
        : _page;
    final previous = _rotationFor(page);
    final turns = action == _ReaderRotation.reset
        ? 0
        : (previous.quarterTurns + action.turns) % 4;
    if (turns == previous.quarterTurns) return;
    _translationGeneration++;
    final id = _pageIdAt(page);
    final rotation = ReaderPageRotation(
      quarterTurns: turns,
      sourceAspectRatio: previous.sourceAspectRatio,
    );
    _changeDisplay(() {
      if (turns == 0) {
        _pageRotations.remove(id);
      } else {
        _pageRotations[id] = rotation;
      }
      _updateStandalonePage(page, rotation.isWide);
    }, savePreferences: false);
    widget.onPageRotationChanged?.call(id, turns == 0 ? null : rotation);
    if (restoreFocus) _focusNode.requestFocus();
  }

  int _spreadStart(int page) => _layoutEngine.spreadStartForPage(page);

  bool get _isZoomed => _zoomScale > 1 + precisionErrorTolerance;

  void _onZoomChanged() {
    final scale = _transform.value.getMaxScaleOnAxis();
    if (scale != _zoomScale) {
      final wasZoomed = _isZoomed;
      _zoomScale = scale;
      _zoomScaleNotifier.value = scale;
      final nowZoomed = _isZoomed;
      if (wasZoomed != nowZoomed) {
        setState(() {
          if (wasZoomed && !nowZoomed) _clearPageDetail();
        });
      }
    }
    if (_isZoomed) {
      _wheelPaging.reset();
      _schedulePageDetail();
      _cancelTrackpadPaging();
      if (_returnHomeLayout != null || _returnHomeCompleting) {
        _cancelReturnHomeGesture();
      }
    }
  }

  void _zoom(double scale, {Offset? anchor}) {
    if (scale > 1 + precisionErrorTolerance) _cancelReturnHomeGesture();
    if (_pageTurnFrame != null) {
      setState(_stopPageTurn);
    } else {
      _stopPageTurn();
    }
    _forgetAnchor();
    final point = anchor ?? _viewportSize.center(Offset.zero);
    // The transformation listener already handles switching pan mode and
    // notifying the readout. Further zoom steps need no reader rebuild.
    _transform.value = ReaderZoom.anchored(
      viewport: _viewportSize,
      anchor: point,
      scene: _transform.toScene(point),
      scale: scale,
    );
  }

  static String get _navigatorTitle => tr('导航');
  static String get _translationTitle => tr('翻译');
  static const _nativeEditorialDestination = 'editDocument';
  static const _annotationActionPrefix = 'annotation:';
  bool _editorialOpen = false;
  bool _navigatorOpening = false;

  void _cancelTranslationSelection() {
    setState(() {
      _annotationMode = false;
      _translationSelection = false;
      _translationPickPage = false;
    });
    _focusNode.requestFocus();
  }

  void _enableTranslationTools() {
    if (widget.onTranslate == null || _leavingReader) return;
    setState(() => _translationEnabled = true);
    if (_controls.focusMode) _controls.reveal();
    _focusNode.requestFocus();
  }

  void _clearTranslationHighlight() {
    if (!_sourceHighlightIsTranslation) return;
    _sourceHighlightTimer?.cancel();
    _sourceHighlightTimer = null;
    _sourceRevealGeneration++;
    _revealingSource = false;
    _highlightedSource = null;
    _highlightedSourcePage = null;
    _sourceHighlightVisible = false;
    _sourceHighlightStarted = false;
    _sourceHighlightIsTranslation = false;
  }

  void _disableTranslationTools() {
    setState(() {
      _translationEnabled = false;
      _translationGeneration++;
      if (_translationSelection || _translationPickPage) {
        _annotationMode = false;
      }
      _translationSelection = false;
      _translationPickPage = false;
      _translationOverlays.clear();
      _collapsedTranslationBubbles.clear();
      _clearTranslationHighlight();
    });
    _focusNode.requestFocus();
  }

  void _chooseTranslation(_ReaderTranslationAction action) {
    if (!_canCapture || widget.onTranslate == null) return;
    if (action == _ReaderTranslationAction.enable) {
      _enableTranslationTools();
      return;
    }
    if (action == _ReaderTranslationAction.disable) {
      _disableTranslationTools();
      return;
    }
    if (action == _ReaderTranslationAction.cancel) {
      _cancelTranslationSelection();
      return;
    }
    if (!_translationEnabled) _enableTranslationTools();
    if (_controls.focusMode) _controls.reveal();
    if (action == _ReaderTranslationAction.reopen) {
      final previous = _lastTranslation;
      if (previous != null && _canReopenTranslation) {
        unawaited(_translatePage(previous.page, previous.region));
      }
      return;
    }
    final wholePage = action == _ReaderTranslationAction.page;
    if (wholePage && _pagesFor(_page).length == 1) {
      unawaited(_translatePage(_page, null));
      return;
    }
    setState(() {
      _translationSelection = !wholePage;
      _translationPickPage = wholePage;
      _annotationMode = true;
    });
    _focusNode.requestFocus();
  }

  Future<void> _translatePage(int page, NormalizedRect? region) async {
    final callback = widget.onTranslate;
    if (callback == null || !_canCapture || _translationOpen) return;
    final document = widget.document;
    final pageId = _pageIdAt(page);
    final turns = _rotationFor(page).quarterTurns;
    _lastTranslation = (
      document: document,
      pageId: pageId,
      page: page,
      quarterTurns: turns,
      region: region,
    );
    final originPage = _page;
    final generation = ++_translationGeneration;
    var nextSelectionRequested = false;
    bool isCurrent() =>
        mounted &&
        !_leavingReader &&
        !_volumeBusy &&
        identical(widget.document, document) &&
        _translationGeneration == generation &&
        _page == originPage &&
        _rotationFor(page).quarterTurns == turns;
    setState(() {
      _annotationMode = false;
      _translationSelection = false;
      _translationPickPage = false;
      _translationOpen = true;
    });
    _publishReadingPause();
    try {
      await callback(
        ReaderTranslationRequest(
          documentId: document.id,
          pageId: pageId,
          pageIndex: page,
          quarterTurns: turns,
          region: region ?? NormalizedRect(0, 0, 1, 1),
          wholePage: region == null,
          readPage: () async {
            if (!isCurrent()) throw StateError(tr('翻译来源页已关闭或改变。'));
            final bytes = await _bytesForPage(page);
            if (!isCurrent()) throw StateError(tr('翻译来源页已关闭或改变。'));
            return bytes;
          },
          revealRegion: (source) async {
            if (!isCurrent()) return;
            // Reuse the source reveal geometry, but never add this transient
            // marker to annotations, persistence or synchronization.
            final now = DateTime.now().toUtc();
            _revealNavigatorDestination((
              page: page,
              annotation: Annotation(
                id: 'translation-preview-$generation',
                documentId: document.id,
                pageId: pageId,
                pageIndex: page,
                kind: AnnotationKind.region,
                body: '',
                region: source,
                createdAt: now,
                updatedAt: now,
              ),
            ), translation: true);
          },
          isCurrent: isCurrent,
          requestNextSelection: () {
            if (isCurrent() && _translationEnabled) {
              nextSelectionRequested = true;
            }
          },
          onOverlayUpdated: (entries) {
            if (isCurrent()) {
              _replaceTranslationOverlays(pageId, region, entries);
            }
          },
          onClearMachineOverlays: () {
            if (!isCurrent()) return;
            setState(() {
              for (final id in _translationOverlays.keys.toList()) {
                _setTranslationOverlays(
                  id,
                  _translationOverlays[id]!.where((e) => e.isManualCorrection),
                );
              }
            });
          },
        ),
      );
    } catch (_) {
      if (isCurrent()) {
        cnShowNotice(
          context,
          CNNotice(title: tr('翻译未完成，请重新打开翻译面板。'), kind: CNNoticeKind.error),
        );
      }
    } finally {
      final selectNext =
          nextSelectionRequested && isCurrent() && _translationEnabled;
      final completedHere = _translationGeneration == generation;
      if (completedHere) _translationGeneration++;
      _translationOpen = false;
      if (mounted) {
        setState(() {
          if (selectNext) {
            _translationSelection = true;
            _translationPickPage = false;
            _annotationMode = true;
          }
        });
        if (selectNext && _controls.focusMode) _controls.reveal();
        _publishReadingPause();
        if (completedHere && !_leavingReader) _focusNode.requestFocus();
      }
    }
  }

  Future<void> _openTranslationTools() async {
    if (!_canCapture || _leavingReader || widget.onTranslate == null) return;
    final selecting = _translationSelection || _translationPickPage;
    final action = await _showReaderDialog<_ReaderTranslationAction>(
      (dialogContext) => _readerControlPanel(
        key: const ValueKey('reader-translation-tools'),
        title: tr('日文阅读辅助'),
        dialogContext: dialogContext,
        children: [
          for (final action in _ReaderTranslationAction.values)
            if ((action != _ReaderTranslationAction.enable ||
                    !_translationEnabled) &&
                (action != _ReaderTranslationAction.disable ||
                    _translationEnabled) &&
                (action != _ReaderTranslationAction.cancel || selecting) &&
                (action != _ReaderTranslationAction.reopen ||
                    _canReopenTranslation))
              _controlAction(
                action.label,
                () => Navigator.pop(dialogContext, action),
              ),
        ],
      ),
    );
    if (!mounted || _leavingReader || action == null) return;
    _chooseTranslation(action);
  }

  bool get _canReopenTranslation {
    final previous = _lastTranslation;
    return previous != null &&
        identical(previous.document, widget.document) &&
        previous.page < widget.document.pageCount &&
        _pagesFor(_page).contains(previous.page) &&
        _pageIdAt(previous.page) == previous.pageId &&
        _rotationFor(previous.page).quarterTurns == previous.quarterTurns;
  }

  void _replaceTranslationOverlays(
    PageId pageId,
    NormalizedRect? selection,
    List<ReaderTranslationOverlayEntry> incoming,
  ) {
    final existing = _translationOverlays[pageId] ?? const [];
    // A fresh crop may shift OCR boxes and IDs. Replace old bubbles centered
    // inside that crop while preserving independent selections on the page.
    bool replaced(ReaderTranslationOverlayEntry entry) {
      if (selection == null || entry.sourceSelection == selection) return true;
      final rect = entry.region;
      final x = (rect.left + rect.right) / 2;
      final y = (rect.top + rect.bottom) / 2;
      return x >= selection.left &&
          x <= selection.right &&
          y >= selection.top &&
          y <= selection.bottom;
    }

    final next = <String, ReaderTranslationOverlayEntry>{
      for (final item in existing)
        if (!replaced(item)) item.id: item,
      for (final item in incoming)
        if (item.hasVisibleText)
          item.id: item.copyWith(sourceSelection: selection),
    };
    setState(() => _setTranslationOverlays(pageId, next.values));
  }

  void _setTranslationOverlays(
    PageId pageId,
    Iterable<ReaderTranslationOverlayEntry> entries,
  ) {
    final ordered = [
      for (final (i, item) in entries.indexed) item.copyWith(order: i + 1),
    ];
    if (ordered.isEmpty) {
      _translationOverlays.remove(pageId);
      _collapsedTranslationBubbles.remove(pageId);
      return;
    }
    _translationOverlays[pageId] = ordered;
    final validIds = {for (final item in ordered) item.id};
    _collapsedTranslationBubbles[pageId]?.removeWhere(
      (id) => !validIds.contains(id),
    );
  }

  bool get _hasTranslationOverlaysOnVisiblePages => _pagesFor(
    _page,
  ).any((p) => (_translationOverlays[_pageIdAt(p)] ?? const []).isNotEmpty);

  bool get _hasCollapsedTranslationBubblesOnVisiblePages =>
      _pagesFor(_page).any(
        (p) =>
            (_collapsedTranslationBubbles[_pageIdAt(p)] ?? const {}).isNotEmpty,
      );

  void _toggleTranslationOverlayVisibility() {
    setState(() {
      if (_translationOverlayMode == ReaderTranslationOverlayMode.hidden) {
        _translationOverlayMode = _lastVisibleTranslationOverlayMode;
      } else {
        _lastVisibleTranslationOverlayMode = _translationOverlayMode;
        _translationOverlayMode = ReaderTranslationOverlayMode.hidden;
      }
    });
  }

  void _toggleTranslationOverlayBilingual() {
    setState(() {
      if (_translationOverlayMode == ReaderTranslationOverlayMode.bilingual) {
        _translationOverlayMode = ReaderTranslationOverlayMode.translationOnly;
      } else {
        _translationOverlayMode = ReaderTranslationOverlayMode.bilingual;
      }
      _lastVisibleTranslationOverlayMode = _translationOverlayMode;
    });
  }

  void _toggleTranslationBubble(PageId pageId, String blockId) {
    setState(() {
      final collapsed = _collapsedTranslationBubbles.putIfAbsent(
        pageId,
        () => <String>{},
      );
      if (!collapsed.remove(blockId)) {
        collapsed.add(blockId);
      }
    });
  }

  void _cycleTranslationBubbleBadgeMode() {
    setState(() {
      _translationBubbleBadgeMode = switch (_translationBubbleBadgeMode) {
        ReaderTranslationBubbleBadgeMode.onHover =>
          ReaderTranslationBubbleBadgeMode.always,
        ReaderTranslationBubbleBadgeMode.always =>
          ReaderTranslationBubbleBadgeMode.hidden,
        ReaderTranslationBubbleBadgeMode.hidden =>
          ReaderTranslationBubbleBadgeMode.onHover,
      };
    });
  }

  String get _translationBubbleBadgeLabel =>
      switch (_translationBubbleBadgeMode) {
        ReaderTranslationBubbleBadgeMode.onHover => tr('角标：悬停'),
        ReaderTranslationBubbleBadgeMode.always => tr('角标：常驻'),
        ReaderTranslationBubbleBadgeMode.hidden => tr('角标：隐藏'),
      };

  void _expandAllTranslationBubblesOnVisiblePages() {
    setState(() {
      for (final p in _pagesFor(_page)) {
        _collapsedTranslationBubbles.remove(_pageIdAt(p));
      }
    });
  }

  Widget _translationQuickTools() {
    final palette = CNPalette.of(context);
    final overlayVisible =
        _translationOverlayMode != ReaderTranslationOverlayMode.hidden;
    final bilingual =
        _translationOverlayMode == ReaderTranslationOverlayMode.bilingual;
    final hasOverlays = _hasTranslationOverlaysOnVisiblePages;
    final hasCollapsed = _hasCollapsedTranslationBubblesOnVisiblePages;
    return Padding(
      key: const ValueKey('reader-translation-quick-tools'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Material(
        color: palette.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: CNRadius.control,
          side: BorderSide(color: palette.separator),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 2,
            children: [
              Tooltip(
                message: _keys.translationAvailable(shift: false)
                    ? tr('框选翻译 · T')
                    : tr('框选翻译'),
                child: TextButton.icon(
                  key: const ValueKey('reader-translation-region'),
                  onPressed: _canCapture
                      ? () =>
                            _chooseTranslation(_ReaderTranslationAction.region)
                      : null,
                  icon: const CNSystemSymbol(
                    'viewfinder',
                    fallback: CupertinoIcons.viewfinder,
                    size: 16,
                  ),
                  label: Text(tr('框选翻译')),
                ),
              ),
              Tooltip(
                message: _keys.translationAvailable(shift: true)
                    ? tr('翻译当前页（原始整页）· Shift+T')
                    : tr('翻译当前页（原始整页）'),
                child: TextButton.icon(
                  key: const ValueKey('reader-translation-page'),
                  onPressed: _canCapture
                      ? () => _chooseTranslation(_ReaderTranslationAction.page)
                      : null,
                  icon: const CNSystemSymbol(
                    'doc.text',
                    fallback: CupertinoIcons.doc_text,
                    size: 16,
                  ),
                  label: Text(tr('当前页')),
                ),
              ),
              Tooltip(
                message: _canReopenTranslation
                    ? tr('重新打开本页上次翻译')
                    : tr('本页尚无可重新打开的翻译'),
                child: TextButton.icon(
                  key: const ValueKey('reader-translation-reopen'),
                  onPressed: _canCapture && _canReopenTranslation
                      ? () =>
                            _chooseTranslation(_ReaderTranslationAction.reopen)
                      : null,
                  icon: const CNSystemSymbol(
                    'clock.arrow.circlepath',
                    fallback: CupertinoIcons.clock,
                    size: 16,
                  ),
                  label: Text(tr('上次结果')),
                ),
              ),
              Tooltip(
                message: overlayVisible
                    ? tr('隐藏本页全部页内译文气泡')
                    : tr('在漫画页面上显示译文气泡'),
                child: TextButton.icon(
                  key: const ValueKey('reader-translation-overlay-toggle'),
                  onPressed: _toggleTranslationOverlayVisibility,
                  style: overlayVisible && hasOverlays
                      ? TextButton.styleFrom(foregroundColor: palette.accent)
                      : null,
                  icon: CNSystemSymbol(
                    overlayVisible ? 'eye' : 'eye.slash',
                    fallback: overlayVisible
                        ? CupertinoIcons.eye
                        : CupertinoIcons.eye_slash,
                    size: 15,
                  ),
                  label: Text(overlayVisible ? tr('页内译文') : tr('已隐藏译文')),
                ),
              ),
              Tooltip(
                message: bilingual ? tr('切换为仅显示译文') : tr('切换为日汉双语对照显示'),
                child: TextButton.icon(
                  key: const ValueKey('reader-translation-overlay-bilingual'),
                  onPressed: _toggleTranslationOverlayBilingual,
                  style: bilingual
                      ? TextButton.styleFrom(foregroundColor: palette.accent)
                      : null,
                  icon: const CNSystemSymbol(
                    'character.book.closed',
                    fallback: CupertinoIcons.textformat_abc,
                    size: 15,
                  ),
                  label: Text(bilingual ? tr('双语对照') : tr('仅译文')),
                ),
              ),
              if (overlayVisible)
                Tooltip(
                  message: tr('切换气泡角标显示方式：悬停浮现 / 常驻 / 隐藏'),
                  child: TextButton(
                    key: const ValueKey(
                      'reader-translation-overlay-badge-mode',
                    ),
                    onPressed: _cycleTranslationBubbleBadgeMode,
                    child: Text(_translationBubbleBadgeLabel),
                  ),
                ),
              if (overlayVisible && hasCollapsed)
                Tooltip(
                  message: tr('展开本页被单独隐藏的气泡'),
                  child: TextButton(
                    key: const ValueKey(
                      'reader-translation-overlay-expand-all',
                    ),
                    onPressed: _expandAllTranslationBubblesOnVisiblePages,
                    child: Text(tr('全部展开')),
                  ),
                ),
              IconButton(
                key: const ValueKey('reader-translation-disable'),
                tooltip: tr('关闭翻译辅助'),
                onPressed: _disableTranslationTools,
                icon: const CNSystemSymbol(
                  'xmark',
                  fallback: CupertinoIcons.xmark,
                  size: 16,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  ReaderKeyBindings get _keys => ReaderKeyBindings(
    widget.keyboardShortcuts,
    rightToLeft: _direction == ComicReadingDirection.rightToLeft,
  );

  Future<void> _editDocument() async {
    if (_editorialOpen || _volumeBusy || widget.onEditDocument == null) return;
    _editorialOpen = true;
    _publishReadingPause();
    try {
      final page = await widget.onEditDocument!(
        _page,
        _rotationFor(_page).quarterTurns,
      );
      if (!mounted || _leavingReader || _volumeBusy) return;
      if (page != null && page >= 0 && page < widget.document.pageCount) {
        _setPage(page);
      }
      setState(() {});
      _focusNode.requestFocus();
    } finally {
      _editorialOpen = false;
      if (mounted) _publishReadingPause();
    }
  }

  bool get _canMarkChapter =>
      widget.onMarkChapter != null &&
      _canCapture &&
      !_annotationMode &&
      !_lookupOnly &&
      !_canCancelOpening &&
      !_leavingReader;

  Future<void> _markChapter() async {
    if (!_canMarkChapter || _navigatorOpening || _editorialOpen) return;
    _editorialOpen = true;
    _publishReadingPause();
    try {
      final changed = await widget.onMarkChapter!(_page);
      if (!mounted || _leavingReader || _volumeBusy) return;
      if (changed) setState(() {});
      _focusNode.requestFocus();
    } finally {
      _editorialOpen = false;
      if (mounted) _publishReadingPause();
    }
  }

  bool _navigatorDocumentIsCurrent(ComicDocument document) =>
      mounted &&
      !_leavingReader &&
      !_volumeBusy &&
      identical(widget.document, document);

  List<ComicChapter> _navigatorChapters(ComicDocument document) =>
      widget.chapterProvider?.call() ??
      document.embeddedComicInfo?.chapters ??
      const [];

  static String get _chaptersLoading => tr('正在加载章节目录…');
  static String get _chaptersUnavailable => tr('暂时无法加载章节目录');
  static const _retryChaptersAction = 'retryChapters';

  Future<void> _openNavigator() async {
    if (_navigatorOpening || _leavingReader || _volumeBusy) return;
    final document = widget.document;
    final annotations =
        widget.navigatorAnnotations?.call() ?? _currentNavigatorAnnotations();
    final page = _page;
    final visiblePages = _pagesFor(page).map(_pageIdAt).toSet();
    final deferred = document.hasDeferredComicInfo;
    final chapters = ValueNotifier<_NavigatorChapters>((
      entries: _navigatorChapters(document),
      status: deferred ? _chaptersLoading : null,
      canRetry: false,
    ));
    var navigatorOpen = true;
    Future<void> loadChapters({bool retry = false}) async {
      if (!navigatorOpen || !_navigatorDocumentIsCurrent(document)) return;
      if (retry) {
        if (!chapters.value.canRetry) return;
        chapters.value = (
          entries: chapters.value.entries,
          status: _chaptersLoading,
          canRetry: false,
        );
      }
      ComicInfoLoadStatus outcome;
      try {
        outcome = (await document.loadComicInfoResult(retry: retry)).status;
      } on SourceException catch (error) {
        outcome = error.kind == SourceErrorKind.cancelled
            ? ComicInfoLoadStatus.cancelled
            : ComicInfoLoadStatus.failed;
      }
      if (!navigatorOpen || !_navigatorDocumentIsCurrent(document)) return;
      final entries = _navigatorChapters(document);
      chapters.value = (
        entries: entries,
        status: switch (outcome) {
          ComicInfoLoadStatus.failed => _chaptersUnavailable,
          ComicInfoLoadStatus.cancelled when entries.isEmpty =>
            _chaptersUnavailable,
          _ => null,
        },
        canRetry: outcome == ComicInfoLoadStatus.failed,
      );
    }

    Future<void> retryChapters() => loadChapters(retry: true);
    final canEditDocument = widget.onEditDocument != null;

    final Object? target;
    _navigatorOpening = true;
    try {
      final selection = CNNativeForms.available
          ? _nativeNavigator(annotations, visiblePages, chapters, retryChapters)
          : _showReaderDialog<Object>(
              (_) => ValueListenableBuilder(
                valueListenable: chapters,
                builder: (context, state, _) => ReaderNavigator(
                  document: document,
                  page: page,
                  annotations: annotations,
                  visiblePages: visiblePages,
                  chapters: state.entries,
                  chaptersStatus: state.status,
                  onRetryChapters: state.canRetry ? retryChapters : null,
                  canEditDocument: canEditDocument,
                ),
              ),
            );
      if (deferred) unawaited(loadChapters());
      target = await selection;
    } finally {
      navigatorOpen = false;
      chapters.dispose();
      _navigatorOpening = false;
    }
    if (!_navigatorDocumentIsCurrent(document)) return;
    if (target == ReaderNavigatorAction.editDocument) {
      await _editDocument();
      return;
    }
    if (target case final Annotation annotation) {
      final reveal = widget.onRevealAnnotation;
      final ReaderAnnotationDestination? destination;
      if (reveal != null) {
        destination = await reveal(annotation);
      } else {
        final page = widget.onNavigateToAnnotation != null
            ? await widget.onNavigateToAnnotation!(annotation)
            : annotations
                  .where((item) => item.annotation.id == annotation.id)
                  .firstOrNull
                  ?.pageIndex;
        destination = page == null
            ? null
            : (page: page, annotation: annotation);
      }
      if (!_navigatorDocumentIsCurrent(document) || destination == null) return;
      _revealNavigatorDestination(destination);
    } else if (target is int && target >= 0 && target < document.pageCount) {
      _setPage(target);
      _focusNode.requestFocus();
    }
  }

  List<ReaderNavigatorAnnotation> _currentNavigatorAnnotations() {
    final pages = {
      for (var index = 0; index < widget.document.pageCount; index++)
        widget.document.pageAt(index).id: index,
    };
    return [
      for (final note in _annotations)
        if (pages[note.pageId] case final page?)
          ReaderNavigatorAnnotation(
            annotation: note,
            pageIndex: page,
            volumeLabel: widget.subtitle ?? '',
          ),
    ]..sort((a, b) => a.pageIndex!.compareTo(b.pageIndex!));
  }

  void _shiftPair(int delta) {
    if (!_usesSpreads) return;
    final target = (_spreadStart(_page) + delta).clamp(
      0,
      widget.document.pageCount - 1,
    );
    _coverAlone = target.isOdd;
    _setPage(target, recordProgress: false);
  }

  void _selectPreset(ReaderPreset preset) {
    _changeDisplay(() => _applyPreferences(preset.apply(_preferences)));
  }

  void _changeDisplay(VoidCallback change, {bool savePreferences = true}) {
    _cancelReturnHomeGesture(immediately: true);
    _stopPageTurn(resumeReadAhead: false);
    _preservePosition();
    final previousPage = _page;
    final wasContinuous = _layout == ReaderLayout.continuous;
    final oldPaging = _paging;
    setState(() {
      _clearPageDetail();
      _clearNextDecodes(visible: _pagesFor(_page));
      change();
      final anchor = _pendingAnchor;
      if (anchor != null) _page = anchor.page;
      if (_layout == ReaderLayout.continuous) {
        if (!wasContinuous) _continuousOrigin = _page;
        _currentPageIsSplit = false;
      } else {
        if (anchor != null) {
          _splitHalf = _halfForSourcePoint(anchor.page, anchor.point);
        }
        _currentPageIsSplit = _isSplitPage(_page);
        if (_paging != oldPaging) _resetPageController();
      }
      _scrubPage = null;
    });
    if (_page != previousPage) {
      _pendingReadingPosition = null;
      if (_lookupOnly) widget.onLookupPageChanged?.call();
    }
    if (savePreferences) _savePreferences();
    if (!_syncScreenImages()) {
      _pageCache.focus(_pagesFor(_page));
      _updateReadAheadPause();
    }
  }

  RenderBox? get _viewportBox {
    final box = _viewportKey.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  ReaderViewportImages get _imageKeys =>
      _layout == ReaderLayout.continuous ? _continuousImages : _pagedImages;

  ReaderImageGeometry? _geometryFor(int page) {
    final box = _imageKeys[page]?.currentContext?.findRenderObject();
    final painter = box is RenderCustomPaint ? box.painter : null;
    return ReaderImageGeometry.fromRenderObject(
      box,
      crop: painter is ReaderCropPainter ? painter : null,
    );
  }

  static ui.Image? _paintedPageImage(BuildContext context) {
    final box = context.findRenderObject();
    final painter = box is RenderCustomPaint ? box.painter : null;
    return box is RenderImage
        ? box.image
        : (painter is ReaderCropPainter ? painter.image : null);
  }

  static ImageProvider? _paintedPageProvider(BuildContext context) {
    final widget = context.widget;
    return widget is Image
        ? widget.image
        : context
              .findAncestorWidgetOfExactType<_ProjectedPageImage>()
              ?.imageProvider;
  }

  ImageProvider _fullPagePreviewImage(int page, Uint8List bytes, int width) {
    final context = _imageKeys[page]?.currentContext;
    final image = context == null ? null : _paintedPageImage(context);
    if (context != null &&
        image != null &&
        _readerImages.isOriginalSize(bytes, image)) {
      final provider = _paintedPageProvider(context);
      if (provider is ResizeImage) {
        final source = provider.imageProvider;
        if (source is MemoryImage && identical(source.bytes, bytes))
          return provider;
      }
    }
    return _readerImages.image(bytes, width: width);
  }

  ResizeImage _pageImage(
    Uint8List bytes,
    int page,
    ReaderViewportDecode target,
  ) {
    final detail = _pageDetail;
    if (detail != null &&
        detail.page == page &&
        identical(detail.bytes, bytes)) {
      return detail.provider;
    }
    return _readerImages.viewportImage(bytes, target);
  }

  void _clearPageDetail() {
    _pageDetailTimer?.cancel();
    _pageDetailGeneration++;
    _pageDetailRefreshPending = false;
    _releasePageDetail();
  }

  void _releasePageDetail() {
    if (_pageDetail case final detail?) {
      _readerImages.evict(detail.bytes, width: detail.provider.width);
      _pageDetail = null;
    }
  }

  void _schedulePageDetail() {
    if (!_applicationActive || _leavingReader) return;
    _scheduleNextDecode();
    _pageDetailTimer?.cancel();
    _pageDetailTimer = Timer(const Duration(milliseconds: 160), () {
      if (_decodingPageDetail) {
        _pageDetailRefreshPending = true;
      } else {
        unawaited(_refreshPageDetail());
      }
    });
  }

  void _clearNextDecodes({List<int> visible = const []}) {
    _nextDecodeTimer?.cancel();
    _nextDecodeTimer = null;
    _nextDecodeGeneration++;
    for (final item in _warmedPages) {
      if (!visible.contains(item.page)) {
        _readerImages.evictViewport(item.bytes, item.target);
      }
    }
    _warmedPages.clear();
  }

  void _scheduleNextDecode() {
    if (!mounted ||
        _layout == ReaderLayout.continuous ||
        !_applicationActive ||
        _leavingReader ||
        _volumeBusy ||
        _nextDecodeTimer != null ||
        _decodingNextStep) {
      return;
    }
    // Let the visible image paint before warming one adjacent step. Waiting
    // for the full slide and another idle period misses rapid page turns.
    _nextDecodeTimer = Timer(const Duration(milliseconds: 32), () {
      _nextDecodeTimer = null;
      unawaited(_decodeNextStep());
    });
  }

  bool get _canDecodeNextStep =>
      _canPreparePageImages &&
      _layout != ReaderLayout.continuous &&
      !_isZoomed &&
      !_decodingPageDetail &&
      _pointersDown.isEmpty &&
      _pageController.hasClients &&
      (_animatedPosition != null ||
          !_pageController.position.isScrollingNotifier.value);

  List<_PageDecode> _nextStepDecodePlan() {
    final next = _dragDestination(true);
    // Both halves of a split use the same decoded surface.
    if (next == null || next.page == _page) return const [];
    final pages = _pagesFor(next.page);
    final bytes = <Uint8List>[];
    for (final page in pages) {
      final cached = _pageCache.cachedPage(page);
      if (cached == null) return const [];
      bytes.add(cached);
    }
    final plan = _pageDecodePlan(pages, bytes);
    // Count a spread against one budget, including pixels outside any crop.
    const maxNextStepPixels = 4 * 1024 * 1024;
    final pixels = plan.fold(
      0,
      (total, item) =>
          total +
          readerViewportDecodePixelLimit(item.target, bytes: item.bytes),
    );
    return pixels <= maxNextStepPixels ? plan : const [];
  }

  static bool _sameDecode(_PageDecode a, _PageDecode b) =>
      a.page == b.page && identical(a.bytes, b.bytes) && a.target == b.target;

  Future<void> _decodeNextStep() async {
    if (!_canDecodeNextStep) return;
    final visible = _pagesFor(_page);
    if (visible.any((page) => _geometryFor(page) == null)) return;
    final plan = _nextStepDecodePlan();
    if (_warmedPages.any(
      (old) => !plan.any((item) => _sameDecode(old, item)),
    )) {
      _clearNextDecodes(visible: visible);
    }
    if (plan.every(
      (item) => _warmedPages.any((old) => _sameDecode(old, item)),
    )) {
      return;
    }
    final origin = _page;
    final generation = _nextDecodeGeneration;
    _decodingNextStep = true;
    try {
      for (final item in plan) {
        if (!_canDecodeNextStep ||
            generation != _nextDecodeGeneration ||
            origin != _page ||
            !_nextStepDecodePlan().any(
              (current) => _sameDecode(current, item),
            )) {
          break;
        }
        if (_warmedPages.any((old) => _sameDecode(old, item))) continue;
        _warmedPages.add(item);
        final provider = _readerImages.viewportImage(item.bytes, item.target);
        final stream = provider.resolve(ImageConfiguration.empty);
        final firstFrame = Completer<void>();
        final listener = ImageStreamListener(
          (frame, _) {
            frame.dispose();
            if (!firstFrame.isCompleted) firstFrame.complete();
          },
          onError: (_, _) {
            if (!firstFrame.isCompleted) firstFrame.complete();
          },
        );
        stream.addListener(listener);
        try {
          await firstFrame.future;
        } finally {
          stream.removeListener(listener);
        }
      }
    } finally {
      _decodingNextStep = false;
      if (origin != _page || generation != _nextDecodeGeneration) {
        _scheduleNextDecode();
      } else {
        _refreshSuperResolution();
      }
    }
  }

  int? _detailPageInView() {
    final viewport = _viewportBox;
    if (viewport == null) return null;
    final bounds = MatrixUtils.transformRect(
      viewport.getTransformTo(null),
      Offset.zero & viewport.size,
    );
    final pages = _layout == ReaderLayout.continuous
        ? [_closestContinuousPage(bounds.center)]
        : _pagesFor(_page);
    int? frontPage;
    var largestArea = 0.0;
    for (final page in pages) {
      final visible = _geometryFor(page)?.globalBounds.intersect(bounds);
      if (visible == null || visible.isEmpty) continue;
      final area = visible.width * visible.height;
      if (!area.isFinite || area <= largestArea) continue;
      frontPage = page;
      largestArea = area;
    }
    return frontPage;
  }

  bool get _canPreparePageImages =>
      mounted &&
      _applicationActive &&
      !_readerInteractionBlocked &&
      !_openingPagePending &&
      !_interactivePageTurn &&
      _pageTurnFrame == null &&
      (_pageTurnMemoryPressure?.elapsed ?? const Duration(seconds: 30)) >=
          const Duration(seconds: 30);

  bool get _canRefreshPageDetail =>
      _canPreparePageImages && _animatedPosition == null;

  Future<void> _refreshPageDetail() async {
    if (!_canRefreshPageDetail || !_isZoomed) return;
    final page = _detailPageInView();
    if (_pageDetail != null && _pageDetail!.page != page) {
      setState(_releasePageDetail);
    }
    if (page == null) return;
    final pageContext = _imageKeys[page]?.currentContext;
    final geometry = _geometryFor(page);
    if (pageContext == null || geometry == null) return;
    final image = _paintedPageImage(pageContext);
    final provider = _paintedPageProvider(pageContext);
    if (image == null ||
        provider is! ResizeImage ||
        provider.imageProvider is! MemoryImage) {
      return;
    }
    final bounds = geometry.fullGlobalBounds;
    final sourceWidth = _rotationFor(page).quarterTurns.isOdd
        ? bounds.height
        : bounds.width;
    final bytes = (provider.imageProvider as MemoryImage).bytes;
    final width = readerDetailDecodeWidth(
      sourceWidth * MediaQuery.devicePixelRatioOf(context),
      image: image,
      current: provider,
      sourceWidth: _readerImages.sourceWidth(bytes),
    );
    if (width == null) return;
    final detail = _readerImages.image(bytes, width: width);
    final generation = _pageDetailGeneration;
    var failed = false;
    _decodingPageDetail = true;
    try {
      // Keep the visible frame and its layout while the finer image decodes.
      await precacheImage(detail, context, onError: (_, _) => failed = true);
      if (!failed &&
          _canRefreshPageDetail &&
          generation == _pageDetailGeneration &&
          _detailPageInView() == page) {
        setState(() {
          _releasePageDetail();
          _pageDetail = (page: page, bytes: bytes, provider: detail);
        });
      } else {
        _readerImages.evict(bytes, width: width);
      }
    } finally {
      _decodingPageDetail = false;
      if (mounted && _pageDetailRefreshPending) {
        _pageDetailRefreshPending = false;
        _schedulePageDetail();
      }
    }
  }

  Offset? get _viewportCenter {
    final viewport = _viewportBox;
    return viewport?.localToGlobal(viewport.size.center(Offset.zero));
  }

  _ReaderAnchor? _capturePosition({int? knownPage}) {
    final center = _viewportCenter;
    if (center == null) return null;
    final page =
        knownPage ??
        (_layout == ReaderLayout.continuous
            ? _closestContinuousPage(center)
            : _page);
    final point = _geometryFor(page)?.pointAt(center);
    if (point == null) return null;
    return (page: page, id: _pageIdAt(page), point: point);
  }

  int _closestContinuousPage(Offset reference) {
    var closest = _page;
    var distance = double.infinity;
    for (final page in _continuousImages.pages) {
      final bounds = _geometryFor(page)?.globalBounds;
      if (bounds == null) continue;
      final gap =
          (bounds.top - reference.dy).clamp(0.0, double.infinity) +
          (reference.dy - bounds.bottom).clamp(0.0, double.infinity);
      if (gap < distance) {
        closest = page;
        distance = gap;
        if (gap == 0) break;
      }
    }
    return closest;
  }

  void _preservePosition() {
    _pendingAnchor ??= _heldAnchor ?? _capturePosition() ?? _lastAnchor;
    _scheduleRestore();
  }

  void _forgetAnchor() {
    _pendingAnchor = null;
    _heldAnchor = null;
    _lastAnchor = null;
  }

  void _scheduleRestore() {
    if (_restoreScheduled) return;
    _restoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreScheduled = false;
      if (!mounted) return;
      final anchor = _pendingAnchor;
      if (anchor == null) {
        _lastAnchor = _capturePosition();
        return;
      }
      final viewport = _viewportBox;
      final geometry = _geometryFor(anchor.page);
      if (viewport == null ||
          geometry == null ||
          _pageIdAt(anchor.page) != anchor.id) {
        return;
      }
      final continuous = _layout == ReaderLayout.continuous;
      if (!continuous &&
          _isSplitPage(anchor.page) &&
          _splitHalf != _halfForSourcePoint(anchor.page, anchor.point)) {
        return;
      }
      final center = viewport.size.center(Offset.zero);
      final point = viewport.globalToLocal(geometry.globalAt(anchor.point));
      final scene = _transform.toScene(point);
      final size = viewport.size;
      final pan = _transform.value.getTranslation();
      final scale = _zoomScale;
      _pendingAnchor = null;
      _heldAnchor = anchor;
      _lastAnchor = anchor;
      final x = (center.dx - scene.dx * scale)
          .clamp(size.width * (1 - scale), 0.0)
          .toDouble();
      final y = continuous
          ? pan.y.clamp(size.height * (1 - scale), 0.0).toDouble()
          : (center.dy - scene.dy * scale)
                .clamp(size.height * (1 - scale), 0.0)
                .toDouble();
      _transform.value = Matrix4.diagonal3Values(scale, scale, 1)
        ..setTranslationRaw(x, y, 0);
      if (continuous && _continuousController.hasClients) {
        final position = _continuousController.position;
        final target =
            (position.pixels + (scene.dy * scale + y - center.dy) / scale)
                .clamp(position.minScrollExtent, position.maxScrollExtent)
                .toDouble();
        _jumpContinuous(target);
      }
    });
  }

  void _jumpContinuous(double target) {
    final position = _continuousController.position;
    if ((target - position.pixels).abs() <= .5) return;
    _restoringScroll = true;
    try {
      position.jumpTo(target);
    } finally {
      _restoringScroll = false;
    }
  }

  void _focusImage(PointerDownEvent event) {
    if (_annotationMode || event.buttons != kPrimaryButton) return;
    if (_canTapForFocusMode &&
        _isControlTapZone(
          event.localPosition,
          includeEdges: event.kind == PointerDeviceKind.mouse,
        )) {
      return;
    }
    final pages = _layout == ReaderLayout.continuous
        ? [_closestContinuousPage(event.position)]
        : _pagesFor(_page);
    for (final page in pages) {
      final image = _geometryFor(page);
      if (image == null || !image.globalBounds.contains(event.position)) {
        continue;
      }
      _pendingAnchor = null;
      _heldAnchor = (
        page: page,
        id: _pageIdAt(page),
        point: image.pointAt(event.position),
      );
      if (_usesSpreads && page != _page) {
        setState(() => _page = page);
        if (_lookupOnly) widget.onLookupPageChanged?.call();
      }
      return;
    }
  }

  Future<Object?> _nativeNavigator(
    List<ReaderNavigatorAnnotation> annotations,
    Set<PageId> visiblePages,
    ValueNotifier<_NavigatorChapters> chapters,
    Future<void> Function() retryChapters,
  ) async {
    final currentPage = _page;
    Map<String, Object?> chapterFields({bool updating = false}) {
      final entries = chapters.value.entries;
      final active = readerChapterIndexForPage(entries, currentPage);
      return {
        'chapters': [
          for (final (index, chapter) in entries.indexed)
            {
              'title': chapter.title,
              'page': chapter.pageIndex,
              if (index == active) 'selected': true,
            },
        ],
        if (updating || chapters.value.status != null)
          'chaptersStatus': chapters.value.status,
        if (updating || chapters.value.canRetry)
          'retryChaptersAction': chapters.value.canRetry
              ? _retryChaptersAction
              : null,
      };
    }

    final notes = <Map<String, Object?>>[];
    final bookmarks = <Map<String, Object?>>[];
    final rowById = <AnnotationId, Map<String, Object?>>{};
    for (final (index, item) in annotations.indexed) {
      final list = item.annotation.kind == AnnotationKind.bookmark
          ? bookmarks
          : notes;
      final row = {
        'title': item.title,
        'page': item.pageIndex,
        'detail': item.detail,
        'action': '$_annotationActionPrefix$index',
      };
      rowById[item.annotation.id] = row;
      list.add(row);
    }
    final scopes = ReaderNavigatorNotes(
      annotations,
      currentDocument: widget.document.id,
      visiblePages: visiblePages,
    );
    final panel = CNNativePanel(
      title: _navigatorTitle,
      glassBackground: true,
      dismissOnOutsideClick: true,
      items: [
        {
          'type': 'navigator',
          'currentPage': currentPage,
          'pageCount': widget.document.pageCount,
          ...chapterFields(),
          'notes': notes,
          'bookmarks': bookmarks,
          'initialNoteScope': scopes.initialScope.index,
          'noteScopes': [
            for (final scope in ReaderNavigatorScope.values)
              {
                'label': scopes.label(scope),
                'emptyLabel': scope.emptyLabel,
                'items': [
                  for (final item in scopes.forScope(scope))
                    rowById[item.annotation.id]!,
                ],
              },
          ],
          if (widget.onEditDocument != null)
            'editorialAction': _nativeEditorialDestination,
        },
      ],
      onAction: (id, _) async {
        if (id == _retryChaptersAction) await retryChapters();
      },
    );
    void updateChapters() {
      unawaited(
        panel.update([
          {...panel.items.single, ...chapterFields(updating: true)},
        ]),
      );
    }

    chapters.addListener(updateChapters);
    final String? result;
    try {
      result = await _showNativePanel(panel);
    } finally {
      chapters.removeListener(updateChapters);
    }
    if (result == null) return null;
    if (result == _nativeEditorialDestination) {
      return ReaderNavigatorAction.editDocument;
    }
    if (!result.startsWith(_annotationActionPrefix))
      return int.tryParse(result);
    final index = int.tryParse(
      result.substring(_annotationActionPrefix.length),
    );
    return index != null && index >= 0 && index < annotations.length
        ? annotations[index].annotation
        : null;
  }

  void _setReadingBrightness(double value, {bool save = true}) {
    final next = value.clamp(.2, 1.0);
    if (_brightness != next) {
      _brightness = next;
      _brightnessNotifier.value = next;
    }
    _brightnessSaveTimer?.cancel();
    if (save) {
      _brightnessSaveTimer = null;
      _savePreferences();
    } else {
      _brightnessSaveTimer = Timer(const Duration(milliseconds: 120), () {
        _brightnessSaveTimer = null;
        if (mounted) _savePreferences();
      });
    }
  }

  void _flushBrightnessSave([ComicReaderScreen? previous]) {
    final timer = _brightnessSaveTimer;
    if (timer == null) return;
    timer.cancel();
    _brightnessSaveTimer = null;
    (previous ?? widget).onPreferencesChanged?.call(_preferences);
  }

  void _setReadingTone(ReaderTone tone) {
    if (_tone == tone) return;
    setState(() {
      _stopPageTurn();
      _tone = tone;
    });
    _savePreferences();
  }

  ReaderLinePainter? _linePainter;
  bool _loadingLineEnhancementShader = false;

  void _setLineEnhancement(ReaderLineEnhancement enhancement) {
    if (_lineEnhancement == enhancement) return;
    setState(() {
      _stopPageTurn();
      _lineEnhancement = enhancement;
      _ensureLineEnhancementShader();
    });
    _savePreferences();
  }

  void _ensureLineEnhancementShader() {
    if (_lineEnhancement == ReaderLineEnhancement.off) {
      _linePainter?.dispose();
      _linePainter = null;
      return;
    }
    if (_linePainter != null || _loadingLineEnhancementShader) return;
    _loadingLineEnhancementShader = true;
    unawaited(_loadLineEnhancementShader());
  }

  Future<void> _loadLineEnhancementShader() async {
    final painter = await ReaderLinePainter.load();
    _loadingLineEnhancementShader = false;
    if (!mounted ||
        _lineEnhancement == ReaderLineEnhancement.off ||
        _leavingReader) {
      painter?.dispose();
      return;
    }
    if (painter != null) {
      setState(() => _linePainter = painter);
    } else {
      cnShowNotice(context, CNNotice(title: tr('线条增强暂时不可用')));
    }
  }

  final _superResolution = ReaderSuperResolutionController();

  void _superResolutionChanged() {
    if (mounted && !_leavingReader) setState(() {});
  }

  void _setSuperResolutionEnabled(bool enabled) {
    _superResolution.setEnabled(enabled);
    if (enabled) _refreshSuperResolution();
  }

  void _refreshSuperResolution() {
    if (!_superResolution.enabled ||
        !mounted ||
        !_applicationActive ||
        _volumeBusy ||
        _leavingReader) {
      return;
    }
    final pages = _layout == ReaderLayout.continuous
        ? [_page]
        : _pagesFor(_page);
    final targets = <ReaderSuperResolutionPage>[
      for (final page in pages)
        if (_pageCache.cachedPage(page) case final bytes?)
          (page: page, bytes: bytes),
    ];
    if (targets.isEmpty) return;
    final next = _layout != ReaderLayout.continuous && targets.length == 1
        ? _dragDestination(true)?.page
        : null;
    if (next != null && next != _page) {
      for (final warmed in _warmedPages) {
        if (warmed.page != next) continue;
        targets.add((page: next, bytes: warmed.bytes));
        break;
      }
    }
    _superResolution.setTargets(targets);
  }

  Future<void> _installSuperResolution() async {
    try {
      await _superResolution.install();
      if (mounted && !_leavingReader) _setSuperResolutionEnabled(true);
    } catch (_) {
      if (mounted && !_leavingReader) {
        cnShowNotice(
          context,
          CNNotice(title: tr('超分模型下载或准备失败，请重试。'), kind: CNNoticeKind.error),
        );
      }
    }
  }

  Future<void> _removeSuperResolution() async {
    try {
      await _superResolution.remove();
    } catch (_) {
      if (mounted && !_leavingReader) {
        cnShowNotice(
          context,
          CNNotice(title: tr('超分模型未能移除，请重试。'), kind: CNNoticeKind.error),
        );
      }
    }
  }

  ColorFilter? get _toneFilter => switch (_tone) {
    ReaderTone.original => null,
    ReaderTone.paper => const ColorFilter.matrix([
      0.96,
      0,
      0,
      0,
      6,
      0,
      0.91,
      0,
      0,
      5,
      0,
      0,
      0.83,
      0,
      3,
      0,
      0,
      0,
      1,
      0,
    ]),
    ReaderTone.kindle => const ColorFilter.matrix([
      0.205,
      0.689,
      0.070,
      0,
      8,
      0.203,
      0.682,
      0.069,
      0,
      7,
      0.195,
      0.656,
      0.066,
      0,
      6,
      0,
      0,
      0,
      1,
      0,
    ]),
  };

  Widget _tonePage(Widget page) => switch (_toneFilter) {
    final filter? => ColorFiltered(colorFilter: filter, child: page),
    null => page,
  };

  Widget _toneChoices() {
    final palette = CNPalette.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final tone in ReaderTone.values)
          ChoiceChip(
            avatar: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: switch (tone) {
                  ReaderTone.original => Colors.white,
                  ReaderTone.paper => const Color(0xFFFAEDD7),
                  ReaderTone.kindle => const Color(0xFFFEFAF0),
                },
                border: Border.all(
                  color: palette.separator.withValues(alpha: .9),
                  width: 1,
                ),
              ),
              child: const SizedBox.square(dimension: 14),
            ),
            label: Text(tone.label),
            selected: _tone == tone,
            showCheckmark: false,
            onSelected: (_) => _setReadingTone(tone),
          ),
      ],
    );
  }

  Widget _readingBrightnessSlider() => ValueListenableBuilder<double>(
    valueListenable: _brightnessNotifier,
    builder: (context, brightness, _) => readerSliderOverlay(
      Slider(
        value: brightness,
        min: .2,
        max: 1,
        divisions: 16,
        label: '${(brightness * 100).round()}%',
        onChanged: (value) => _setReadingBrightness(value, save: false),
        onChangeEnd: (_) => _flushBrightnessSave(),
      ),
    ),
  );

  Future<T?> _showReaderDialog<T>(WidgetBuilder builder) =>
      CNModalActivity.during(() async {
        final navigator = Navigator.of(context, rootNavigator: true);
        final route = DialogRoute<T>(
          context: context,
          builder: builder,
          barrierColor: Colors.black26,
          themes: InheritedTheme.capture(from: context, to: navigator.context),
        );
        unawaited(navigator.push(route));
        // Resolve after transition disposal, including when the window closes.
        return route.completed;
      });

  Widget _readerControlPanel({
    required Key key,
    required String title,
    required BuildContext dialogContext,
    Widget? secondaryAction,
    required List<Widget> children,
  }) => CNDialog(
    key: key,
    maxWidth: 480,
    title: Text(title),
    content: Material(
      type: MaterialType.transparency,
      child: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
    actions: [
      ?secondaryAction,
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: Text(tr('完成')),
      ),
    ],
  );

  Widget _controlHeading(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    ),
  );

  Widget _controlChoice<T extends Object>({
    Key? key,
    required String title,
    required List<T> values,
    required T selected,
    required String Function(T) label,
    required ValueChanged<T>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title),
        const SizedBox(height: 6),
        CNSegmentedButton<T>(
          key: key,
          segments: [
            for (final value in values)
              ButtonSegment(
                value: value,
                label: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: _usesTouchLayout ? 34 : 0,
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(label(value)),
                  ),
                ),
              ),
          ],
          selected: {selected},
          onSelectionChanged: onChanged == null
              ? null
              : (values) => onChanged(values.single),
        ),
      ],
    ),
  );

  Widget _controlSwitch(
    String title,
    bool value,
    ValueChanged<bool> changed, {
    String? subtitle,
  }) => CNSwitchListTile(
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    contentPadding: EdgeInsets.zero,
    value: value,
    onChanged: changed,
  );

  Widget _controlAction(String title, VoidCallback? action, {String? value}) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (value != null) ...[Text(value), const SizedBox(width: 8)],
            const Icon(CupertinoIcons.chevron_forward, size: 14),
          ],
        ),
        enabled: action != null,
        onTap: action,
      );

  Future<void> _openReadingSettings() async {
    var showShortcuts = false;
    final destination = await _showReaderDialog<_ReaderPanelDestination>(
      (_) => StatefulBuilder(
        builder: (context, refresh) {
          void change(VoidCallback update) {
            _changeDisplay(update);
            refresh(() {});
          }

          final toggleShortcuts = TextButton.icon(
            key: const ValueKey('reader-toggle-shortcuts'),
            icon: Icon(
              showShortcuts ? CupertinoIcons.book : Icons.keyboard_outlined,
              size: 17,
            ),
            label: Text(showShortcuts ? tr('阅读') : tr('快捷键')),
            onPressed: () => refresh(() => showShortcuts = !showShortcuts),
          );
          if (showShortcuts) {
            return _readerControlPanel(
              key: const ValueKey('reader-shortcuts-panel'),
              title: tr('阅读快捷键'),
              dialogContext: context,
              secondaryAction: toggleShortcuts,
              children: [
                ReaderShortcutHints(
                  bindings: _keys,
                  canAnnotate: _canCapture && widget.createAnnotation != null,
                  canTranslate:
                      _canCapture &&
                      _translationEnabled &&
                      widget.onTranslate != null,
                  canMarkChapter: _canMarkChapter,
                ),
              ],
            );
          }
          return _readerControlPanel(
            key: const ValueKey('reader-reading-panel'),
            title: tr('阅读'),
            dialogContext: context,
            secondaryAction: toggleShortcuts,
            children: [
              _controlHeading(context, tr('阅读预设')),
              Wrap(
                spacing: 8,
                runSpacing: 2,
                children: [
                  for (final preset in ReaderPreset.values)
                    ChoiceChip(
                      label: Text(preset.label),
                      tooltip: preset.description,
                      selected: preset.matches(_preferences),
                      onSelected: (_) {
                        _selectPreset(preset);
                        refresh(() {});
                      },
                    ),
                ],
              ),
              _controlChoice(
                title: tr('翻页方式'),
                values: ReaderLayout.values,
                selected: _layout,
                label: (value) => switch (value) {
                  ReaderLayout.horizontal => tr('水平翻页'),
                  ReaderLayout.vertical => tr('垂直翻页'),
                  ReaderLayout.continuous => tr('连续滚动'),
                },
                onChanged: (value) => change(() => _layout = value),
              ),
              _controlChoice(
                title: tr('阅读方向'),
                values: ComicReadingDirection.values,
                selected: _direction,
                label: (value) => value == ComicReadingDirection.leftToRight
                    ? tr('从左向右')
                    : tr('从右向左'),
                onChanged: (value) => change(() => _direction = value),
              ),
              if (_layout != ReaderLayout.continuous)
                _controlChoice(
                  title: tr('页面显示'),
                  values: const [false, true],
                  selected: _doublePage,
                  label: (value) => value ? tr('双页') : tr('单页'),
                  onChanged: (value) => change(() => _doublePage = value),
                ),
              if (_hasScreenImages)
                _controlChoice(
                  key: const ValueKey('reader-online-quality'),
                  title: tr('在线画质（仅本卷）'),
                  values: _ArchiveQuality.values,
                  selected: _quality,
                  label: (value) => value.label,
                  onChanged: (value) {
                    setState(() => _quality = value);
                    _syncScreenImages();
                    refresh(() {});
                  },
                ),
              if (_layout != ReaderLayout.continuous) ...[
                _controlChoice<ReaderTurnEffect>(
                  title: tr('翻页动画'),
                  values: ReaderTurnEffect.values,
                  selected: _turnEffect,
                  label: (value) => value.label,
                  onChanged: (value) {
                    _stopPageTurn();
                    setState(() => _turnEffect = value);
                    _savePreferences();
                    refresh(() {});
                  },
                ),
                Text(
                  _reducePageMotion
                      ? tr('系统已启用减少动态效果。')
                      : _turnEffect.description,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (widget.continueOnEndTurnPreference case final preference?)
                _controlSwitch(
                  continueOnLocalVolumeEndTurnLabel,
                  preference.read(),
                  (value) {
                    preference.write(value);
                    refresh(() {});
                  },
                ),
              const Divider(height: 28),
              _controlHeading(context, tr('跨页设置')),
              if (_usesSpreads) ...[
                _controlSwitch(
                  tr('双页时封面独立'),
                  _coverAlone,
                  (value) => change(() => _coverAlone = value),
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: _spreadStart(_page) > 0
                          ? () => change(() => _shiftPair(-1))
                          : null,
                      child: Text(tr('双页配对前移一页')),
                    ),
                    TextButton(
                      onPressed:
                          _spreadStart(_page) + 1 < widget.document.pageCount
                          ? () => change(() => _shiftPair(1))
                          : null,
                      child: Text(tr('双页配对后移一页')),
                    ),
                  ],
                ),
              ],
              if (_layout != ReaderLayout.continuous) ...[
                _controlSwitch(
                  tr('宽页分半阅读'),
                  _splitWidePages,
                  (value) => change(() => _splitWidePages = value),
                  subtitle: _usesSpreads ? tr('双页模式整页显示，切回单页后应用此设置') : null,
                ),
                if (_splitWidePages)
                  _controlSwitch(
                    tr('调换宽页两半顺序'),
                    _swapSplitHalves,
                    (value) => change(() => _swapSplitHalves = value),
                  ),
              ],
              _controlAction(
                tr('跨页白缝…'),
                _canCapture && !_annotationMode
                    ? () =>
                          Navigator.pop(context, _ReaderPanelDestination.gutter)
                    : null,
                value: _gutterMode.label,
              ),
              if (widget.onSetDefaults != null ||
                  widget.onResetPreferences != null) ...[
                const Divider(height: 28),
                _controlHeading(context, tr('偏好保存范围')),
                if (widget.onPreferencesChanged != null)
                  Text(tr('阅读调整自动应用于当前系列。')),
                Wrap(
                  children: [
                    if (widget.onSetDefaults != null)
                      TextButton(
                        onPressed: () => Navigator.pop(
                          context,
                          _ReaderPanelDestination.setDefaults,
                        ),
                        child: Text(tr('设为全局默认')),
                      ),
                    if (widget.onResetPreferences != null)
                      TextButton(
                        onPressed: () {
                          final defaults = widget.onResetPreferences?.call();
                          if (defaults == null) return;
                          _changeDisplay(
                            () => _applyPreferences(defaults),
                            savePreferences: false,
                          );
                          refresh(() {});
                        },
                        child: Text(tr('本系列恢复继承设置')),
                      ),
                  ],
                ),
              ],
              if (widget.onTranslate != null) ...[
                const Divider(height: 28),
                _controlAction(
                  tr('日文阅读辅助…'),
                  _canCapture
                      ? () => Navigator.pop(
                          context,
                          _ReaderPanelDestination.translation,
                        )
                      : null,
                ),
              ],
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    switch (destination) {
      case _ReaderPanelDestination.gutter:
        await _openGutterTools();
      case _ReaderPanelDestination.setDefaults:
        widget.onSetDefaults?.call(_preferences);
      case _ReaderPanelDestination.translation:
        await _openTranslationTools();
      case null:
        break;
    }
    if (mounted) _focusNode.requestFocus();
  }

  bool _pictureToolsOpen = false;

  void _setPictureToolsOpen(bool open) {
    if (_pictureToolsOpen == open || (open && _leavingReader)) return;
    _preservePosition();
    _stopPageTurn();
    _cancelReturnHomeGesture(immediately: true);
    setState(() => _pictureToolsOpen = open);
    if (_isZoomed) _schedulePageDetail();
    if (!open) _focusNode.requestFocus();
  }

  Widget _dockPictureTools(
    Widget reader, {
    required double toolbarInset,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      // A smaller canvas while comparing picture settings can use the same
      // decoded image. Keep real window resizes in the decode recipe.
      _decodeViewportSize = constraints.biggest;
      final atRight = constraints.maxWidth >= 680;
      final extent = !_pictureToolsOpen
          ? 0.0
          : atRight
          ? (constraints.maxWidth * .29).clamp(260.0, 330.0)
          : (constraints.maxHeight * .46).clamp(0.0, 340.0);
      return Stack(
        fit: StackFit.expand,
        children: [
          // This child retains its scroll position and zoom when the dock opens.
          Positioned.fill(
            right: atRight ? extent : 0,
            bottom: atRight ? 0 : extent,
            child: reader,
          ),
          if (_pictureToolsOpen)
            Positioned(
              right: 0,
              bottom: 0,
              top: atRight ? 0 : null,
              left: atRight ? null : 0,
              width: atRight ? extent : null,
              height: atRight ? null : extent,
              child: _pictureToolsPanel(
                context,
                atRight: atRight,
                toolbarInset: toolbarInset,
              ),
            ),
        ],
      );
    },
  );

  Widget _pictureToolsPanel(
    BuildContext context, {
    required bool atRight,
    required double toolbarInset,
  }) {
    final palette = CNPalette.of(context);
    final divider = BorderSide(color: palette.separator);
    return Material(
      key: const ValueKey('reader-picture-panel'),
      color: palette.surfaceElevated,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            left: atRight ? divider : BorderSide.none,
            top: atRight ? BorderSide.none : divider,
          ),
        ),
        child: SafeArea(
          top: atRight,
          left: !atRight,
          minimum: EdgeInsets.only(top: atRight ? toolbarInset : 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          tr('画面'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _setPictureToolsOpen(false),
                      child: Text(tr('完成')),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.separator),
              Expanded(
                child: IgnorePointer(
                  ignoring: _volumeBusy,
                  child: ExcludeFocus(
                    excluding: _volumeBusy,
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _pictureControls(context),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _pictureControls(BuildContext context) => [
    _controlChoice(
      key: const ValueKey('reader-line-enhancement'),
      title: tr('线条增强'),
      values: ReaderLineEnhancement.values,
      selected: _lineEnhancement,
      label: (value) => value.label,
      onChanged: _setLineEnhancement,
    ),
    if (_superResolution.status != ReaderSuperResolutionStatus.unavailable)
      ..._superResolutionControls(context),
    _controlChoice<ReaderFit>(
      title: tr('页面适配'),
      values: ReaderFit.values,
      selected: _fit,
      label: (value) => value.label,
      onChanged: (fit) => _changeDisplay(() => _fit = fit),
    ),
    if (_layout == ReaderLayout.continuous)
      Text(
        tr('连续滚动适合宽度，选择将在翻页模式中生效。'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ValueListenableBuilder<double>(
      valueListenable: _zoomScaleNotifier,
      builder: (context, zoomScale, _) => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(tr('缩放')),
          const SizedBox(width: 8),
          IconButton(
            tooltip: tr('缩小'),
            onPressed: zoomScale <= ReaderZoom.min
                ? null
                : () => _zoom(zoomScale / ReaderZoom.step),
            icon: const CNSystemSymbol(
              'minus.magnifyingglass',
              fallback: CupertinoIcons.zoom_out,
              size: 18,
            ),
          ),
          Text('${(zoomScale * 100).round()}%'),
          IconButton(
            tooltip: tr('放大'),
            onPressed: zoomScale >= ReaderZoom.max
                ? null
                : () => _zoom(zoomScale * ReaderZoom.step),
            icon: const CNSystemSymbol(
              'plus.magnifyingglass',
              fallback: CupertinoIcons.zoom_in,
              size: 18,
            ),
          ),
          TextButton(
            onPressed: zoomScale <= ReaderZoom.min ? null : () => _zoom(1),
            child: Text(tr('重置缩放')),
          ),
        ],
      ),
    ),
    const Divider(height: 20),
    ValueListenableBuilder<double>(
      valueListenable: _brightnessNotifier,
      builder: (context, brightness, _) => Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(tr('阅读亮度')),
          Text(
            '${(brightness * 100).round()}%',
            key: const ValueKey('reader-brightness-value'),
          ),
          TextButton(
            onPressed: brightness == 1 ? null : () => _setReadingBrightness(1),
            child: Text(tr('恢复 100%')),
          ),
        ],
      ),
    ),
    _readingBrightnessSlider(),
    _controlHeading(context, tr('页面色调')),
    _toneChoices(),
    _controlHeading(context, tr('笔记标注显示')),
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final mode in ReaderAnnotationDisplay.values)
          ChoiceChip(
            key: ValueKey('reader-annotation-display-${mode.name}'),
            label: Text(mode.label),
            selected: _annotationDisplay == mode,
            onSelected: (selected) {
              if (!selected) return;
              setState(() => _annotationDisplay = mode);
              if (widget.onAnnotationDisplayChanged case final change?) {
                change(mode);
              } else {
                _savePreferences();
              }
            },
          ),
      ],
    ),
    const Divider(height: 20),
    _controlHeading(context, trf('旋转当前页 · 第 {_page} 页', {'_page': _page + 1})),
    Wrap(
      spacing: 4,
      runSpacing: 2,
      children: [
        for (final action in _ReaderRotation.values)
          TextButton(
            onPressed:
                _canRotate &&
                    (action != _ReaderRotation.reset ||
                        _rotationFor(_page).quarterTurns != 0)
                ? () => _rotatePage(action, restoreFocus: false)
                : null,
            child: _shortcutCaption(action.label, action.shortcut),
          ),
      ],
    ),
    _controlAction(tr('整页预览…'), () async {
      _setPictureToolsOpen(false);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && !_leavingReader) await _previewCurrentPages();
      if (mounted && !_leavingReader) _focusNode.requestFocus();
    }),
  ];

  List<Widget> _superResolutionControls(BuildContext context) => [
    _controlHeading(context, tr('2× 漫画超分')),
    switch (_superResolution.status) {
      ReaderSuperResolutionStatus.missing => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: _installSuperResolution,
          child: Text(tr('下载模型（约 2.2 MB）')),
        ),
      ),
      ReaderSuperResolutionStatus.installing ||
      ReaderSuperResolutionStatus.removing => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Semantics(
          liveRegion: true,
          child: Text(
            _superResolution.status == ReaderSuperResolutionStatus.installing
                ? tr('正在下载并准备模型…')
                : tr('正在移除模型…'),
          ),
        ),
      ),
      ReaderSuperResolutionStatus.ready => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _controlSwitch(
            tr('启用 2× 超分'),
            _superResolution.enabled,
            _setSuperResolutionEnabled,
            subtitle: _superResolution.processingPage == _page
                ? tr('正在处理当前页…')
                : tr('Waifu2x · 在本机处理低清页面'),
          ),
          TextButton(
            onPressed: _removeSuperResolution,
            child: Text(tr('移除模型')),
          ),
        ],
      ),
      ReaderSuperResolutionStatus.unavailable => const SizedBox.shrink(),
    },
  ];

  void _toggleAnnotationSelection(_ReaderCapture selection) {
    setState(() {
      final wasActive =
          _annotationMode &&
          !_translationSelection &&
          !_translationPickPage &&
          _selectionCapture == selection;
      _translationSelection = false;
      _translationPickPage = false;
      _selectionCapture = selection;
      _annotationMode = !wasActive;
    });
  }

  void _selectCaptureAction(_ReaderCapture action) {
    if (!_canCapture) return;
    switch (action) {
      case _ReaderCapture.quick:
      case _ReaderCapture.region:
      case _ReaderCapture.point:
        _toggleAnnotationSelection(action);
      case _ReaderCapture.page:
        unawaited(_capture(_page, null, kind: AnnotationKind.pageNote));
      case _ReaderCapture.spread:
        unawaited(_captureWholeSpread());
      case _ReaderCapture.bookmark:
        unawaited(_capture(_page, null, kind: AnnotationKind.bookmark));
      case _ReaderCapture.cancel:
        _cancelTranslationSelection();
    }
  }

  Widget _shortcutCaption(String title, ReaderShortcut? action) {
    final binding = action == null ? null : _keys.keysFor(action).firstOrNull;
    if (binding == null) return Text(title);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(title)),
        const SizedBox(width: 8),
        Text(
          describeReaderShortcut(binding),
          style: TextStyle(color: CNPalette.of(context).textSecondary),
        ),
      ],
    );
  }

  bool get _annotationActive =>
      _annotationMode && !_translationSelection && !_translationPickPage;

  List<PopupMenuEntry<_ReaderCapture>> _annotationItems() => [
    for (final action in _ReaderCapture.values)
      if ((action != _ReaderCapture.cancel || _annotationMode) &&
          (action != _ReaderCapture.point ||
              widget.createPointAnnotation != null) &&
          (action != _ReaderCapture.spread || _showsSpreadCapture))
        CNCheckedMenuItem(
          value: action,
          checked: _annotationActive && action == _selectionCapture,
          child: _shortcutCaption(action.label, action.shortcut),
        ),
  ];

  Widget _annotationMenu(ButtonStyle? toolbarButton, double iconSize) {
    final accent = _annotationActive ? CNPalette.of(context).accent : null;
    final activeStyle = _annotationActive
        ? (toolbarButton ?? const ButtonStyle()).copyWith(
            backgroundColor: WidgetStatePropertyAll(
              CNPalette.of(context).accent.withValues(alpha: .16),
            ),
            foregroundColor: WidgetStatePropertyAll(accent),
          )
        : toolbarButton;
    if (widget.createAnnotation == null) {
      return IconButton(
        tooltip: _annotationActive ? tr('退出批注模式') : tr('选择区域添加批注'),
        onPressed: _canCapture
            ? () => _toggleAnnotationSelection(_ReaderCapture.region)
            : null,
        color: accent,
        style: activeStyle,
        icon: CNSystemSymbol(
          'pencil',
          fallback: CupertinoIcons.pencil,
          size: iconSize,
          color: toolbarButton == null ? null : accent,
        ),
      );
    }
    return CNPopupMenuButton<_ReaderCapture>(
      tooltip: tr('添加笔记'),
      enabled: _canCapture,
      style: activeStyle,
      padding: activeStyle == null ? const EdgeInsets.all(8) : EdgeInsets.zero,
      icon: CNSystemSymbol(
        'pencil',
        fallback: CupertinoIcons.pencil,
        size: iconSize,
        color: accent,
      ),
      itemBuilder: (_) => _annotationItems(),
      onSelected: _selectCaptureAction,
    );
  }

  bool get _hasAnnotationEntry =>
      widget.createAnnotation != null || widget.onRegionCreated != null;

  Future<void> _openPhoneCaptureMenu() async {
    if (!_canCapture || _leavingReader || !_hasAnnotationEntry) return;
    if (widget.createAnnotation == null) {
      _toggleAnnotationSelection(_ReaderCapture.region);
      return;
    }
    final action = await cnShowMenu<_ReaderCapture>(
      context: context,
      semanticLabel: tr('笔记与书签'),
      items: _annotationItems(),
    );
    if (mounted && !_leavingReader && action != null) {
      _selectCaptureAction(action);
    }
  }

  Widget _phoneReaderMenu() => CNPopupMenuButton<VoidCallback>(
    key: _shareButtonKey,
    tooltip: tr('更多阅读操作'),
    enabled: !_volumeBusy && !_leavingReader,
    padding: EdgeInsets.zero,
    icon: CNSystemSymbol(
      'ellipsis',
      fallback: CupertinoIcons.ellipsis,
      size: 22,
      color: _annotationActive ? CNPalette.of(context).accent : null,
    ),
    itemBuilder: (_) => [
      if (_hasAnnotationEntry)
        PopupMenuItem(
          enabled: _canCapture,
          value: _openPhoneCaptureMenu,
          child: Text(
            widget.createAnnotation != null
                ? tr('笔记与书签…')
                : _annotationActive
                ? tr('退出批注模式')
                : tr('选择区域添加批注'),
          ),
        ),
      if (widget.onDownloadChapter case final download?)
        PopupMenuItem(value: download, child: Text(tr('下载本章'))),
      if (widget.onMarkChapter != null)
        PopupMenuItem(
          value: _markChapter,
          enabled: _canMarkChapter,
          child: Text(tr('标记为章节')),
        ),
      if (widget.onTranslate != null)
        PopupMenuItem(
          enabled: _canCapture,
          value: _openTranslationTools,
          child: Text(tr('日文阅读辅助…')),
        ),
      if (_supportsNativeSharing)
        PopupMenuItem(
          enabled: !_sharingPage,
          value: _openPhoneShareMenu,
          child: Text(tr('分享与导出…')),
        ),
      if (widget.onChooseVolume != null ||
          widget.onPreviousVolume != null ||
          widget.onNextVolume != null)
        const PopupMenuDivider(height: 8),
      if (widget.onChooseVolume case final choose?)
        PopupMenuItem(
          enabled: _canChangeVolume,
          value: choose,
          child: Text(tr('选择卷册…')),
        ),
      if (widget.onPreviousVolume case final previous?)
        PopupMenuItem(
          enabled: _canChangeVolume,
          value: previous,
          child: Text(tr('上一卷')),
        ),
      if (widget.onNextVolume case final next?)
        PopupMenuItem(
          enabled: _canChangeVolume,
          value: next,
          child: Text(tr('下一卷')),
        ),
    ],
    onSelected: (action) {
      if (!_volumeBusy && !_leavingReader) action();
    },
  );

  ({ReaderLayout layout, Offset start, Offset pan, bool previewing})?
  _trackpadTurn;
  static const _returnHomeThreshold = 80.0;
  late final AnimationController _returnHomePull;
  ReaderLayout? _returnHomeLayout;
  bool _returnHomeAllowsInactive = false;
  bool _returnHomePullsDown = true;
  final _returnHomeDirectionLocked = ValueNotifier(false);
  bool _returnHomeCompleting = false;
  int? _touchReturnHomePointer;
  StreamSubscription<Object?>? _trackpadSubscription;
  static const _trackpadChannel = OptionalMethodChannel(
    'comicnotes/reader-gestures',
  );
  static Future<bool?>? _trackpadBridgeActivation;
  static bool _hasNativeTrackpadPaging = false;
  static final StreamController<Object?> _trackpadEvents =
      StreamController<Object?>.broadcast(
        onListen: () {
          _trackpadChannel.setMethodCallHandler((call) async {
            if (call.method == 'gesture') _trackpadEvents.add(call.arguments);
          });
          final activation = _trackpadChannel.invokeMethod<bool>(
            'setListening',
            true,
          );
          _trackpadBridgeActivation = activation;
          unawaited(
            activation.then((available) {
              if (identical(_trackpadBridgeActivation, activation)) {
                _hasNativeTrackpadPaging = available == true;
              }
            }),
          );
        },
        onCancel: () {
          _trackpadBridgeActivation = null;
          _hasNativeTrackpadPaging = false;
          _trackpadChannel.setMethodCallHandler(null);
          unawaited(_trackpadChannel.invokeMethod<void>('setListening', false));
        },
      );

  bool _canNavigateWithPanGesture({bool allowInactive = false}) =>
      mounted &&
      (_applicationActive ||
          (allowInactive &&
              _isNativeMacOS &&
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.inactive)) &&
      !_readerInteractionBlocked &&
      !_openingPagePending &&
      !_fullscreen._opening &&
      !_isZoomed &&
      _scrubPage == null &&
      !_textInputFocused &&
      ModalRoute.isCurrentOf(context) != false;

  // AppKit gestures bypass Flutter's pointer dispatch. Use the rendered
  // bubble hit area so a collapsed pill only blocks gestures over the pill.
  bool _hitsTranslationBubble(RenderBox viewport, Offset local) {
    if (_translationOverlays.isEmpty) return false;
    final hit = BoxHitTestResult();
    viewport.hitTest(hit, position: local);
    return hit.path.any((entry) {
      final target = entry.target;
      return target is RenderMetaData &&
          target.metaData == ReaderTranslationOverlay;
    });
  }

  void _handleNativeTrackpadGesture(Object? event) {
    if (event case {'phase': 'began', 'x': final num x, 'y': final num y}) {
      if (_returnHomeCompleting) return;
      _cancelTrackpadPaging();
      _cancelReturnHomeGesture(immediately: true);
      if (_pointersDown.isNotEmpty) return;
      final data = event as Map;
      final windowIsKey = data['windowKey'] != false;
      final trackpad = data['trackpad'];
      // AppKit can deliver a new trackpad scroll directly to the visible
      // reader before the window has keyboard focus.
      final allowInactive = !windowIsKey && trackpad == true;
      final canReturn =
          widget._returnAction != null &&
          (windowIsKey || allowInactive) &&
          trackpad != false &&
          _canNavigateWithPanGesture(allowInactive: allowInactive);
      final canTurn =
          windowIsKey &&
          _hasNativeTrackpadPaging &&
          _layout != ReaderLayout.continuous &&
          _canNavigateWithPanGesture();
      if (!canReturn && !canTurn) return;
      final box = _viewportBox;
      final point = Offset(x.toDouble(), y.toDouble());
      if (box == null) return;
      final local = box.globalToLocal(point);
      if ((Offset.zero & box.size).contains(local) &&
          !_hitsTranslationBubble(box, local)) {
        if (canTurn) _startTrackpadPaging(local);
        if (canReturn) _startReturnHomeGesture(allowInactive: allowInactive);
      }
      return;
    }
    final gestureLayout = _returnHomeLayout ?? _trackpadTurn?.layout;
    if (gestureLayout == null) return;
    if (gestureLayout != _layout ||
        _pointersDown.isNotEmpty ||
        !_canNavigateWithPanGesture(allowInactive: _returnHomeAllowsInactive)) {
      _cancelTrackpadPaging();
      _cancelReturnHomeGesture();
      return;
    }
    switch (event) {
      case {'phase': 'changed', 'dx': final num dx, 'dy': final num dy}:
        final pan = Offset(dx.toDouble(), dy.toDouble());
        if (_returnHomeLayout != null) _updateReturnHomeGesture(pan);
        _updateTrackpadPaging(pan);
      case {'phase': 'ended'}:
        if (_returnHomeLayout != null) _finishReturnHomeGesture();
        _finishTrackpadPaging();
      case {'phase': 'cancelled'}:
        _cancelTrackpadPaging();
        _cancelReturnHomeGesture();
    }
  }

  void _startReturnHomeGesture({bool allowInactive = false}) {
    _returnHomeLayout = _layout;
    _returnHomeAllowsInactive = allowInactive;
    _returnHomePullsDown = _layout == ReaderLayout.horizontal;
  }

  void _updateTouchReturnHome(PointerMoveEvent event, Offset start) {
    if (event.pointer != _touchReturnHomePointer) return;
    if (_rawPageTurnActive || !_canNavigateWithPanGesture()) {
      _cancelReturnHomeGesture();
      return;
    }
    _updateReturnHomeGesture(event.localPosition - start);
    if (_returnHomeDirectionLocked.value) _cancelRawPageTurn();
  }

  void _updateReturnHomeGesture(Offset delta) {
    final distance = _returnHomePullsDown ? delta.dy : delta.dx;
    final cross = (_returnHomePullsDown ? delta.dx : delta.dy).abs();
    if (!distance.isFinite || !cross.isFinite) return;
    if (!_returnHomeDirectionLocked.value) {
      if (distance <= -36 || (cross >= 36 && cross > distance.abs() * 1.5)) {
        _cancelReturnHomeGesture();
        return;
      }
      // Give a short diagonal or backward start room to settle into the
      // return direction. Only take over paging once the pull is clear.
      if (distance < 8 || distance < cross * 1.25) {
        if (_returnHomePull.value != 0) _returnHomePull.value = 0;
        return;
      }
      if (distance >= 24) {
        _returnHomeDirectionLocked.value = true;
        _cancelTrackpadPaging();
      }
    } else if (cross >= 48 && cross > distance.abs() * 1.8) {
      _cancelReturnHomeGesture();
      return;
    }
    final overshoot = math.max(0.0, distance - _returnHomeThreshold);
    final offset =
        distance.clamp(0.0, _returnHomeThreshold) +
        math.min(overshoot * .32, 60);
    if (_returnHomePull.value != offset) _returnHomePull.value = offset;
  }

  void _finishReturnHomeGesture() {
    final returnHome = widget._returnAction;
    final allowInactive = _returnHomeAllowsInactive;
    _touchReturnHomePointer = null;
    if (returnHome != null &&
        _canNavigateWithPanGesture(allowInactive: allowInactive) &&
        _returnHomePull.value >= _returnHomeThreshold) {
      _returnHomeLayout = null;
      _returnHomeAllowsInactive = false;
      _returnHomeDirectionLocked.value = false;
      unawaited(
        _completeReturnHomeGesture(returnHome, allowInactive: allowInactive),
      );
    } else {
      _cancelReturnHomeGesture();
    }
  }

  void _cancelReturnHomeGesture({bool immediately = false}) {
    _touchReturnHomePointer = null;
    _returnHomeLayout = null;
    _returnHomeAllowsInactive = false;
    _returnHomeDirectionLocked.value = false;
    _returnHomeCompleting = false;
    if (_returnHomePull.value == 0) return;
    if (immediately || MediaQuery.disableAnimationsOf(context)) {
      _returnHomePull.value = 0;
    } else {
      _returnHomePull.animateTo(
        0,
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _completeReturnHomeGesture(
    VoidCallback returnHome, {
    required bool allowInactive,
  }) async {
    _returnHomeCompleting = true;
    try {
      if (!MediaQuery.disableAnimationsOf(context)) {
        await _returnHomePull
            .animateTo(
              _returnHomeThreshold + 76,
              duration: const Duration(milliseconds: 135),
              curve: Curves.easeInCubic,
            )
            .orCancel;
      }
      if (_pointersDown.isEmpty &&
          _canNavigateWithPanGesture(allowInactive: allowInactive)) {
        await _closeReader(onClose: returnHome);
      }
    } on TickerCanceled {
      return;
    } finally {
      if (mounted && !_leavingReader && _returnHomeCompleting) {
        _cancelReturnHomeGesture();
      }
    }
  }

  Widget _returnHomeTransition(Widget child) => AnimatedBuilder(
    animation: _returnHomePull,
    child: child,
    builder: (context, child) {
      final distance = _returnHomePull.value;
      final down = _returnHomePullsDown;
      return ClipRect(
        clipBehavior: distance > 0 ? Clip.hardEdge : Clip.none,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (distance > 0)
              _ReturnHomeIndicator(
                down: down,
                distance: distance,
                progress: (distance / _returnHomeThreshold).clamp(0, 1),
                returnsHome: widget.onReturnHome != null,
              ),
            Transform.translate(
              key: const ValueKey('reader-return-surface'),
              offset: down ? Offset(0, distance) : Offset(distance, 0),
              transformHitTests: false,
              child: child,
            ),
          ],
        ),
      );
    },
  );

  void _trackpadStart(PointerPanZoomStartEvent event) {
    // The AppKit bridge captures deltas on began/ended and normalizes natural
    // scrolling. Leave pinch and continuous scrolling on Flutter's events.
    if (_hasNativeTrackpadPaging) return;
    _cancelTrackpadPaging();
    if (_claimedOverlayPointers.contains(event.pointer)) return;
    if (_pointersDown.isEmpty &&
        !_returnHomeDirectionLocked.value &&
        _canNavigateWithPanGesture() &&
        _layout != ReaderLayout.continuous) {
      _startTrackpadPaging(event.localPosition);
    }
  }

  void _trackpadUpdate(PointerPanZoomUpdateEvent event) {
    if ((event.scale - 1).abs() > .02 || _isZoomed) {
      _cancelTrackpadPaging();
    } else if (!_hasNativeTrackpadPaging) {
      _updateTrackpadPaging(event.pan);
    }
  }

  void _trackpadEnd(PointerPanZoomEndEvent event) {
    if (!_hasNativeTrackpadPaging) _finishTrackpadPaging();
  }

  void _startTrackpadPaging(Offset start) {
    _trackpadTurn = (
      layout: _layout,
      start: start,
      pan: Offset.zero,
      previewing: false,
    );
  }

  void _updateTrackpadPaging(Offset pan) {
    final turn = _trackpadTurn;
    if (turn == null || turn.pan == pan) return;
    if (turn.layout != _layout ||
        _pointersDown.isNotEmpty ||
        !_canNavigateWithPanGesture()) {
      _cancelTrackpadPaging();
      return;
    }
    var previewing = turn.previewing;
    if (!previewing &&
        _effectiveTurnEffect != ReaderTurnEffect.none &&
        ReaderDragTurn.followsAxis(pan, _turnAxis)) {
      if (_interactiveTurnCompletion?.commit == true) _settleInteractiveTurn();
      final forward = _trackpadForward(pan);
      if (_dragDestination(forward) != null ||
          (forward && _atLastStep && _hasVolumeEnd)) {
        previewing = _beginInteractiveTurn(turn.start);
      }
    }
    _trackpadTurn = (
      layout: turn.layout,
      start: turn.start,
      pan: pan,
      previewing: previewing,
    );
    if (previewing) _updateInteractiveTurnAt(pan);
  }

  void _cancelTrackpadPaging() {
    final turn = _trackpadTurn;
    _trackpadTurn = null;
    if (turn?.previewing == true) {
      unawaited(_finishInteractiveTurn(commit: false));
    }
  }

  bool _trackpadForward(Offset pan) => ReaderDragTurn.forward(
    ReaderDragTurn.primary(pan, _turnAxis),
    axis: _turnAxis,
    rightToLeft: _direction == ComicReadingDirection.rightToLeft,
  );

  void _finishTrackpadPaging() {
    final turn = _trackpadTurn;
    _trackpadTurn = null;
    if (turn == null) return;
    final distance = ReaderDragTurn.primary(turn.pan, _turnAxis).abs();
    final cross = ReaderDragTurn.primary(turn.pan, flipAxis(_turnAxis)).abs();
    final commit =
        turn.layout == _layout &&
        _pointersDown.isEmpty &&
        _canNavigateWithPanGesture() &&
        distance >= 70 &&
        distance >= cross * 1.2;
    final forward = _trackpadForward(turn.pan);
    if (turn.previewing) {
      unawaited(
        _finishInteractiveTurn(
          commit: commit && _interactiveTurnForward == forward,
        ),
      );
    } else if (!commit) {
      return;
    } else if (forward) {
      _nextReadingStep();
    } else {
      _previousReadingStep();
    }
  }

  Axis get _turnAxis =>
      _layout == ReaderLayout.horizontal ? Axis.horizontal : Axis.vertical;

  bool get _usesStepDragGestures => _layout != ReaderLayout.continuous;

  final _wheelPaging = ReaderWheelPaging();

  bool _usesWheelPaging() =>
      _desktopReader &&
      _usesStepDragGestures &&
      !_isZoomed &&
      !HardwareKeyboard.instance.isControlPressed &&
      !HardwareKeyboard.instance.isMetaPressed;

  void _pageByWheel(PointerScrollEvent event) {
    if (!_canNavigateWithPanGesture() ||
        _trackpadTurn != null ||
        _pointersDown.isNotEmpty) {
      _wheelPaging.reset();
      return;
    }
    switch (_wheelPaging.add(
      event,
      axis: _turnAxis,
      rightToLeft: _direction == ComicReadingDirection.rightToLeft,
    )) {
      case true:
        _nextReadingStep();
      case false:
        _previousReadingStep();
      case null:
        break;
    }
  }

  bool _isDragStart(Offset position) {
    final insets = MediaQuery.systemGestureInsetsOf(context);
    final safeRect = Rect.fromLTRB(
      insets.left,
      insets.top,
      math.max(insets.left, _viewportSize.width - insets.right),
      math.max(insets.top, _viewportSize.height - insets.bottom),
    );
    return safeRect.contains(position);
  }

  static double _tapMovementTolerance(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.mouse ? 12 : kTouchSlop;

  void _startRawPageTurnCandidate(PointerDownEvent event) {
    if (!_canStartInteractiveTurn || !_isDragStart(event.localPosition)) return;
    _rawPageTurnPointer = event.pointer;
    _rawPageTurnStart = event.localPosition;
    _rawPageTurnVelocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _updateRawPageTurn(PointerMoveEvent event) {
    if (event.pointer != _rawPageTurnPointer) return;
    final start = _rawPageTurnStart;
    if (start == null) return;
    _rawPageTurnVelocity?.addPosition(event.timeStamp, event.position);
    final delta = event.localPosition - start;
    // Once owned, EVERY move updates the turn, including a retreat to origin.
    if (_rawPageTurnActive) {
      _updateInteractiveTurnAt(delta);
      return;
    }
    if (delta.distance <= _tapMovementTolerance(event.kind)) return;
    final axis = _turnAxis;
    if (!ReaderDragTurn.followsAxis(delta, axis)) {
      // A short diagonal can resolve into either gesture. Give up paging
      // only when movement clearly favours the other axis.
      if (ReaderDragTurn.followsAxis(delta, flipAxis(axis))) {
        _clearRawPageTurnCandidate();
      }
      return;
    }
    if (!_beginInteractiveTurn(start)) {
      _clearRawPageTurnCandidate();
      return;
    }
    _pageTapMoved = true;
    _rawPageTurnActive = true;
    _updateInteractiveTurnAt(delta);
  }

  void _finishRawPageTurn(PointerUpEvent event) {
    if (event.pointer != _rawPageTurnPointer) return;
    _rawPageTurnVelocity?.addPosition(event.timeStamp, event.position);
    final velocity = _rawPageTurnVelocity?.getVelocity() ?? Velocity.zero;
    _clearRawPageTurnCandidate();
    if (!_rawPageTurnActive) return;
    _rawPageTurnActive = false;
    _endInteractiveTurnWithVelocity(velocity);
  }

  void _cancelRawPageTurn() {
    _clearRawPageTurnCandidate();
    if (!_interactivePageTurn || _interactivePageTurnCompleting) return;
    _rawPageTurnActive = false;
    unawaited(_finishInteractiveTurn(commit: false));
  }

  void _clearRawPageTurnCandidate() {
    _rawPageTurnPointer = null;
    _rawPageTurnStart = null;
    _rawPageTurnVelocity = null;
  }

  Widget _viewport(Widget child) => LayoutBuilder(
    key: _viewportKey,
    builder: (context, constraints) {
      if (_viewportSize != constraints.biggest) {
        // The recorded page uses the old viewport's coordinates. Resizing
        // settles the page instead of stretching an obsolete turn surface.
        if (_pageTurnFrame != null) {
          _stopPageTurn();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() {});
          });
        }
        _pendingAnchor ??= _heldAnchor ?? _lastAnchor;
      }
      _viewportSize = constraints.biggest;
      _scheduleRestore();
      final viewport = Listener(
        key: const ValueKey('reader-trackpad'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (_claimedOverlayPointers.contains(event.pointer)) {
            return;
          }
          if (event.buttons != kPrimaryButton ||
              _pageTapPointer != null ||
              _pointersDown.isNotEmpty) {
            _pageTapMoved = true;
            _controls.clearTap();
            _cancelRawPageTurn();
            return;
          }
          _focusImage(event);
          _pageTapPointer = event.pointer;
          _pageTapStart = event.localPosition;
          _pageTapStartedAt = event.timeStamp;
          _pageTapMoved = false;
          _startRawPageTurnCandidate(event);
          if (event.kind == PointerDeviceKind.touch &&
              _usesTouchLayout &&
              widget._returnAction != null &&
              _canNavigateWithPanGesture() &&
              _isDragStart(event.localPosition)) {
            _cancelReturnHomeGesture(immediately: true);
            _touchReturnHomePointer = event.pointer;
            _startReturnHomeGesture();
          }
        },
        onPointerMove: (event) {
          if (event.pointer != _pageTapPointer || _pageTapStart == null) return;
          if (!_pageTapMoved &&
              (event.localPosition - _pageTapStart!).distance >
                  _tapMovementTolerance(event.kind)) {
            _pageTapMoved = true;
            _controls.clearTap();
          }
          _updateRawPageTurn(event);
          _updateTouchReturnHome(event, _pageTapStart!);
        },
        onPointerUp: (event) {
          _finishRawPageTurn(event);
          _finishPageTap(event);
        },
        onPointerCancel: (event) {
          if (event.pointer == _pageTapPointer) {
            _cancelRawPageTurn();
            _clearPageTap();
            _controls.clearTap();
          }
        },
        onPointerSignal: (event) {
          final target = _transform.wheelTarget;
          _transform.wheelTarget = ReaderWheelTarget.viewer;
          if (target == ReaderWheelTarget.translation) {
            _wheelPaging.reset();
            return;
          }
          if (_layout == ReaderLayout.continuous) _forgetAnchor();
          if (event is! PointerScrollEvent) return;
          if (target == ReaderWheelTarget.page) {
            GestureBinding.instance.pointerSignalResolver.register(event, (_) {
              event.respond(allowPlatformDefault: false);
              _pageByWheel(event);
            });
          } else {
            _wheelPaging.reset();
          }
        },
        onPointerPanZoomStart: _trackpadStart,
        onPointerPanZoomUpdate: _trackpadUpdate,
        onPointerPanZoomEnd: _trackpadEnd,
        child: Semantics(
          onTap: _canTapForFocusMode ? _toggleControlsFromTap : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                transformationController: _transform,
                minScale: ReaderZoom.min,
                maxScale: ReaderZoom.max,
                panEnabled: !_annotationMode && _isZoomed,
                scaleEnabled: !_annotationMode,
                onInteractionUpdate: (_) {
                  if (_transform.wheelTarget != ReaderWheelTarget.viewer)
                    return;
                  if (_pageTurnFrame != null &&
                      !_rawPageTurnActive &&
                      (_isZoomed || _pointersDown.length > 1)) {
                    _stopPageTurn();
                  }
                  _forgetAnchor();
                  _scheduleRestore();
                },
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerSignal: (event) {
                    // The child sees the event before InteractiveViewer tries
                    // to zoom. The outer listener releases it after dispatch.
                    if (_transform.wheelTarget == ReaderWheelTarget.viewer &&
                        event is PointerScrollEvent &&
                        event.kind == PointerDeviceKind.mouse &&
                        _usesWheelPaging()) {
                      _transform.wheelTarget = ReaderWheelTarget.page;
                    }
                  },
                  child: SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: child,
                  ),
                ),
              ),
              ValueListenableBuilder<double>(
                valueListenable: _brightnessNotifier,
                builder: (context, brightness, _) => brightness < 1
                    ? Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            key: const ValueKey('reader-dimming'),
                            color: Colors.black.withValues(
                              alpha: 1 - brightness,
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (!_pictureToolsOpen && !_openingPagePending && !_volumeBusy)
                ReaderZoomFeedback(
                  key: ValueKey(_page),
                  scale: _zoomScaleNotifier,
                ),
            ],
          ),
        ),
      );
      return _desktopReader
          ? GestureDetector(
              onSecondaryTapUp: (details) =>
                  unawaited(_showClickedPageMenu(details.globalPosition)),
              child: viewport,
            )
          : viewport;
    },
  );

  void _setPage(
    int page, {
    int initialSplitHalf = 0,
    bool recordProgress = true,
    bool animate = false,
    bool fromScroll = false,
    bool preserveDragCandidate = false,
  }) {
    if (page < 0 || page >= widget.document.pageCount || page == _page) return;
    _pendingReadingPosition = null;
    _translationGeneration++;
    final previousPage = _page;
    final previousPosition = _positionForPage(previousPage);
    final slide = _effectiveTurnEffect == ReaderTurnEffect.slide;
    // Both halves share a PageView position. Retain the departing half before
    // changing the selection, including the step from a half into another page.
    final slideFrame =
        slide && (_isSplitPage(previousPage) || _isSplitPage(page));
    ReaderCurlFrame? outgoing;
    if (!fromScroll) {
      // PageView can retarget an in-flight slide from its actual scroll offset.
      // Recorded turns settle instead: never stack outgoing images or capture
      // a target that has not been laid out and painted yet.
      final alreadyTurning =
          _pageTurnFrame != null || _animatedPosition != null;
      _stopPageTurn(
        resumeReadAhead: false,
        settlePosition: !(animate && slide && !slideFrame),
        preserveDragCandidate: preserveDragCandidate,
      );
      if (animate &&
          !alreadyTurning &&
          (_effectiveTurnEffect == ReaderTurnEffect.curl || slideFrame) &&
          (_positionForPage(page) - previousPosition).abs() == 1) {
        outgoing = _captureTurnFrame();
      }
    }
    if (widget.onPageFrameReady != null) {
      _pageTiming = (
        fromPage: previousPage,
        page: page,
        clock: Stopwatch()..start(),
      );
    }
    final returningToOrigin =
        _layout == ReaderLayout.continuous && page == _continuousOrigin;
    _forgetAnchor();
    setState(() {
      _clearPageDetail();
      _page = page;
      _clearNextDecodes(visible: _pagesFor(page));
      _zoomScale = 1;
      _zoomScaleNotifier.value = 1;
      _transform.value = Matrix4.identity();
      _splitHalf = initialSplitHalf;
      _currentPageIsSplit = _isSplitPage(page);
      if (_layout == ReaderLayout.continuous) _continuousOrigin = page;
    });
    if (_pageController.hasClients) {
      final position = _positionForPage(page);
      if (!fromScroll) {
        if (animate &&
            slide &&
            !slideFrame &&
            (position - previousPosition).abs() == 1) {
          unawaited(_animateToPosition(position));
        } else {
          _pageController.jumpToPage(position);
          if (outgoing != null) {
            _startPageTurn(
              outgoing,
              forward: page > previousPage,
              slide: slideFrame,
            );
            outgoing = null;
          } else if (animate && _effectiveTurnEffect == ReaderTurnEffect.fade) {
            _startPageReveal();
          }
        }
      }
    }
    outgoing?.dispose();
    if (returningToOrigin && _continuousController.hasClients) {
      _jumpContinuous(0);
    }
    _pageCache.focus(_pagesFor(page), backwards: page < previousPage);
    _updateReadAheadPause();
    if (recordProgress || _lookupOnly) {
      _reportPage(page);
    } else {
      widget.onPageChanged?.call(page);
    }
  }

  void _moveSpread(int delta) {
    final next = _positionForPage(_page) + delta;
    if (next < 0 || next >= _displayCount) return;
    _setPage(_pageAtPosition(next), animate: true);
  }

  void _nextReadingStep() {
    if (_volumeBusy || _leavingReader) return;
    _settleInteractiveTurn();
    if (_showingVolumeEnd) return;
    if (_currentPageIsSplit && _splitHalf == 0) {
      _forgetAnchor();
      _startSplitTurn(1);
      setState(() => _splitHalf = 1);
      if (!_canCancelOpening) _reportReadingPosition(_page);
      return;
    }
    if (_atLastStep) {
      unawaited(_showVolumeCompletion());
      return;
    }
    _moveSpread(1);
  }

  void _previousReadingStep() {
    if (_volumeBusy || _leavingReader) return;
    _settleInteractiveTurn();
    if (_showingVolumeEnd) return;
    if (_currentPageIsSplit && _splitHalf == 1) {
      _forgetAnchor();
      _startSplitTurn(-1);
      setState(() => _splitHalf = 0);
      if (!_canCancelOpening) _reportReadingPosition(_page);
      return;
    }
    final previous = _positionForPage(_page) - 1;
    if (previous < 0) return;
    _setPage(
      _pageAtPosition(previous),
      initialSplitHalf: _usesSplitWidePages ? 1 : 0,
      animate: true,
    );
  }

  bool get _reducePageMotion =>
      MediaQuery.disableAnimationsOf(context) ||
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .reduceMotion;

  ReaderTurnEffect get _effectiveTurnEffect =>
      _reducePageMotion || _layout == ReaderLayout.continuous
      ? ReaderTurnEffect.none
      : _turnEffect;

  Color get _readerBackground {
    final palette = CNPalette.of(context);
    if (palette.skin != CNSkin.classic) return palette.canvas;
    return palette.dark ? const Color(0xff191919) : const Color(0xffe9e9e7);
  }

  /// Record drawing commands using the already decoded image handles. No
  /// viewport screenshot, full-size pixel copy or second document read is
  /// needed. Only one outgoing spread is retained, for a bounded interval.
  ReaderCurlFrame? _captureTurnFrame() {
    if (!_applicationActive ||
        _annotationMode ||
        _isZoomed ||
        _volumeBusy ||
        _leavingReader ||
        (_pageTurnMemoryPressure?.elapsed ?? const Duration(seconds: 30)) <
            const Duration(seconds: 30)) {
      return null;
    }
    final viewport = _pageTurnViewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox ||
        !viewport.attached ||
        !viewport.hasSize ||
        viewport.size.isEmpty) {
      return null;
    }
    final sources =
        <
          ({
            RenderBox box,
            ui.Image image,
            ReaderCropPainter? crop,
            ReaderImageGeometry geometry,
            bool superResolved,
          })
        >[];
    var decodedPixels = 0;
    Rect? paperBounds;
    for (final page in _pagesFor(_page)) {
      final box = _pagedImages[page]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return null;
      final painter = box is RenderCustomPaint ? box.painter : null;
      final crop = painter is ReaderCropPainter ? painter : null;
      final bytes = _pageCache.cachedPage(page);
      final superResolved =
          bytes == null || (box is RenderImage && box.invertColors)
          ? null
          : _superResolution.imageFor(page, bytes);
      final image =
          superResolved ?? (box is RenderImage ? box.image : crop?.image);
      if (image == null || box.size.isEmpty) return null;
      final geometry = _geometryFor(page);
      if (geometry == null) return null;
      final visible = MatrixUtils.transformRect(
        box.getTransformTo(viewport),
        geometry.destination,
      ).intersect(Offset.zero & viewport.size);
      // A jump between pointers may leave an offscreen box attached until
      // the next layout. Its transform cannot be recorded as a turn frame.
      if (!visible.isFinite || visible.isEmpty) return null;
      paperBounds = paperBounds?.expandToInclude(visible) ?? visible;
      decodedPixels += image.width * image.height;
      // Clones share the texture, but retaining an unusually large old spread
      // while decoding the next is still costly. Use an instant turn there.
      if (decodedPixels > 16 * 1024 * 1024) return null;
      sources.add((
        box: box,
        image: image,
        crop: crop,
        geometry: geometry,
        superResolved: superResolved != null,
      ));
    }
    if (paperBounds == null) return null;
    final recorder = ui.PictureRecorder();
    final bounds = Offset.zero & paperBounds.size;
    final canvas = Canvas(recorder, bounds);
    final handles = <ui.Image>[];
    final matte = Paint()..color = _readerBackground;
    if (_readerWindowBackdropActive) {
      canvas.clipRect(bounds);
    } else {
      canvas.drawRect(bounds, matte);
    }
    // Record only the physical page area. Curl keeps the surrounding matte
    // stationary; slide moves this drawing alongside the incoming viewport.
    // The captured geometry already includes rotation and splits.
    canvas.translate(-paperBounds.left, -paperBounds.top);
    final linePainter = _linePainter;
    final lineEnhancement = _lineEnhancement;
    final tone = _toneFilter;
    try {
      for (final source in sources) {
        final image = source.image.clone();
        handles.add(image);
        canvas.save();
        canvas.transform(source.box.getTransformTo(viewport).storage);
        if (_readerWindowBackdropActive) {
          canvas.drawRect(source.geometry.destination, matte);
        }
        final crop = source.crop;
        final enhanced =
            (linePainter != null || source.superResolved) &&
            source.geometry.paintEnhanced(
              canvas,
              source.superResolved ? null : linePainter,
              image: image,
              lineEnhancement: lineEnhancement,
              crop: crop,
              tone: tone,
            );
        if (!enhanced && crop != null) {
          ReaderCropPainter(
            image: image,
            crop: crop.crop,
            rotation: crop.rotation,
            colorFilter: tone,
          ).paint(canvas, source.box.size);
        } else if (!enhanced) {
          final box = source.box as RenderImage;
          paintImage(
            canvas: canvas,
            rect: Offset.zero & box.size,
            image: image,
            scale: box.scale,
            fit: box.fit,
            alignment: box.alignment.resolve(box.textDirection),
            colorFilter: tone,
            filterQuality: FilterQuality.low,
          );
        }
        canvas.restore();
      }
      _pageTurnBounds = paperBounds;
      return ReaderCurlFrame(
        picture: recorder.endRecording(),
        size: paperBounds.size,
        images: handles,
        sourcePages: _pagesFor(_page),
      );
    } on StateError {
      // A disposed native image must never prevent navigation.
      recorder.endRecording().dispose();
      for (final image in handles) {
        image.dispose();
      }
      return null;
    }
  }

  void _startSplitTurn(int direction) {
    final alreadyTurning = _pageTurnFrame != null || _animatedPosition != null;
    final effect = _effectiveTurnEffect;
    _stopPageTurn(resumeReadAhead: false);
    final outgoing =
        !alreadyTurning &&
            (effect == ReaderTurnEffect.curl ||
                effect == ReaderTurnEffect.slide)
        ? _captureTurnFrame()
        : null;
    if (outgoing != null) {
      _startPageTurn(
        outgoing,
        forward: direction > 0,
        slide: effect == ReaderTurnEffect.slide,
      );
    } else {
      _startPageReveal();
    }
    _updateReadAheadPause();
  }

  void _startPageTurn(
    ReaderCurlFrame outgoing, {
    required bool forward,
    bool slide = false,
  }) {
    _pageTurnFrame = outgoing;
    _slidingPageTurn = slide;
    _pageTurnReverse = ReaderDragTurn.reverseCurl(
      forward,
      axis: _turnAxis,
      rightToLeft: _direction == ComicReadingDirection.rightToLeft,
    );
    _awaitTurnPages();
    _pageReveal
      ..duration = Duration(milliseconds: slide ? 240 : 360)
      ..value = 0;
    _updateReadAheadPause();
  }

  void _awaitTurnPages() {
    _turnReady.start(_pagesFor(_page), () {
      if (mounted) setState(_stopPageTurn);
    });
  }

  bool get _canStartInteractiveTurn =>
      _canCapture &&
      !_annotationMode &&
      !_showingVolumeEnd &&
      !_isZoomed &&
      _layout != ReaderLayout.continuous &&
      (!_atFirstStep || !_atLastStep || _hasVolumeEnd);

  bool _beginInteractiveTurn(Offset localPosition) {
    if (!_canStartInteractiveTurn || !_isDragStart(localPosition)) return false;
    // A new aligned drag can start as soon as the previous finger is up.
    // Apply that release decision before choosing this drag's origin.
    // A returning drag still owns the current page's drawing. Reuse it
    // while the PageView lays that page out again.
    final returning = _interactiveTurnCompletion?.commit == false
        ? _pageTurnFrame
        : null;
    if (returning != null) _pageTurnFrame = null;
    _settleInteractiveTurn();
    if (!_canStartInteractiveTurn) {
      returning?.dispose();
      return false;
    }
    if (_pageTurnFrame != null || _animatedPosition != null) {
      _stopPageTurn(preserveDragCandidate: true);
    }
    // Freeze the DEPARTING render before moving the PageView underneath it.
    final outgoing =
        returning ??
        (_effectiveTurnEffect == ReaderTurnEffect.none
            ? null
            : _captureTurnFrame());
    _interactiveTurnGeneration++;
    setState(() {
      _interactivePageTurn = true;
      _interactiveTurnForward = null;
      _interactiveTurnDistance = 0;
      _interactivePreviewPage = null;
      _interactivePreviewHalf = null;
      _pageTurnFrame = outgoing;
      _slidingPageTurn = false;
      _pageReveal.value = 0;
    });
    _publishReadingPause();
    _updateReadAheadPause();
    return true;
  }

  ({int page, int half})? _dragDestination(bool forward) {
    if (_currentPageIsSplit) {
      if (forward && _splitHalf == 0) return (page: _page, half: 1);
      if (!forward && _splitHalf == 1) return (page: _page, half: 0);
    }
    final position = _positionForPage(_page) + (forward ? 1 : -1);
    if (position < 0 || position >= _displayCount) return null;
    return (
      page: _pageAtPosition(position),
      half: !forward && _usesSplitWidePages ? 1 : 0,
    );
  }

  void _updateInteractiveTurnAt(Offset offset) {
    if (!_interactivePageTurn || _interactivePageTurnCompleting || !mounted)
      return;
    final raw = ReaderDragTurn.primary(offset, _turnAxis);
    if (raw.abs() < ReaderDragTurn.slop) {
      _interactiveTurnDistance = 0;
      _pageReveal.value = 0;
      return;
    }
    final forward = ReaderDragTurn.forward(
      raw,
      axis: _turnAxis,
      rightToLeft: _direction == ComicReadingDirection.rightToLeft,
    );
    final locked = _interactiveTurnForward;
    if (locked != null && locked != forward) {
      _interactiveTurnDistance = 0;
      _pageReveal.value = 0;
      return;
    }
    final destination = _dragDestination(forward);
    if (destination == null && !(forward && _atLastStep && _hasVolumeEnd))
      return;
    if (locked == null) {
      setState(() {
        _interactiveTurnForward = forward;
        _pageTurnReverse = ReaderDragTurn.reverseCurl(
          forward,
          axis: _turnAxis,
          rightToLeft: _direction == ComicReadingDirection.rightToLeft,
        );
        // Without a captured image, don't replace the visible page until commit.
        if (_pageTurnFrame != null && destination != null) {
          _interactivePreviewPage = destination.page;
          _interactivePreviewHalf = destination.half;
        }
      });
      if (_interactivePreviewPage != null && _pageController.hasClients) {
        _pageController.jumpToPage(_positionForPage(_interactivePreviewPage!));
      }
    }
    final extent = _turnAxis == Axis.horizontal
        ? _viewportSize.width
        : _viewportSize.height;
    _interactiveTurnDistance = raw.abs();
    _pageReveal.value = ReaderDragTurn.progress(raw, extent);
  }

  void _endInteractiveTurnWithVelocity(Velocity velocity) {
    if (!_interactivePageTurn || _interactivePageTurnCompleting) return;
    final forward = _interactiveTurnForward;
    final commit =
        forward != null &&
        ReaderDragTurn.shouldCommit(
          distance: _interactiveTurnDistance,
          progress: _pageReveal.value,
          velocity: ReaderDragTurn.primary(velocity.pixelsPerSecond, _turnAxis),
          forward: forward,
          axis: _turnAxis,
          rightToLeft: _direction == ComicReadingDirection.rightToLeft,
        );
    unawaited(_finishInteractiveTurn(commit: commit));
  }

  void _restoreDragViewport() {
    if (_interactivePreviewPage != null && _pageController.hasClients) {
      // _interactivePageTurn stays true until after the jump, so the preview
      // cannot leak a reading-progress callback on cancellation.
      _pageController.jumpToPage(_positionForPage(_page));
    }
    _interactivePreviewPage = null;
    _interactivePreviewHalf = null;
  }

  Future<void> _finishInteractiveTurn({required bool commit}) async {
    if (!_interactivePageTurn || _interactivePageTurnCompleting) return;
    final generation = ++_interactiveTurnGeneration;
    final forward = _interactiveTurnForward;
    final completing = commit && forward != null;
    _interactiveTurnCompletion = (
      commit: completing,
      forward: forward == true,
      destination: forward == null ? null : _dragDestination(forward),
    );
    try {
      if (_effectiveTurnEffect != ReaderTurnEffect.none &&
          _pageTurnFrame != null) {
        await _pageReveal
            .animateTo(
              completing ? 1 : 0,
              duration: Duration(
                milliseconds: completing
                    ? (190 * (1 - _pageReveal.value).clamp(.25, 1)).round()
                    : 150,
              ),
              curve: Curves.easeOutCubic,
            )
            .orCancel;
      }
    } on TickerCanceled {
      return; // A new turn/route/zoom has already invalidated this completion.
    }
    if (!mounted || generation != _interactiveTurnGeneration) return;
    _settleInteractiveTurn();
  }

  void _settleInteractiveTurn() {
    final completion = _interactiveTurnCompletion;
    if (completion == null) return;
    final (:commit, :forward, :destination) = completion;
    _interactiveTurnGeneration++;
    _pageReveal.stop();
    if (!commit || destination == null) {
      setState(() {
        _restoreDragViewport();
        _pageReveal.value = 1;
        _releasePageTurn();
      });
      if (commit && forward && _atLastStep) {
        unawaited(_showVolumeCompletion());
      }
      return;
    }
    if (destination.page == _page) {
      // Split halves share a PageView position; do not skip to the next page.
      _forgetAnchor();
      setState(() {
        _pageReveal.value = 1;
        _releasePageTurn();
        _splitHalf = destination.half;
      });
      if (!_canCancelOpening) _reportReadingPosition(_page);
      return;
    }
    // No progress or onPageChanged was emitted for the preview. Commit once.
    // The PageView already shows the destination when there is a preview.
    // Skip restoring the origin only to jump to the destination again.
    _interactivePreviewPage = null;
    _setPage(
      destination.page,
      initialSplitHalf: destination.half,
      // The next finger may already be down and waiting for direction.
      preserveDragCandidate: true,
    );
  }

  void _releasePageTurn({bool resumeReadAhead = true}) {
    _turnReady.cancel();
    final outgoing = _pageTurnFrame;
    final wasTurning = _interactivePageTurn || outgoing != null;
    _pageTurnFrame = null;
    _slidingPageTurn = false;
    _interactivePageTurn = false;
    _interactiveTurnCompletion = null;
    _rawPageTurnActive = false;
    _interactiveTurnForward = null;
    _interactiveTurnDistance = 0;
    _interactivePreviewPage = null;
    _interactivePreviewHalf = null;
    outgoing?.dispose();
    if (resumeReadAhead) {
      _updateReadAheadPause();
      if (wasTurning) _scheduleNextDecode();
    }
    // A new gesture can take over during the same pointer event. Report
    // the settled state after the frame so there is no brief resume.
    if (wasTurning && mounted && !_leavingReader) _reportReadingPause();
    if (_pendingSpreadAspectRatios.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _leavingReader || _interactivePageTurn) return;
        final pending = Map.of(_pendingSpreadAspectRatios);
        _pendingSpreadAspectRatios.clear();
        pending.forEach(_onPageAspectRatioDetected);
      });
    }
    // The original page may have finished decoding during a cancelled drag.
    if (wasTurning && _pendingReadingPosition != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _publishPendingReadingPosition(),
      );
    }
  }

  void _pageRevealStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed ||
        _interactivePageTurn ||
        _pageTurnFrame == null ||
        !mounted) {
      return;
    }
    setState(_releasePageTurn);
  }

  void _stopPageTurn({
    bool resumeReadAhead = true,
    bool settlePosition = true,
    bool preserveDragCandidate = false,
  }) {
    final wasAnimating = _animatedPosition != null;
    if (!preserveDragCandidate) {
      _clearRawPageTurnCandidate();
      _trackpadTurn = null;
      _pageTapMoved = true;
      _controls.clearTap();
    }
    if (_interactivePageTurn) _restoreDragViewport();
    _turnGeneration++;
    _interactiveTurnGeneration++;
    _animatedPosition = null;
    if (!resumeReadAhead) _pageCache.setReadAheadPaused(true);
    _releasePageTurn(resumeReadAhead: resumeReadAhead);
    _pageReveal
      ..stop()
      ..value = 1;
    if (wasAnimating && settlePosition && _pageController.hasClients) {
      _pageController.jumpToPage(_positionForPage(_page));
    }
  }

  Future<void> _animateToPosition(int position) async {
    final generation = ++_turnGeneration;
    _animatedPosition = position;
    final distance = (position - (_pageController.page ?? position)).abs();
    try {
      await _pageController.animateToPage(
        position,
        duration: Duration(
          milliseconds: (240 * distance.clamp(.6, 1.5)).round(),
        ),
        curve: Curves.easeInOutCubic,
      );
    } finally {
      if (mounted && generation == _turnGeneration) {
        _animatedPosition = null;
        _schedulePageDetail();
      }
    }
  }

  void _startPageReveal() {
    if (_effectiveTurnEffect != ReaderTurnEffect.fade) return;
    _awaitTurnPages();
    _pageReveal
      ..duration = const Duration(milliseconds: 150)
      ..stop()
      ..value = 0;
  }

  Widget _pageTransition(int page, Widget child) => FadeTransition(
    key: ValueKey('reader-page-fade-$page'),
    opacity: !_interactivePageTurn && _turnEffect == ReaderTurnEffect.fade
        ? _pageRevealProgress
        : kAlwaysCompleteAnimation,
    child: RepaintBoundary(child: child),
  );

  bool _pagingNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _turnGeneration++;
      _animatedPosition = null;
      _endOverscroll = 0;
      _dragStartedAtEnd = _atLastStep;
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll > 0 &&
        _dragStartedAtEnd) {
      _endOverscroll += notification.overscroll;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null &&
        _dragStartedAtEnd) {
      // Bouncing scroll physics reports movement beyond the last extent as a
      // regular update rather than an OverscrollNotification.
      _endOverscroll = math.max(
        _endOverscroll,
        notification.metrics.pixels - notification.metrics.maxScrollExtent,
      );
    } else if (notification is ScrollEndNotification) {
      final showEnd = _dragStartedAtEnd && _endOverscroll >= 48;
      _endOverscroll = 0;
      _dragStartedAtEnd = false;
      if (showEnd) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _atLastStep) unawaited(_showVolumeCompletion());
        });
      }
    }
    return false;
  }

  // Notes, sharing, export and translation always refer to the original.
  Future<Uint8List> _bytesForPage(int page) {
    final quality = _imageQuality;
    if (quality == null) return _pageCache.get(page);
    final cached = _pageCache.cachedPage(page);
    if (cached != null && quality.isOriginal(cached))
      return Future.value(cached);
    return widget.document.readPage(page);
  }

  void _resetPageController() {
    _stopPageTurn(resumeReadAhead: false);
    _replacePageController();
  }

  void _replacePageController() {
    final oldController = _pageController;
    _pageController = PageController(initialPage: _positionForPage(_page));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => oldController.dispose(),
    );
  }

  (ReaderLayout, ComicReadingDirection, bool, bool, int) get _paging => (
    _layout,
    _direction,
    _usesSpreads,
    _usesSpreads && _coverAlone,
    _usesSpreads ? _spreadRevision : 0,
  );

  bool get _usesSpreads => _doublePage && _layout != ReaderLayout.continuous;

  ReaderLayoutEngine get _layoutEngine {
    if (!_usesSpreads) return const ReaderLayoutEngine();
    final key = (_direction, _coverAlone, _spreadRevision);
    final cached = _spreadLayout;
    if (cached != null && cached.key == key) return cached.engine;
    final layout = ReaderLayoutEngine.indexedSpreads(
      direction: _direction == ComicReadingDirection.leftToRight
          ? ReadingDirection.ltr
          : ReadingDirection.rtl,
      coverAlone: _coverAlone,
      standalonePages: _standalonePages,
    );
    _spreadLayout = (key: key, engine: layout);
    return layout;
  }

  List<int> _pagesFor(int page) =>
      _layoutEngine.pageIndicesFor(page, pageCount: widget.document.pageCount);

  int get _displayCount =>
      _layoutEngine.displayCount(widget.document.pageCount);

  int _pageAtPosition(int position) => _layoutEngine.pageAtPosition(position);

  int _positionForPage(int page) => _layoutEngine.positionForPage(page);

  bool get _atFirstStep =>
      _positionForPage(_page) == 0 && (!_currentPageIsSplit || _splitHalf == 0);

  bool get _atLastStep =>
      _positionForPage(_page) == _displayCount - 1 &&
      (!_currentPageIsSplit || _splitHalf == 1);

  bool get _canTapForFocusMode =>
      !_annotationMode && _canCapture && !_leavingReader;

  bool _canTapPageTurn(PointerDeviceKind kind) =>
      _canTapForFocusMode &&
      !_isZoomed &&
      _layout != ReaderLayout.continuous &&
      (!_usesSpreads || (_usesTouchLayout && kind == PointerDeviceKind.touch));

  bool _isControlTapZone(Offset point, {bool includeEdges = true}) {
    if (includeEdges &&
        (point.dy <= _viewportSize.height * .14 ||
            point.dy >= _viewportSize.height * .86)) {
      return true;
    }
    final fromCenter = (point.dx - _viewportSize.width / 2).abs();
    if (!_usesSpreads) return fromCenter <= _viewportSize.width / 6;
    if (fromCenter > _viewportSize.width * .11) return false;
    final globalPoint = _viewportBox?.localToGlobal(point);
    if (globalPoint != null) {
      for (final page in _pagesFor(_page)) {
        final bounds = _geometryFor(page)?.globalBounds;
        if (bounds != null && bounds.contains(globalPoint)) {
          // Leave narrow artwork enough room to select a page or spread half.
          return fromCenter <= math.max(24, bounds.width / 4);
        }
      }
    }
    return true;
  }

  bool _isPageTurnZone(Offset point, {bool includeEdges = true}) =>
      !_isControlTapZone(point, includeEdges: includeEdges) &&
      point.dx >= 0 &&
      point.dx <= _viewportSize.width &&
      (includeEdges ||
          (point.dy >= _viewportSize.height * .14 &&
              point.dy <= _viewportSize.height * .86));

  void _toggleControlsFromTap() {
    _controls.toggle();
    if (!_controls.visible) _focusNode.requestFocus();
  }

  void _finishPageTap(PointerUpEvent event) {
    if (event.pointer != _pageTapPointer) return;
    final started = _pageTapStart;
    final startedAt = _pageTapStartedAt;
    final moved = _pageTapMoved;
    _clearPageTap();
    if (moved ||
        started == null ||
        startedAt == null ||
        (event.localPosition - started).distance >
            _tapMovementTolerance(event.kind) ||
        event.timeStamp - startedAt > const Duration(milliseconds: 600) ||
        !_applicationActive ||
        !_canTapForFocusMode ||
        _nativePanelDepth != 0 ||
        CNModalActivity.active.value ||
        ModalRoute.isCurrentOf(context) == false) {
      _controls.clearTap();
      return;
    }
    final includeEdges = event.kind == PointerDeviceKind.mouse;
    if (_isControlTapZone(started, includeEdges: includeEdges)) {
      if (_controls.tap(started, event.kind)) {
        _zoom(_isZoomed ? 1 : 2, anchor: started);
      } else if (!_controls.visible) {
        _focusNode.requestFocus();
      }
      return;
    }
    _controls.clearTap();
    if (!_isPageTurnZone(started, includeEdges: includeEdges)) return;
    if (!_canTapPageTurn(event.kind)) {
      // A side tap can still recover the controls when turning is unavailable.
      if (_controls.focusMode) _controls.reveal();
      return;
    }
    if (event.kind == PointerDeviceKind.mouse) {
      final timestamp = event.timeStamp;
      if (_lastMousePageTapAt case final previous?
          when timestamp - previous < kDoubleTapTimeout &&
              _lastMousePageTapPosition != null &&
              (started - _lastMousePageTapPosition!).distance <=
                  kDoubleTapSlop) {
        return;
      }
      _lastMousePageTapAt = timestamp;
      _lastMousePageTapPosition = started;
    }
    final nextSide = _direction == ComicReadingDirection.rightToLeft;
    final tappedForNext = nextSide
        ? started.dx < _viewportSize.width / 2
        : started.dx > _viewportSize.width / 2;
    tappedForNext ? _nextReadingStep() : _previousReadingStep();
  }

  void _clearPageTap() {
    _pageTapPointer = null;
    _pageTapStart = null;
    _pageTapStartedAt = null;
    _pageTapMoved = false;
  }

  void _setFocusMode(bool active) {
    _controls.setFocusMode(active);
    _focusNode.requestFocus();
  }

  bool get _controlsHideBlocked =>
      !_applicationActive ||
      _openingPagePending ||
      _pointersDown.isNotEmpty ||
      _pictureToolsOpen ||
      _readerInteractionBlocked ||
      MediaQuery.accessibleNavigationOf(context) ||
      ModalRoute.isCurrentOf(context) == false;

  void _hoverAtReaderEdge(PointerEvent event, Size size) {
    if (event.kind != PointerDeviceKind.mouse) return;
    final y = event.localPosition.dy;
    _controls.edge(
      event.buttons == 0 &&
          _canTapForFocusMode &&
          (y <= 24 || y >= size.height - 24),
    );
  }

  Widget _hoverControlsSurface(Widget child, {required bool top}) =>
      MouseRegion(
        onEnter: (event) {
          if (event.kind != PointerDeviceKind.mouse) return;
          _controls.hover(top: top, inside: true);
        },
        onExit: (event) {
          if (event.kind != PointerDeviceKind.mouse) return;
          _controls.hover(top: top, inside: false);
        },
        child: child,
      );

  Widget _readerMouseRegion(Widget child) => Focus(
    focusNode: _focusNode,
    autofocus: true,
    onKeyEvent: _handleKey,
    child: LayoutBuilder(
      builder: (context, constraints) => MouseRegion(
        onEnter: (event) => _hoverAtReaderEdge(event, constraints.biggest),
        onHover: (event) => _hoverAtReaderEdge(event, constraints.biggest),
        onExit: (_) => _controls.edge(false),
        child: Listener(
          onPointerDown: (event) {
            if (event.pointer != _touchReturnHomePointer) {
              _cancelReturnHomeGesture();
            }
            _pointersDown.add(event.pointer);
            _controls.cancelHide();
          },
          onPointerUp: (event) {
            _pointersDown.remove(event.pointer);
            if (event.pointer == _touchReturnHomePointer) {
              _finishReturnHomeGesture();
            }
            _hoverAtReaderEdge(event, constraints.biggest);
            _controls.scheduleHide();
          },
          onPointerCancel: (event) {
            _pointersDown.remove(event.pointer);
            if (event.pointer == _touchReturnHomePointer) {
              _cancelReturnHomeGesture();
            }
            _controls.scheduleHide();
          },
          child: _returnHomeTransition(child),
        ),
      ),
    ),
  );

  Future<void> _enterFullscreenFocus() async {
    final fullscreen = _fullscreen;
    if (fullscreen._opening || fullscreen._closed || _volumeBusy) return;
    fullscreen._opening = true;
    final intent = ++fullscreen._intent;
    _setFocusMode(true);
    try {
      fullscreen._observeWindow();
      final entered = await ReaderFullscreenSession._channel.invokeMethod<bool>(
        'enterFullscreen',
      );
      if (entered == true && intent == fullscreen._intent) {
        if (!fullscreen._closed) {
          fullscreen._ownsFullscreen = true;
        } else {
          await fullscreen._exit();
        }
      }
    } catch (_) {
      if (!mounted || intent != fullscreen._intent) return;
      _setFocusMode(false);
      cnShowNotice(
        context,
        CNNotice(title: tr('无法进入全屏，请重试。'), kind: CNNoticeKind.error),
      );
    } finally {
      fullscreen._opening = false;
    }
  }

  Future<void> _exitFullscreen() async {
    try {
      await _fullscreen._exit();
    } catch (_) {
      if (!mounted || _leavingReader) return;
      cnShowNotice(
        context,
        CNNotice(title: tr('无法退出全屏，请使用系统全屏按钮。'), kind: CNNoticeKind.error),
      );
    }
  }

  bool get _textInputFocused {
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused?.widget is EditableText ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    if (_textInputFocused) return KeyEventResult.ignored;
    if (event is! KeyDownEvent ||
        CNModalActivity.active.value ||
        ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final escape =
        event.logicalKey == LogicalKeyboardKey.escape &&
        !keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed;
    if (_canCancelOpening) {
      if (!escape) return KeyEventResult.ignored;
      unawaited(_closeReader());
      return KeyEventResult.handled;
    }
    if (escape) {
      if (_pictureToolsOpen) {
        _setPictureToolsOpen(false);
        return KeyEventResult.handled;
      }
      if (_translationSelection || _translationPickPage) {
        _cancelTranslationSelection();
        return KeyEventResult.handled;
      }
      if (_volumeBusy) {
        widget.onCancelVolume?.call();
        if (!_fullscreen._ownsFullscreen && !_fullscreen._opening) {
          return KeyEventResult.handled;
        }
      }
      _setFocusMode(false);
      if (_desktopReader) unawaited(_exitFullscreen());
      if (_annotationMode) _cancelTranslationSelection();
      return KeyEventResult.handled;
    }

    final action = _keys.resolve(event, keyboard);
    if (_volumeBusy || _leavingReader) {
      return action == null ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    // Explicitly configured reader bindings take priority over this fallback.
    if (action == null &&
        _canMarkChapter &&
        const SingleActivator(
          LogicalKeyboardKey.keyM,
          shift: true,
        ).accepts(event, keyboard)) {
      unawaited(_markChapter());
      return KeyEventResult.handled;
    }
    if (action == null &&
        _translationEnabled &&
        event.logicalKey == LogicalKeyboardKey.keyT &&
        !keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed) {
      _chooseTranslation(
        keyboard.isShiftPressed
            ? _ReaderTranslationAction.page
            : _ReaderTranslationAction.region,
      );
      return KeyEventResult.handled;
    }
    switch (action) {
      case ReaderShortcut.previousPage:
        _previousReadingStep();
      case ReaderShortcut.nextPage:
        _nextReadingStep();
      case ReaderShortcut.firstPage:
        _setPage(0);
      case ReaderShortcut.lastPage:
        _setPage(widget.document.pageCount - 1);
      case ReaderShortcut.navigator:
        unawaited(_openNavigator());
      case ReaderShortcut.focusMode:
        _setFocusMode(!_controls.focusMode || _controls.temporary);
      case ReaderShortcut.captureRegion:
        if (widget.createAnnotation != null) {
          _selectCaptureAction(_ReaderCapture.region);
        }
      case ReaderShortcut.capturePage:
        if (widget.createAnnotation != null) {
          _selectCaptureAction(_ReaderCapture.page);
        }
      case ReaderShortcut.zoomIn:
        _zoom(_zoomScale * ReaderZoom.step);
      case ReaderShortcut.zoomOut:
        _zoom(_zoomScale / ReaderZoom.step);
      case ReaderShortcut.resetZoom:
        _zoom(1);
      case ReaderShortcut.rotateLeft:
        _rotatePage(_ReaderRotation.left);
      case ReaderShortcut.rotateRight:
        _rotatePage(_ReaderRotation.right);
      case null:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    CNModalActivity.active.removeListener(_modalActivityChanged);
    CNNativeGlass.systemAllowsGlass.removeListener(_readerGlassPolicyChanged);
    _setReaderWindowBackdrop(false);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_trackpadSubscription?.cancel());
    if (_draft case final draft?) _releaseSpreadImage(draft);
    if (widget.fullscreenSession == null) _fullscreen.close();
    _sourceHighlightTimer?.cancel();
    _volumeNoticeDelay?.cancel();
    _controls.dispose();
    _superResolution.dispose();
    _exit.markLeaving();
    if (_canCancelOpening) widget.onCancelOpening?.call();
    _clearNextDecodes();
    _clearPageDetail();
    _releasePageTurn();
    _linePainter?.dispose();
    _pageReveal.dispose();
    _returnHomePull.dispose();
    _returnHomeDirectionLocked.dispose();
    _transform.dispose();
    _flushBrightnessSave();
    _zoomScaleNotifier.dispose();
    _brightnessNotifier.dispose();
    _scrubPageNotifier.dispose();
    _focusNode.dispose();
    _pageController.dispose();
    _continuousController.dispose();
    _previewCache.dispose();
    _pageCache.dispose();
    _readerImages.dispose();
    _observeDocumentClose(_exit.release(widget.document.close));
    super.dispose();
  }

  void _observeDocumentClose(Future<void> closing) {
    // Source cleanup can fail synchronously or asynchronously. Keep it from
    // interrupting the widget tree's disposal, but retain the original error.
    unawaited(
      closing.catchError((Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'comicnotes_reader',
            context: ErrorDescription('while closing a comic reader document'),
          ),
        );
      }),
    );
  }

  PreferredSizeWidget _readerToolbar(
    String title,
    bool compact, {
    required bool liveGlass,
    required bool phone,
  }) {
    final palette = CNPalette.of(context);
    final touch = _usesTouchLayout;
    final toolbarButton = compact
        ? CNCompactWindowToolbar.buttonStyle(
            context,
            foregroundColor: palette.textPrimary,
          )
        : null;
    final iconSize = phone ? 22.0 : (compact ? 20.0 : 24.0);
    final actions = [
      IconButton(
        tooltip: _navigatorTitle,
        onPressed: _volumeBusy ? null : _openNavigator,
        style: toolbarButton,
        icon: CNSystemSymbol(
          'list.number',
          fallback: CupertinoIcons.list_number,
          size: iconSize,
        ),
      ),
      if (!phone && widget.onMarkChapter != null)
        IconButton(
          tooltip: tr('标记为章节'),
          onPressed: _canMarkChapter ? _markChapter : null,
          style: toolbarButton,
          icon: CNSystemSymbol(
            'text.badge.plus',
            fallback: CupertinoIcons.plus_square,
            size: iconSize,
          ),
        ),
      IconButton(
        tooltip: tr('阅读'),
        onPressed: _volumeBusy ? null : _openReadingSettings,
        style: toolbarButton,
        icon: CNSystemSymbol(
          'book',
          fallback: CupertinoIcons.book,
          size: iconSize,
        ),
      ),
      IconButton(
        tooltip: tr('画面'),
        isSelected: _pictureToolsOpen,
        onPressed: _volumeBusy
            ? null
            : () => _setPictureToolsOpen(!_pictureToolsOpen),
        style: _pictureToolsOpen
            ? (toolbarButton ?? const ButtonStyle()).copyWith(
                backgroundColor: WidgetStatePropertyAll(
                  palette.accent.withValues(alpha: .16),
                ),
                foregroundColor: WidgetStatePropertyAll(palette.accent),
              )
            : toolbarButton,
        icon: CNSystemSymbol(
          'sun.max',
          fallback: CupertinoIcons.sun_max,
          size: iconSize,
          color: _pictureToolsOpen ? palette.accent : null,
        ),
      ),
      if (_desktopReader)
        IconButton(
          tooltip: tr('全屏沉浸'),
          onPressed: _volumeBusy ? null : _enterFullscreenFocus,
          style: toolbarButton,
          icon: CNSystemSymbol(
            'arrow.up.left.and.arrow.down.right',
            fallback: CupertinoIcons.arrow_up_left_arrow_down_right,
            size: iconSize,
          ),
        ),
      if (!phone)
        Container(
          width: 1,
          height: 16,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          color: palette.separator.withValues(alpha: .5),
        ),
      if (!phone && widget.onDownloadChapter != null)
        IconButton(
          tooltip: tr('下载本章'),
          onPressed: _volumeBusy ? null : widget.onDownloadChapter,
          style: toolbarButton,
          icon: CNSystemSymbol(
            'arrow.down.circle',
            fallback: CupertinoIcons.arrow_down_circle,
            size: iconSize,
          ),
        ),
      if (!phone && widget.onTranslate != null)
        Tooltip(
          message: _translationTitle,
          excludeFromSemantics: true,
          child: IconButton(
            key: const ValueKey('reader-translation-toolbar'),
            onPressed: _canCapture && !_leavingReader
                ? _openTranslationTools
                : null,
            style: toolbarButton,
            icon: Semantics(
              label: _translationTitle,
              child: CNSystemSymbol(
                'translate',
                fallback: Icons.translate,
                size: iconSize,
              ),
            ),
          ),
        ),
      if (phone)
        _phoneReaderMenu()
      else ...[
        if (_hasAnnotationEntry) _annotationMenu(toolbarButton, iconSize),
        if (_supportsNativeSharing) _shareMenu(toolbarButton, iconSize),
      ],
      if (!compact && !phone) SizedBox(width: touch ? 4 : 12),
    ];
    final toolbar = buildReaderToolbar(
      context,
      title: title,
      subtitle: widget.subtitle,
      compact: compact,
      phone: phone,
      liveGlass: liveGlass,
      continuous: _layout == ReaderLayout.continuous,
      onBack: _closeReader,
      actions: actions,
    );
    return PreferredSize(
      preferredSize: toolbar.preferredSize,
      child: _hoverControlsSurface(toolbar, top: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    _reportReadingPause();
    _controls.scheduleHide();
    final current = widget.document.pageAt(_page);
    final compactToolbar = CNCompactWindowToolbar.usesCompactLayout(context);
    final phone = _usesCompactTouchControls;
    final background = _readerBackground;
    // The foreground menu or sheet can use the glass surface while it is open.
    final liveGlass =
        ModalRoute.isCurrentOf(context) != false && _nativePanelDepth == 0;
    final toolbar = _controls.visible || _pictureToolsOpen
        ? _readerToolbar(
            widget.title ?? current.name,
            compactToolbar,
            liveGlass: liveGlass,
            phone: phone,
          )
        : null;
    // Keep the picture controls stationary during immersive reading toggles.
    final pictureToolbarInset = _pictureToolsOpen && toolbar != null
        ? MediaQuery.paddingOf(context).top +
              AppBar.preferredHeightFor(context, toolbar.preferredSize)
        : 0.0;
    final prefersGlass = liveGlass && CNLiquidGlassScope.isEnabled(context);
    final windowGlass = CNWindowGlassScope.isEnabled(context);
    _setReaderWindowBackdrop(
      _isNativeMacOS &&
          liveGlass &&
          (prefersGlass || windowGlass) &&
          CNNativeGlass.systemAllowsGlass.value,
    );
    // Continuous pages are built lazily; group regions by stable identity once
    // instead of matching every annotation against every page in the book.
    final pageAnnotations = <PageId, List<Annotation>>{};
    for (final annotation in _annotations) {
      if (annotation.region != null || annotation.point != null) {
        if (annotation.spread case final spread?) {
          (pageAnnotations[spread.left.pageId] ??= []).add(annotation);
          (pageAnnotations[spread.right.pageId] ??= []).add(annotation);
        } else {
          (pageAnnotations[annotation.pageId] ??= []).add(annotation);
        }
      }
    }
    return PopScope(
      canPop: _allowClose || (_draft == null && !_savingCapture),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_closeReader());
        } else {
          _pauseReadAheadForExit();
          if (_volumeBusy) widget.onCancelVolume?.call();
        }
      },
      child: _readerMouseRegion(
        Scaffold(
          extendBodyBehindAppBar: true,
          backgroundColor: (prefersGlass && !phone) || windowGlass
              ? Colors.transparent
              : background,
          appBar: _controls.visible ? toolbar : null,
          body: _readerBody(
            liveGlass: liveGlass,
            toolbarInset: pictureToolbarInset,
            content: Stack(
              fit: StackFit.expand,
              children: [
                _viewport(
                  Builder(
                    builder: (context) {
                      if (_layout == ReaderLayout.continuous) {
                        return NotificationListener<ScrollNotification>(
                          onNotification: (notification) {
                            if (notification is ScrollStartNotification &&
                                notification.dragDetails != null) {
                              _forgetAnchor();
                            }
                            if (notification is ScrollUpdateNotification &&
                                !_restoringScroll &&
                                !_revealingSource &&
                                _pendingAnchor == null &&
                                !_continuousPageUpdateScheduled) {
                              _continuousPageUpdateScheduled = true;
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                _continuousPageUpdateScheduled = false;
                                _updateContinuousPage();
                              });
                            }
                            return false;
                          },
                          child: ValueListenableBuilder<bool>(
                            valueListenable: _returnHomeDirectionLocked,
                            builder: (_, locked, _) => _continuousPages(
                              pageAnnotations,
                              returnGestureLocked: locked,
                            ),
                          ),
                        );
                      }
                      final stepGestures = _usesStepDragGestures;
                      final horizontal = _layout == ReaderLayout.horizontal;
                      return SizedBox.expand(
                        child: Stack(
                          key: _pageTurnViewportKey,
                          fit: StackFit.expand,
                          children: [
                            ReaderPageSlide(
                              outgoing: _slidingPageTurn
                                  ? _pageTurnFrame
                                  : null,
                              outgoingBounds: _pageTurnBounds,
                              progress: _pageRevealProgress,
                              axis: horizontal
                                  ? Axis.horizontal
                                  : Axis.vertical,
                              reverse: _pageTurnReverse,
                              child: NotificationListener<ScrollNotification>(
                                onNotification: _pagingNotification,
                                child: PageView.builder(
                                  // A prepared spread can arrive synchronously.
                                  // Don't reuse gapless Image states across sessions.
                                  key: ValueKey((
                                    ObjectKey(widget.document),
                                    _paging,
                                  )),
                                  controller: _pageController,
                                  // The viewport owns interactive trackpad paging.
                                  scrollBehavior: const MaterialScrollBehavior()
                                      .copyWith(
                                        dragDevices: {
                                          PointerDeviceKind.touch,
                                          PointerDeviceKind.mouse,
                                          PointerDeviceKind.stylus,
                                          PointerDeviceKind.invertedStylus,
                                        },
                                      ),
                                  itemCount: _displayCount,
                                  scrollDirection:
                                      _layout == ReaderLayout.horizontal
                                      ? Axis.horizontal
                                      : Axis.vertical,
                                  reverse:
                                      horizontal &&
                                      _direction ==
                                          ComicReadingDirection.rightToLeft,
                                  physics:
                                      _annotationMode ||
                                          _isZoomed ||
                                          stepGestures
                                      ? const NeverScrollableScrollPhysics()
                                      : const AlwaysScrollableScrollPhysics(),
                                  onPageChanged: (position) {
                                    if (!_interactivePageTurn &&
                                        _animatedPosition == null &&
                                        position != _positionForPage(_page)) {
                                      _setPage(
                                        _pageAtPosition(position),
                                        fromScroll: true,
                                      );
                                    }
                                  },
                                  itemBuilder: (context, position) {
                                    final pages = _pagesFor(
                                      _pageAtPosition(position),
                                    );
                                    return Center(
                                      child: Builder(
                                        builder: (context) => ReaderPageViewport(
                                          // Each viewport owns bytes for its own page(s).
                                          // A late remote response cannot be relabelled as
                                          // the current page by a shared outer snapshot.
                                          key: ValueKey(pages.join(',')),
                                          cache: _pageCache,
                                          images: _pagedImages,
                                          pages: pages,
                                          // Keep the committed page ready to
                                          // paint if the drag is cancelled.
                                          keepAlive: pages.contains(_page),
                                          builder: (context, pageSnapshot, retry) {
                                            if (pageSnapshot.hasError) {
                                              _onPagePaintFailed(pages);
                                              return _pageFailure(
                                                pageSnapshot.error,
                                                retry,
                                              );
                                            }
                                            if (!pageSnapshot.hasData) {
                                              if (_openingPagePending) {
                                                return const SizedBox.shrink();
                                              }
                                              return const Center(
                                                child:
                                                    CircularProgressIndicator(),
                                              );
                                            }
                                            return _pageTransition(
                                              _pageAtPosition(position),
                                              _pageStrip(
                                                pages,
                                                pageSnapshot.data!,
                                                pageAnnotations,
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            if (_pageTurnFrame case final frame?
                                when !_slidingPageTurn)
                              Positioned.fromRect(
                                rect: _pageTurnBounds,
                                child: ReaderPageTurnPreview(
                                  effect: _interactivePageTurn
                                      ? _effectiveTurnEffect
                                      : ReaderTurnEffect.curl,
                                  frame: frame,
                                  progress: _interactivePageTurn
                                      ? _pageReveal
                                      : _pageRevealProgress,
                                  axis: _turnAxis,
                                  reverse: _pageTurnReverse,
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (_controls.visible) ...[
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: toolbar != null
                        ? MediaQuery.paddingOf(context).top +
                              toolbar.preferredSize.height +
                              (phone ? 16 : 18)
                        : (compactToolbar || _usesTouchLayout ? 64 : 100),
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: phone
                                ? const [0, .83, 1]
                                : (compactToolbar ? const [0, .42, 1] : null),
                            colors: [
                              background.withValues(alpha: .92),
                              if (phone)
                                background.withValues(alpha: .94)
                              else if (compactToolbar)
                                background.withValues(alpha: .78),
                              background.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _hoverControlsSurface(
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_layout != ReaderLayout.continuous &&
                              _atLastStep &&
                              _hasVolumeEnd)
                            Material(
                              color: background.withValues(alpha: .94),
                              borderRadius: CNRadius.control,
                              child: _volumeEnd(),
                            ),
                          if (_translationEnabled && widget.onTranslate != null)
                            _translationQuickTools(),
                          ValueListenableBuilder<int?>(
                            valueListenable: _scrubPageNotifier,
                            builder: (context, scrubPage, _) => ReaderPageScrubber(
                              key: ObjectKey(_previewCache),
                              compact: phone,
                              glass:
                                  liveGlass &&
                                  (phone || _layout != ReaderLayout.continuous),
                              previews: _previewCache,
                              rotationFor: (page) =>
                                  _rotationFor(page).quarterTurns,
                              page: scrubPage ?? _page,
                              pageLabel: scrubPage == null
                                  ? _pageLabel
                                  : '${scrubPage + 1} / ${widget.document.pageCount}',
                              doublePage: _usesSpreads,
                              splitWidePages: _usesSplitWidePages,
                              rightToLeft:
                                  _direction ==
                                  ComicReadingDirection.rightToLeft,
                              showVolumeControls:
                                  !phone &&
                                  (widget.onPreviousVolume != null ||
                                      widget.onNextVolume != null ||
                                      widget.onChooseVolume != null),
                              onPreviousVolume: _canChangeVolume
                                  ? widget.onPreviousVolume
                                  : null,
                              onNextVolume: _canChangeVolume
                                  ? widget.onNextVolume
                                  : null,
                              onChooseVolume: _canChangeVolume
                                  ? widget.onChooseVolume
                                  : null,
                              previousVolumeTitle: widget.previousVolumeTitle,
                              nextVolumeTitle: widget.nextVolumeTitle,
                              onPrevious: _atFirstStep
                                  ? null
                                  : _previousReadingStep,
                              onNext: _atLastStep && !_hasVolumeEnd
                                  ? null
                                  : _nextReadingStep,
                              pageCount: widget.document.pageCount,
                              onChanged: (page) =>
                                  _scrubPageNotifier.value = page,
                              onChangeEnd: (page) {
                                _scrubPageNotifier.value = null;
                                _setPage(page);
                              },
                            ),
                          ),
                        ],
                      ),
                      top: false,
                    ),
                  ),
                ],
                if (_openingPagePending && !_volumeBusy)
                  ReaderOpeningIndicator(
                    title: widget.title,
                    onCancel: _canCancelOpening ? _closeReader : null,
                    blockBackground: _canCancelOpening,
                  ),
                if (_lookupOnly || _annotationMode || _volumeBusy)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      bottom: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_lookupOnly)
                            Material(
                              color: background.withValues(alpha: .94),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 4,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        tr('查阅模式 · 暂不更新阅读进度'),
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: _volumeBusy
                                          ? null
                                          : _continueReading,
                                      child: Text(tr('继续阅读')),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (_annotationMode)
                            Material(
                              color: background.withValues(alpha: .94),
                              borderRadius: CNRadius.control,
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _captureHint,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: CNPalette.of(
                                            context,
                                          ).textSecondary,
                                        ),
                                      ),
                                    ),
                                    if (_translationSelection ||
                                        _translationPickPage)
                                      TextButton(
                                        onPressed: _cancelTranslationSelection,
                                        child: Text(tr('取消')),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          if (widget.volumeLoadingLabel case final label?
                              when _volumeNoticeDelay == null)
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: _volumeLoading(label),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showVolumeCompletion() async {
    if (!_hasVolumeEnd ||
        _lookupOnly ||
        _showingVolumeEnd ||
        !_canChangeVolume ||
        _leavingReader ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final next = widget.onNextVolume;
    if (widget.continueOnEndTurn &&
        next != null &&
        widget.nextVolumeWarning == null) {
      final automaticEndTurn = widget.onAutomaticEndTurn;
      if (automaticEndTurn == null) {
        next();
        return;
      }
      if (automaticEndTurn()) return;
    }
    final choose = widget.nextVolumeWarning == null
        ? null
        : widget.onChooseVolume;
    final continuation = next ?? choose;
    _showingVolumeEnd = true;
    try {
      final continueNext = await cnAlert<bool>(
        context,
        title: tr('本卷已读完'),
        message: [
          continuation == null
              ? tr('当前书库没有后续卷册')
              : widget.nextVolumeTitle ?? tr('继续阅读同系列的下一本漫画。'),
          if (widget.nextVolumeWarning case final warning?) warning,
        ].join('\n\n'),
        actions: [
          CNAlertAction(label: tr('留在当前卷'), isCancel: true),
          CNAlertAction(
            value: false,
            label: widget.onReturnHome == null ? tr('结束阅读') : tr('返回主页'),
            isDefault: continuation == null,
          ),
          if (continuation != null)
            CNAlertAction(
              value: true,
              label: next == null ? tr('选择卷册…') : tr('继续阅读下一本'),
              isDefault: true,
            ),
        ],
      );
      if (!mounted) return;
      if (continueNext == true && _canChangeVolume) {
        continuation?.call();
      } else if (continueNext == false) {
        await _closeReader(onClose: widget._returnAction);
      }
    } finally {
      _showingVolumeEnd = false;
      if (mounted && !_leavingReader) _focusNode.requestFocus();
    }
  }

  Widget _volumeEnd() {
    final nextTitle = widget.nextVolumeTitle;
    final nextWarning = widget.nextVolumeWarning;
    final next = widget.onNextVolume;
    final choose = widget.onChooseVolume;
    final returnToWork = widget.onReturnFromVolumeEnd;
    final returnHome = widget.onReturnHome;
    final label = switch ((nextTitle, nextWarning)) {
      (null, _) => tr('本卷已读完 · 继续下一卷'),
      (final title?, null) => trf('继续阅读：{title}', {'title': title}),
      (final title?, _) => trf('下个已入库卷册：{title}', {'title': title}),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              if (next != null)
                TextButton.icon(
                  onPressed: _canChangeVolume ? next : null,
                  icon: const CNSystemSymbol(
                    'arrow.right',
                    fallback: CupertinoIcons.arrow_right,
                    size: 19,
                  ),
                  label: Text(tr('继续阅读下一本')),
                )
              else if (choose != null)
                TextButton(
                  onPressed: _canChangeVolume ? choose : null,
                  child: Text(tr('选择卷册…')),
                )
              else
                Text(tr('当前书库没有后续卷册')),
              if (widget.showVolumeEnd || returnHome != null)
                TextButton(
                  onPressed: () => _closeReader(onClose: widget._returnAction),
                  child: Text(
                    returnHome != null
                        ? tr('返回主页')
                        : returnToWork == null
                        ? tr('结束阅读')
                        : tr('返回作品详情'),
                  ),
                ),
            ],
          ),
          if (next != null && nextTitle != null)
            Text(
              label,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          if (nextWarning != null)
            Text(
              nextWarning,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }

  Widget _volumeLoading(String label) => Semantics(
    liveRegion: true,
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      elevation: 2,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (widget.onCancelVolume case final cancel?)
              TextButton(
                onPressed: cancel,
                child: Text(widget.conserveNetwork ? tr('取消') : tr('取消换卷')),
              ),
          ],
        ),
      ),
    ),
  );

  bool get _canOpenPageContextMenu =>
      mounted &&
      _desktopReader &&
      _applicationActive &&
      !_readerInteractionBlocked &&
      !_openingPagePending &&
      !_fullscreen._opening &&
      !_interactivePageTurn &&
      _pageTurnFrame == null &&
      _animatedPosition == null &&
      _scrubPage == null &&
      _pageTapPointer == null &&
      !_returnHomeDirectionLocked.value &&
      !_returnHomeCompleting &&
      ModalRoute.isCurrentOf(context) != false;

  Future<void> _showClickedPageMenu(Offset point) async {
    if (!_canOpenPageContextMenu) return;
    final pages = _layout == ReaderLayout.continuous
        ? _continuousImages.pages
        : _pagesFor(_page);
    for (final page in pages) {
      if (_geometryFor(page)?.containsGlobal(point) ?? false) {
        await _openPageContextMenu(page, point);
        return;
      }
    }
  }

  Future<void> _openPageContextMenu(int page, Offset point) async {
    if (!_canOpenPageContextMenu ||
        page < 0 ||
        page >= widget.document.pageCount) {
      return;
    }
    final canSaveNotes =
        widget.createAnnotation != null && widget.onSaveAnnotation != null;
    final action = await cnShowMenu<_ReaderPageAction>(
      context: context,
      globalPosition: point,
      semanticLabel: trf('第 {page} 页操作', {'page': page + 1}),
      items: [
        _pageActionItem(
          _ReaderPageAction.export,
          CupertinoIcons.square_arrow_down,
        ),
        if (canSaveNotes) ...[
          const PopupMenuDivider(height: 8),
          if (widget.annotationEditorBuilder != null)
            _pageActionItem(_ReaderPageAction.note, CupertinoIcons.doc_text),
          _pageActionItem(_ReaderPageAction.bookmark, CupertinoIcons.bookmark),
        ],
      ],
    );
    if (!_canOpenPageContextMenu) return;
    switch (action) {
      case _ReaderPageAction.export:
        await _exportPageImage(page);
      case _ReaderPageAction.note:
        await _capture(page, null, kind: AnnotationKind.pageNote);
      case _ReaderPageAction.bookmark:
        await _capture(page, null, kind: AnnotationKind.bookmark);
      case null:
        break;
    }
  }

  PopupMenuItem<_ReaderPageAction> _pageActionItem(
    _ReaderPageAction action,
    IconData icon,
  ) => PopupMenuItem(
    value: action,
    child: Row(
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 10),
        Text(action.label),
      ],
    ),
  );

  Future<void> _exportPageImage(int page) async {
    if (!_canOpenPageContextMenu ||
        page < 0 ||
        page >= widget.document.pageCount) {
      return;
    }
    final rotation = _rotationFor(page).quarterTurns;
    final filename = _pageImageFilename([page]);
    setState(() => _sharingPage = true);
    try {
      // A visible half still belongs to the original, unsplit source page.
      final bytes = await _bytesForPage(page);
      if (!mounted || _leavingReader || _volumeBusy) return;
      final png = await encodeReaderShareImage(
        [bytes],
        quarterTurns: [rotation],
      );
      if (!mounted ||
          _leavingReader ||
          _volumeBusy ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      await _savePageImage(png, filename);
    } on PlatformException catch (error) {
      _shareMessage(error.message ?? tr('无法导出页面图片，请重试。'), CNNoticeKind.error);
    } catch (_) {
      _shareMessage(tr('无法导出页面图片，请重试。'), CNNoticeKind.error);
    } finally {
      if (mounted) setState(() => _sharingPage = false);
    }
  }

  String _pageImageFilename(List<int> pages) {
    final title = String.fromCharCodes(
      (widget.title ?? '')
          .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]'), ' ')
          .trim()
          .runes
          .take(45),
    );
    final pageNumbers = pages.map((page) => page + 1).join('、');
    return trf('{title} · 第 {pageNumbers} 页.png', {
      'title': title.isEmpty ? tr('漫画') : title,
      'pageNumbers': pageNumbers,
    });
  }

  Future<void> _savePageImage(Uint8List png, String filename) async {
    final saved = await _readerShare.invokeMethod<bool>('exportPageImage', {
      'png': png,
      'filename': filename,
    });
    if (saved == true) _shareMessage(tr('已导出页面图片。'), CNNoticeKind.success);
  }

  Widget _shareMenu(ButtonStyle? toolbarButton, double iconSize) =>
      CNPopupMenuButton<_ReaderShareAction>(
        key: _shareButtonKey,
        tooltip: _isWindows ? tr('导出或复制图片') : tr('分享'),
        enabled: !_volumeBusy && !_sharingPage,
        style: toolbarButton,
        padding: toolbarButton == null
            ? const EdgeInsets.all(8)
            : EdgeInsets.zero,
        icon: CNSystemSymbol(
          'square.and.arrow.up',
          fallback: CupertinoIcons.square_arrow_up,
          size: iconSize,
        ),
        itemBuilder: (_) => _shareItems(),
        onSelected: _performShareAction,
      );

  List<PopupMenuEntry<_ReaderShareAction>> _shareItems() => [
    if (!_isWindows) ...[
      _shareItem(_ReaderShareAction.image, CupertinoIcons.square_arrow_up),
      _shareItem(_ReaderShareAction.notes, CupertinoIcons.doc_text),
      const PopupMenuDivider(height: 8),
    ],
    if (_usesAndroidSharing || _isWindows)
      _shareItem(_ReaderShareAction.export, CupertinoIcons.square_arrow_down)
    else
      _shareItem(_ReaderShareAction.photos, CupertinoIcons.photo_on_rectangle),
    _shareItem(_ReaderShareAction.copy, CupertinoIcons.doc_on_doc),
  ];

  Future<void> _openPhoneShareMenu() async {
    if (_volumeBusy || _sharingPage || _leavingReader) return;
    final action = await cnShowMenu<_ReaderShareAction>(
      context: context,
      semanticLabel: tr('分享与导出'),
      items: _shareItems(),
    );
    if (mounted && !_leavingReader && action != null) {
      await _performShareAction(action);
    }
  }

  PopupMenuItem<_ReaderShareAction> _shareItem(
    _ReaderShareAction action,
    IconData icon,
  ) => PopupMenuItem(
    value: action,
    height: 32,
    child: Row(
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 10),
        Text(action.label),
      ],
    ),
  );

  Future<List<int>?> _chooseCurrentPages() {
    final page = _layout == ReaderLayout.continuous
        ? _capturePosition()?.page ?? _page
        : _page;
    final pages = _pagesFor(page);
    return pages.length == 1 ? Future.value(pages) : _chooseSharePages(pages);
  }

  Future<void> _previewCurrentPages() async {
    if (_volumeBusy || _sharingPage) return;
    setState(() => _sharingPage = true);
    try {
      final pages = await _chooseCurrentPages();
      if (!mounted || _leavingReader || pages == null) return;
      await _viewFullPage(pages);
    } finally {
      if (mounted) setState(() => _sharingPage = false);
    }
  }

  Future<void> _performShareAction(_ReaderShareAction action) async {
    if (_volumeBusy || _sharingPage) return;
    setState(() => _sharingPage = true);
    try {
      final pages = await _chooseCurrentPages();
      if (!mounted || _leavingReader || pages == null) return;
      final text = action == _ReaderShareAction.notes
          ? _shareNotes(pages)
          : null;
      if (text == '') {
        _shareMessage(tr('所选页面没有可分享的文字笔记。'), CNNoticeKind.info);
        return;
      }
      final bytes = await Future.wait(pages.map(_bytesForPage));
      if (!mounted || _leavingReader || _volumeBusy) return;
      final png = await encodeReaderShareImage(
        bytes,
        quarterTurns: [
          for (final page in pages) _rotationFor(page).quarterTurns,
        ],
      );
      if (!mounted ||
          _leavingReader ||
          _volumeBusy ||
          ModalRoute.of(context)?.isCurrent == false)
        return;

      switch (action) {
        case _ReaderShareAction.image:
        case _ReaderShareAction.notes:
          final button = _shareButtonKey.currentContext?.findRenderObject();
          final anchor =
              button is RenderBox && button.attached && button.hasSize
              ? button.localToGlobal(button.size.center(Offset.zero))
              : null;
          await _readerShare.invokeMethod<void>('shareImage', {
            'png': png,
            if (text != null) 'text': text,
            if (anchor != null) ...{'anchorX': anchor.dx, 'anchorY': anchor.dy},
          });
        case _ReaderShareAction.photos:
          await _readerShare.invokeMethod<void>('saveToPhotos', {'png': png});
          _shareMessage(tr('已存入相册。'), CNNoticeKind.success);
        case _ReaderShareAction.export:
          await _savePageImage(png, _pageImageFilename(pages));
        case _ReaderShareAction.copy:
          await _imageClipboard.invokeMethod<void>('writeImage', {'png': png});
          _shareMessage(tr('已复制漫画图片。'), CNNoticeKind.success);
      }
    } on PlatformException catch (error) {
      _shareMessage(error.message ?? tr('无法完成此操作，请重试。'), CNNoticeKind.error);
    } catch (_) {
      _shareMessage(tr('无法处理漫画图片，请重试。'), CNNoticeKind.error);
    } finally {
      if (mounted) setState(() => _sharingPage = false);
    }
  }

  Future<List<int>?> _chooseSharePages(List<int> pages) => cnAlert<List<int>>(
    context,
    title: tr('选择漫画页面'),
    actions: [
      CNAlertAction(
        value: [pages.first],
        label: trf('左页（第 {first} 页）', {'first': pages.first + 1}),
      ),
      CNAlertAction(
        value: [pages.last],
        label: trf('右页（第 {last} 页）', {'last': pages.last + 1}),
      ),
      CNAlertAction(value: pages, label: tr('双页合并')),
      CNAlertAction(label: tr('取消'), isCancel: true),
    ],
  );

  String _shareNotes(List<int> pages) {
    final sections = <String>[];
    for (final page in pages) {
      final notes = <String>[];
      for (final note in _annotations) {
        if (note.deletedAt != null || !_annotationMatchesPage(note, page))
          continue;
        final title = note.title.trim();
        final body = note.body.trim();
        final text = [
          if (title.isNotEmpty) title,
          if (body.isNotEmpty) body,
          if (note.tags.isNotEmpty) note.tags.map((tag) => '#$tag').join(' '),
        ].join('\n');
        if (text.isNotEmpty) notes.add(text);
      }
      if (notes.isNotEmpty)
        sections.add(
          trf('第 {page} 页\n{n}', {'page': page + 1, 'n': notes.join('\n\n')}),
        );
    }
    return sections.join('\n\n');
  }

  void _shareMessage(String message, CNNoticeKind kind) {
    if (!mounted || _leavingReader) return;
    cnShowNotice(context, CNNotice(title: message, kind: kind));
  }

  Future<void> _viewFullPage(List<int> pages) async {
    final bytes = Future.wait(pages.map(_pageCache.get));
    final width = _cacheWidth(context) ~/ pages.length;
    await showDialog<void>(
      context: context,
      // Keep the original viewport and its draft mounted behind the preview.
      builder: (context) => CNDialog(
        key: const ValueKey('reader-full-page-preview'),
        insetPadding: const EdgeInsets.all(32),
        constraints: const BoxConstraints(maxWidth: 1040, maxHeight: 780),
        scrollable: false,
        titlePadding: const EdgeInsets.fromLTRB(18, 10, 12, 8),
        contentPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        title: Row(
          children: [
            Expanded(child: Text(tr('整页预览'))),
            IconButton(
              tooltip: tr('关闭整页预览'),
              style: CNCompactWindowToolbar.buttonStyle(context),
              onPressed: () => Navigator.pop(context),
              icon: const Icon(CupertinoIcons.xmark, size: 14),
            ),
          ],
        ),
        content: SizedBox(
          width: 1040,
          height: 720,
          child: FutureBuilder<List<Uint8List>>(
            future: bytes,
            builder: (_, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(_pageError(snapshot.error)));
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return InteractiveViewer(
                maxScale: 5,
                child: Row(
                  textDirection: TextDirection.ltr,
                  children: [
                    for (var index = 0; index < pages.length; index++)
                      Expanded(
                        child: Center(
                          child: RotatedBox(
                            quarterTurns: _rotationFor(
                              pages[index],
                            ).quarterTurns,
                            child: Image(
                              image: _fullPagePreviewImage(
                                pages[index],
                                snapshot.data![index],
                                width,
                              ),
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  bool _annotationMatchesPage(Annotation annotation, int pageIndex) {
    // The app scopes annotations by document before opening the reader. A
    // reopened replica may have a different runtime document ID, so the
    // stable page identity is the page-level discriminator here.
    final page = widget.document.pageAt(pageIndex);
    return annotation.pageId == page.id;
  }

  PageId _pageIdAt(int pageIndex) => widget.document.pageAt(pageIndex).id;

  NormalizedRect? _sourceRegion(Annotation note, PageId pageId) =>
      note.kind == AnnotationKind.region
      ? note.spread?.pageFor(pageId)?.region ??
            (note.pageId == pageId ? note.region : null)
      : null;

  NormalizedPoint? _sourceFocus(Annotation note, PageId pageId) {
    if (note.point case final point? when note.pageId == pageId) return point;
    if (_sourceRegion(note, pageId) case final region?) {
      return NormalizedPoint(
        (region.left + region.right) / 2,
        (region.top + region.bottom) / 2,
      );
    }
    return null;
  }

  void _revealNavigatorDestination(
    ReaderAnnotationDestination destination, {
    bool translation = false,
  }) {
    final (page: anchorPage, annotation: note) = destination;
    if (anchorPage < 0 ||
        anchorPage >= widget.document.pageCount ||
        note.documentId != widget.document.id ||
        !_annotationMatchesPage(note, anchorPage)) {
      return;
    }
    final page = note.spread?.pageFor(_pageIdAt(_page)) != null
        ? _page
        : anchorPage;
    final pageId = _pageIdAt(page);
    final focus = _sourceFocus(note, pageId);
    final half = focus != null && _isSplitPage(page)
        ? _halfForSourcePoint(page, Offset(focus.x, focus.y))
        : page == _page
        ? _splitHalf
        : 0;
    _sourceHighlightTimer?.cancel();
    _sourceHighlightTimer = null;
    _sourceRevealGeneration++;
    _revealingSource = false;
    _pendingReadingPosition = null;
    _setPage(page, initialSplitHalf: half, recordProgress: false);
    if (focus != null) _forgetAnchor();
    setState(() {
      _splitHalf = half;
      _highlightedSource = focus == null ? null : note;
      _sourceHighlightIsTranslation = translation;
      _highlightedSourcePage = focus == null ? null : pageId;
      _sourceHighlightVisible = focus != null;
      _sourceHighlightStarted = false;
    });
    _focusNode.requestFocus();
  }

  Future<void> _revealSourceRegion(int generation) async {
    if (_sourceRegionKey.currentContext case final target? when mounted) {
      _revealingSource = true;
      try {
        await Scrollable.ensureVisible(
          target,
          alignment: .25,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      } finally {
        if (generation == _sourceRevealGeneration) _revealingSource = false;
      }
    }
  }

  void _startSourceHighlightTimer() {
    if (!mounted || _sourceHighlightTimer != null || !_sourceHighlightStarted)
      return;
    _sourceHighlightTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          _sourceHighlightVisible = false;
          if (_sourceHighlightIsTranslation) {
            _highlightedSource = null;
            _highlightedSourcePage = null;
            _sourceHighlightIsTranslation = false;
          }
        });
      }
    });
  }

  Widget _sourceHighlight(
    int page, {
    bool split = false,
    ReaderPageCrop? crop,
  }) {
    final note = _highlightedSource;
    final pageId = _pageIdAt(page);
    final target = _highlightedSourcePage == pageId;
    final activeSplit = split && _usesSplitWidePages;
    if (activeSplit && !_sourceAspectRatios.containsKey(page)) {
      return const SizedBox.shrink();
    }
    if (!_sourceHighlightVisible ||
        note == null ||
        note.documentId != widget.document.id) {
      return const SizedBox.shrink();
    }
    final region = _sourceRegion(note, pageId);
    final visible = region == null
        ? null
        : _displayRegions(
            page,
            [region],
            split: activeSplit,
            crop: crop,
          ).firstOrNull;
    final point = note.pageId == pageId && note.point != null
        ? _displayPoint(page, note.point!, split: activeSplit, crop: crop)
        : null;
    if (visible == null && point == null) return const SizedBox.shrink();
    final generation = _sourceRevealGeneration;
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
              return const SizedBox.shrink();
            }
            if (target && !_sourceHighlightStarted) {
              _sourceHighlightStarted = true;
              _startSourceHighlightTimer();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || generation != _sourceRevealGeneration) return;
                if (_sourceFocus(note, pageId) case final focus?
                    when _isZoomed) {
                  _pendingAnchor = (
                    page: page,
                    id: pageId,
                    point: Offset(focus.x, focus.y),
                  );
                  _scheduleRestore();
                } else if (_layout == ReaderLayout.continuous) {
                  unawaited(_revealSourceRegion(generation));
                }
              });
            }
            // Draw the halo outside the edge. A solid box shadow underneath
            // the translucent fill would wash out the original artwork.
            Widget marker({required bool primary, bool point = false}) {
              final shape = point ? BoxShape.circle : BoxShape.rectangle;
              const highlight = Color(0xFFD97706);
              return DecoratedBox(
                key: primary ? _sourceRegionKey : null,
                decoration: BoxDecoration(
                  shape: shape,
                  border: Border.all(
                    color: const Color(0xE6FFFFFF),
                    width: 1.5,
                    strokeAlign: BorderSide.strokeAlignOutside,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: shape,
                    color: highlight.withValues(alpha: point ? .24 : .20),
                    border: Border.all(color: highlight, width: 3),
                  ),
                ),
              );
            }

            return Stack(
              children: [
                if (visible != null)
                  Positioned(
                    left: constraints.maxWidth * visible.left,
                    top: constraints.maxHeight * visible.top,
                    width:
                        constraints.maxWidth * (visible.right - visible.left),
                    height:
                        constraints.maxHeight * (visible.bottom - visible.top),
                    child: Semantics(
                      key: ValueKey(
                        target
                            ? 'source-region-highlight'
                            : 'source-region-highlight-companion',
                      ),
                      label: _sourceHighlightIsTranslation
                          ? tr('翻译来源选区')
                          : tr('笔记来源选区'),
                      child: marker(primary: target),
                    ),
                  ),
                if (point != null)
                  Positioned(
                    left: constraints.maxWidth * point.x - 11,
                    top: constraints.maxHeight * point.y - 11,
                    width: 22,
                    height: 22,
                    child: Semantics(
                      key: const ValueKey('source-point-highlight'),
                      label: tr('笔记来源位置'),
                      child: marker(primary: true, point: true),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  String get _pageLabel {
    final pages = _pagesFor(_page);
    final first = pages.reduce((a, b) => a < b ? a : b);
    final last = pages.reduce((a, b) => a > b ? a : b);
    if (_currentPageIsSplit && pages.length == 1) {
      return '${pages.first + 1}${_splitHalf == 0 ? 'a' : 'b'} / ${widget.document.pageCount}';
    }
    return pages.length == 1
        ? '${pages.first + 1} / ${widget.document.pageCount}'
        : '${first + 1}-${last + 1} / ${widget.document.pageCount}';
  }

  void _updateContinuousPage() {
    if (!mounted ||
        _layout != ReaderLayout.continuous ||
        _pendingAnchor != null ||
        _heldAnchor != null)
      return;
    final center = _viewportCenter;
    if (center == null) return;
    final closestPage = _closestContinuousPage(center);
    _lastAnchor = _capturePosition(knownPage: closestPage);
    if (closestPage == _page) return;
    _pendingReadingPosition = null;
    _translationGeneration++;
    final backwards = closestPage < _page;
    _pageTiming = null;
    setState(() {
      _clearPageDetail();
      _page = closestPage;
    });
    _pageCache.focus([closestPage], backwards: backwards);
    _reportPage(closestPage);
  }

  String? _gutterKey(List<int> pages) {
    if (pages.length == 1 && !_rotationFor(pages.single).isWide) return null;
    // The key follows the physical pairing and the orientation of each page.
    // Reading left-to-right or re-pairing pages must not crop an outer edge.
    return jsonEncode([
      for (final page in pages)
        [_pageIdAt(page).value, _rotationFor(page).quarterTurns],
    ]);
  }

  ReaderGutterBounds? _gutterBounds(List<int> pages, List<Uint8List> bytes) {
    if (_gutterMode == ReaderGutterMode.off) return null;
    final key = _gutterKey(pages);
    if (key == null) return null;
    if (_gutterMode == ReaderGutterMode.manual) {
      return _gutterMarks[key]?.forSpread(paired: pages.length == 2);
    }
    if (_detectedGutters.containsKey(key)) return _detectedGutters[key];
    if (_scanningGutter == null &&
        _canScanGutter &&
        listEquals(pages, _pagesFor(_page))) {
      _scanningGutter = key;
      final document = widget.document;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_scanGutter(document, key, pages, bytes)),
      );
    }
    return null;
  }

  ReaderGutterBounds? _visibleGutterBounds(
    List<int> pages,
    List<Uint8List> bytes,
  ) {
    final bounds = _gutterBounds(pages, bytes);
    final note = _highlightedSource;
    if (bounds == null ||
        !_sourceHighlightVisible ||
        note == null ||
        note.documentId != widget.document.id) {
      return bounds;
    }
    // Temporarily restore the seam when trimming would hide the source mark.
    for (final (index, page) in pages.indexed) {
      final pageId = _pageIdAt(page);
      final crop = _pageGutterCrop(pages, index, bounds);
      if (note.point case final point? when note.pageId == pageId) {
        if (_displayPoint(page, point) != null &&
            _displayPoint(page, point, crop: crop) == null) {
          return null;
        }
      }
      if (_sourceRegion(note, pageId) case final region?) {
        final selection = [region];
        if (_displayRegions(page, selection).isNotEmpty &&
            _displayRegions(page, selection, crop: crop).isEmpty) {
          return null;
        }
      }
    }
    return bounds;
  }

  bool get _canScanGutter =>
      !_readerInteractionBlocked &&
      _applicationActive &&
      !_openingPagePending &&
      !_interactivePageTurn &&
      _pageTurnFrame == null &&
      _animatedPosition == null;

  Future<void> _scanGutter(
    ComicDocument document,
    String key,
    List<int> pages,
    List<Uint8List> bytes,
  ) async {
    bool isCurrent() =>
        mounted &&
        identical(widget.document, document) &&
        _gutterMode == ReaderGutterMode.automatic &&
        _gutterKey(_pagesFor(_page)) == key;
    ReaderGutterBounds? result;
    try {
      if (!isCurrent() || !_canScanGutter) return;
      final turns = [for (final page in pages) _rotationFor(page).quarterTurns];
      final detectors = <ReaderGutterDetector>[];
      for (final (i, source) in bytes.indexed) {
        final image = await decodeReaderPreview(source);
        try {
          final pixels = await image.toByteData();
          if (pixels == null || !isCurrent()) return;
          detectors.add(
            ReaderGutterDetector(pixels, image.width, image.height, turns[i]),
          );
        } finally {
          image.dispose();
        }
      }
      if (detectors.length == 2) {
        final left = 1 - detectors.first.innerMargin(fromLeft: false);
        final right = detectors.last.innerMargin(fromLeft: true);
        if (left < 1 || right > 0) result = ReaderGutterBounds(left, right);
      } else {
        result = detectors.single.centerBand();
      }
    } catch (_) {
      // Unreadable samples leave the already decoded page available as-is.
    } finally {
      if (mounted && identical(widget.document, document)) {
        _scanningGutter = null;
        if (!_leavingReader && isCurrent() && _canScanGutter) {
          if (result != null) _preservePosition();
          _detectedGutters[key] = result;
          if (_detectedGutters.length > 80) {
            _detectedGutters.remove(_detectedGutters.keys.first);
          }
          if (result != null) setState(() {});
        }
      }
    }
  }

  Future<void> _openGutterTools() async {
    final pages = _pagesFor(_page);
    final key = _gutterKey(pages);
    final preview = <ReaderGutterPreviewPage>[];
    var ready = false;
    final ReaderGutterSelection? selection;
    try {
      if (key != null) {
        for (final page in pages) {
          final box = _imageKeys[page]?.currentContext?.findRenderObject();
          final painter = box is RenderCustomPaint ? box.painter : null;
          final image = box is RenderImage
              ? box.image
              : (painter is ReaderCropPainter ? painter.image : null);
          if (image == null) break;
          preview.add((image: image.clone(), rotation: _rotationFor(page)));
        }
      }
      ready = preview.length == pages.length;
      selection = await _showReaderDialog<ReaderGutterSelection>(
        (context) => ReaderGutterDialog(
          mode: _gutterMode,
          pages: ready ? preview : const [],
          bounds:
              _gutterMarks[key] ??
              (_gutterMode == ReaderGutterMode.automatic
                  ? _detectedGutters[key]
                  : null),
        ),
      );
    } finally {
      for (final page in preview) {
        page.image.dispose();
      }
    }
    if (!mounted) return;
    final result = selection;
    if (result != null) {
      ReaderGutterBounds? mark = result.bounds;
      if (mark != null &&
          (pages.length == 2
              ? mark.left == 1 && mark.right == 0
              : mark.left == mark.right)) {
        mark = null;
      }
      _changeDisplay(() {
        _gutterMode = result.mode;
        if (result.mode == ReaderGutterMode.manual && key != null && ready) {
          if (mark == null) {
            _gutterMarks.remove(key);
          } else {
            _gutterMarks[key] = mark;
          }
        }
      });
      if (result.mode == ReaderGutterMode.manual && key != null && ready) {
        widget.onGutterMarkChanged?.call(key, mark);
      }
    }
    _focusNode.requestFocus();
  }

  ReaderPageCrop? _pageGutterCrop(
    List<int> pages,
    int index,
    ReaderGutterBounds? bounds,
  ) {
    if (bounds == null) return null;
    if (pages.length == 2) {
      return index == 0
          ? ReaderPageCrop(0, bounds.left)
          : ReaderPageCrop(bounds.right, 1);
    }
    final page = pages.single;
    if (!_isSplitPage(page)) return ReaderPageCrop.removing(bounds);
    final fromLeft = _splitDisplayHalf(page);
    return ReaderPageCrop.removing(
      bounds,
      start: fromLeft / 2,
      end: (fromLeft + 1) / 2,
    );
  }

  Widget _pageStrip(
    List<int> pages,
    List<Uint8List> bytes,
    Map<PageId, List<Annotation>> pageAnnotations,
  ) {
    final plan = _pageDecodePlan(pages, bytes);
    final spreadSelection =
        pages.length == 2 &&
        _supportsSpreadCapture &&
        !_pointCapture &&
        !_translationSelection;
    final strip = Row(
      mainAxisSize: MainAxisSize.min,
      // The layout engine already supplies pages in physical left-to-right order.
      textDirection: TextDirection.ltr,
      children: [
        for (final item in plan)
          _pageStripItem(
            item,
            pageAnnotations[_pageIdAt(item.page)] ?? const [],
            spreadSelection: spreadSelection,
          ),
      ],
    );
    if (!spreadSelection || !_annotationMode || !_canCapture) return strip;
    return Stack(
      children: [
        strip,
        Positioned.fill(
          child: Builder(
            builder: (context) => AnnotationCanvas(
              key: const ValueKey('reader-spread-selection'),
              enabled: true,
              dragStartBehavior: DragStartBehavior.down,
              onRegionCreated: (region) =>
                  _captureSpreadSelection(context, pages, region),
            ),
          ),
        ),
      ],
    );
  }

  List<_PageDecode> _pageDecodePlan(List<int> pages, List<Uint8List> bytes) {
    final bounds = _visibleGutterBounds(pages, bytes);
    final crops = [
      for (var index = 0; index < pages.length; index++)
        _pageGutterCrop(pages, index, bounds),
    ];
    final flexes = [
      for (final (index, page) in pages.indexed)
        if (crops[index] case final crop? when pages.length == 2)
          (_rotationFor(page).aspectRatio * crop.width * 1000).round().clamp(
            1,
            2000,
          )
        else
          1,
    ];
    final totalFlex = flexes.fold(0, (total, flex) => total + flex);
    return [
      for (final (index, page) in pages.indexed)
        (
          page: page,
          bytes: bytes[index],
          crop: crops[index],
          flex: flexes[index],
          target: _viewportDecode(
            page,
            Size(
              _decodeViewportSize.width * flexes[index] / totalFlex,
              _decodeViewportSize.height,
            ),
            fit: _fit.boxFit,
            crop: crops[index],
            split: _usesSplitWidePages && pages.length == 1,
          ),
        ),
    ];
  }

  ReaderViewportDecode _viewportDecode(
    int page,
    Size slot, {
    required BoxFit fit,
    ReaderPageCrop? crop,
    bool split = false,
  }) => readerViewportDecode(
    slot,
    devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    fit: fit,
    rotated: _rotationFor(page).quarterTurns.isOdd,
    cropWidth: crop?.width,
    splitWide: split,
  );

  Widget _pageStripItem(
    _PageDecode item,
    List<Annotation> annotations, {
    required bool spreadSelection,
  }) => Flexible(
    flex: item.flex,
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        _pageMatte(
          item.page,
          item.bytes,
          _pageVisual(item.bytes, item.page, item.target, crop: item.crop),
        ),
        Positioned.fill(
          child: _pageAnnotationCanvas(
            item.page,
            annotations,
            allowCapture: !spreadSelection,
            crop: item.crop,
          ),
        ),
        _sourceHighlight(item.page, split: true, crop: item.crop),
      ],
    ),
  );

  Widget _pageMatte(int page, Uint8List bytes, Widget visual) {
    final superResolved = _superResolution.imageFor(page, bytes);
    return ReaderPageMatte(
      imageKey: _imageKeys[page]!,
      color: _readerWindowBackdropActive ? _readerBackground : null,
      linePainter: _linePainter,
      lineEnhancement: _lineEnhancement,
      superResolvedImage: superResolved,
      tone: _linePainter == null && superResolved == null ? null : _toneFilter,
      child: visual,
    );
  }

  Widget _pageAnnotationCanvas(
    int page,
    List<Annotation> annotations, {
    bool allowCapture = true,
    ReaderPageCrop? crop,
  }) {
    final pageId = _pageIdAt(page);
    NormalizedRect? regionOnPage(Annotation note) => note.region == null
        ? null
        : note.spread?.pageFor(pageId)?.region ??
              (note.pageId == pageId ? note.region : null);
    final draft = _draft;
    final draftRegion = draft == null ? null : regionOnPage(draft);
    final draftPoint = draft?.pageId == pageId ? draft?.point : null;
    final enabled = allowCapture && _annotationMode && !_volumeBusy;
    final canvas = AnnotationCanvas(
      enabled: enabled,
      displayMode: _annotationDisplay,
      // Keep the pointer-down corner even if a fast first movement leaves the
      // starting page. The translation selection is clipped to this one page.
      dragStartBehavior: _translationSelection
          ? DragStartBehavior.down
          : _annotationDragStart,
      regions: _displayRegions(
        page,
        annotations.map(regionOnPage).nonNulls.toList(),
        crop: crop,
      ),
      points: [
        for (final note in annotations)
          if (note.point case final point?)
            if (_displayPoint(page, point, crop: crop) case final visible?)
              visible,
      ],
      draftRegions: draftRegion == null
          ? const []
          : _displayRegions(page, [draftRegion], crop: crop),
      draftPoint: draftPoint == null
          ? null
          : _displayPoint(page, draftPoint, crop: crop),
      onPointTapped: enabled && _pointCapture
          ? (position) {
              if (_translationPickPage) {
                if (_geometryFor(page)?.containsGlobal(position) ?? false) {
                  unawaited(_translatePage(page, null));
                }
              } else {
                _capturePoint(page, position);
              }
            }
          : null,
      onRegionCreated: (region) =>
          _capture(page, _regionOnSourcePage(page, region, crop: crop)),
    );
    final rawOverlays = _translationOverlays[pageId];
    if (rawOverlays == null ||
        rawOverlays.isEmpty ||
        _translationOverlayMode == ReaderTranslationOverlayMode.hidden) {
      return canvas;
    }
    final positioned = <PositionedTranslationOverlay>[];
    for (final entry in rawOverlays) {
      final mapped = _displayRegions(page, [entry.region], crop: crop);
      if (mapped.isNotEmpty) {
        positioned.add((entry: entry, displayRegion: mapped.first));
      }
    }
    if (positioned.isEmpty) return canvas;
    final darkSurface =
        Theme.of(context).brightness == Brightness.dark ||
        _readerBackground.computeLuminance() < 0.35;
    return Stack(
      fit: StackFit.expand,
      children: [
        canvas,
        IgnorePointer(
          ignoring: _annotationMode,
          // InteractiveViewer acts before pointerSignalResolver runs. Only a
          // hit on a bubble reaches this listener, leaving the rest of the page
          // available for normal wheel paging, scrolling and zooming.
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                _transform.wheelTarget = ReaderWheelTarget.translation;
              }
            },
            child: ReaderTranslationOverlay(
              items: positioned,
              mode: _translationOverlayMode,
              badgeMode: _translationBubbleBadgeMode,
              collapsedIds: _collapsedTranslationBubbles[pageId] ?? const {},
              onToggleBubble: (blockId) =>
                  _toggleTranslationBubble(pageId, blockId),
              onOpenEntry: _canCapture && _translationEnabled
                  ? (entry) =>
                        unawaited(_translatePage(page, entry.sourceSelection))
                  : null,
              darkSurface: darkSurface,
              onClaimPointer: _claimedOverlayPointers.add,
              onReleasePointer: _claimedOverlayPointers.remove,
            ),
          ),
        ),
      ],
    );
  }

  NormalizedPoint? _displayPoint(
    int page,
    NormalizedPoint point, {
    bool split = true,
    ReaderPageCrop? crop,
  }) {
    final display = _rotationFor(page).toDisplayPoint(point);
    final projection = crop ?? (split ? _splitProjection(page) : null);
    if (projection == null) return display;
    final gap = projection.gutter;
    final x = display.x;
    if (x < projection.start ||
        x > projection.end ||
        (gap != null && x > gap.left && x < gap.right)) {
      return null;
    }
    return NormalizedPoint(projection.displayX(x), display.y);
  }

  List<NormalizedRect> _displayRegions(
    int page,
    List<NormalizedRect> regions, {
    bool split = true,
    ReaderPageCrop? crop,
  }) {
    final rotation = _rotationFor(page);
    final displayed = rotation.quarterTurns == 0
        ? regions
        : regions.map(rotation.toDisplayRect).toList();
    final projection = crop ?? (split ? _splitProjection(page) : null);
    if (projection == null) return displayed;
    return [
      for (final region in displayed)
        if (projection.displayRegion(region) case final visible?) visible,
    ];
  }

  NormalizedRect _regionOnSourcePage(
    int page,
    NormalizedRect region, {
    ReaderPageCrop? crop,
  }) {
    final projection = crop ?? _splitProjection(page);
    final display = projection?.sourceRegion(region) ?? region;
    return _rotationFor(page).toSourceRect(display);
  }

  ReaderPageCrop? _splitProjection(int page) {
    if (!_isSplitPage(page)) return null;
    final half = _splitDisplayHalf(page);
    return ReaderPageCrop(half / 2, (half + 1) / 2);
  }

  int _splitDisplayHalf(int page) => _splitHalfFromLeft(
    _interactivePageTurn && page == _interactivePreviewPage
        ? (_interactivePreviewHalf ?? _splitHalf)
        : _splitHalf,
  );

  bool get _firstSplitHalfIsLeft =>
      (_direction == ComicReadingDirection.leftToRight) != _swapSplitHalves;

  int _splitHalfFromLeft(int readingHalf) =>
      _firstSplitHalfIsLeft ? readingHalf : 1 - readingHalf;

  int _halfFor(double originalX) {
    if ((originalX - .5).abs() < 1e-6) return _splitHalf;
    return (originalX < .5) == _firstSplitHalfIsLeft ? 0 : 1;
  }

  void _onPageAspectRatioDetected(int page, double ratio) {
    if (!mounted ||
        _pageDetail?.page == page ||
        !ratio.isFinite ||
        ratio <= 0) {
      return;
    }
    final firstDetection = !_sourceAspectRatios.containsKey(page);
    final rotation = ReaderPageRotation(
      quarterTurns: _rotationFor(page).quarterTurns,
      sourceAspectRatio: ratio,
    );
    final changedSpread = _standalonePages.contains(page) != rotation.isWide;
    // Rebuilding the PageController cancels the drag. Defer grouping newly
    // decoded wide pages until the destination is committed or restored.
    if (changedSpread && _usesSpreads && _interactivePageTurn) {
      _pendingSpreadAspectRatios[page] = ratio;
      return;
    }
    final currentPaged = page == _page && _layout != ReaderLayout.continuous;
    final split = _usesSplitWidePages && rotation.isWide;
    final source = _highlightedSource;
    final pageId = _pageIdAt(page);
    final sourcePage = source != null && _highlightedSourcePage == pageId;
    final firstSourceDetection = sourcePage && firstDetection;
    _sourceAspectRatios[page] = ratio;
    if (!changedSpread &&
        !(page == _page && firstDetection) &&
        !(_gutterMode != ReaderGutterMode.off &&
            firstDetection &&
            (rotation.isWide || _pagesFor(_page).contains(page))) &&
        !(currentPaged && _currentPageIsSplit != split) &&
        !firstSourceDetection)
      return;
    if (changedSpread && _usesSpreads) _preservePosition();
    setState(() {
      _updateStandalonePage(page, rotation.isWide);
      if (changedSpread && _usesSpreads) _resetPageController();
      if (currentPaged) _currentPageIsSplit = split;
      if (currentPaged && !split) _splitHalf = 0;
      if (currentPaged &&
          split &&
          firstSourceDetection &&
          _pendingAnchor == null &&
          _heldAnchor == null) {
        if (_sourceFocus(source, pageId) case final focus?) {
          _splitHalf = _halfForSourcePoint(page, Offset(focus.x, focus.y));
        }
      }
    });
    if (changedSpread && _usesSpreads) {
      _pageCache.focus(_pagesFor(_page));
      _updateReadAheadPause();
    }
  }

  Widget _pageVisual(
    Uint8List bytes,
    int pageIndex,
    ReaderViewportDecode target, {
    ReaderPageCrop? crop,
  }) {
    final rotation = _rotationFor(pageIndex);
    final split = target.splitWide;
    if (split || crop != null) {
      return _tonePage(
        _ProjectedPageImage(
          imageKey: _imageKeys[pageIndex]!,
          imageProvider: _pageImage(bytes, pageIndex, target),
          rotation: rotation,
          wide: _sourceAspectRatios.containsKey(pageIndex)
              ? rotation.isWide
              : null,
          fit: _layout == ReaderLayout.continuous
              ? BoxFit.fitWidth
              : _fit.boxFit,
          halfFromLeft: split ? _splitDisplayHalf(pageIndex) : null,
          crop: crop,
          fitAvailableWidth: _layout == ReaderLayout.continuous,
          onAspectRatioChanged: (ratio) => _onPageAspectRatioDetected(
            pageIndex,
            _readerImages.sourceAspectRatio(bytes) ?? ratio,
          ),
          onPaintReady: () => _onPagePaintReady(pageIndex),
          onPaintFailed: () => _onPagePaintFailed([pageIndex]),
          showLoadingIndicator: !_openingPagePending,
        ),
      );
    }
    return _tonePage(
      RotatedBox(
        quarterTurns: rotation.quarterTurns,
        child: Image(
          image: _pageImage(bytes, pageIndex, target),
          key: _pagedImages[pageIndex]!,
          fit: _fitForRotation(_fit.boxFit, rotation.quarterTurns),
          excludeFromSemantics: true,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, error, _) => _pageImageFailure(pageIndex, error),
          frameBuilder: (_, child, frame, _) {
            if (frame != null) _onPagePaintReady(pageIndex);
            return child;
          },
        ),
      ),
    );
  }

  static BoxFit _fitForRotation(BoxFit fit, int turns) => turns.isEven
      ? fit
      : switch (fit) {
          BoxFit.fitWidth => BoxFit.fitHeight,
          BoxFit.fitHeight => BoxFit.fitWidth,
          _ => fit,
        };

  late bool _openingPagePending;
  final _openingPainted = <int>{};
  bool get _canCancelOpening =>
      _openingPagePending && widget.onCancelOpening != null;

  void _settleOpening(List<int> pages, {bool failed = false}) {
    if (!_openingPagePending) return;
    final cache = _pageCache;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(cache, _pageCache) ||
          !_openingPagePending ||
          _leavingReader)
        return;
      final visible = _layout == ReaderLayout.continuous
          ? [_page]
          : _pagesFor(_page);
      if (!pages.any(visible.contains)) return;
      if (failed) {
        _openingPainted.removeAll(pages);
      } else {
        _openingPainted.addAll(pages);
        if (!visible.every(_openingPainted.contains)) return;
      }
      if (_openingPagePending) setState(() => _openingPagePending = false);
    });
  }

  void _onPagePaintFailed(List<int> pages) {
    _settleOpening(pages, failed: true);
    if (!_turnReady.includesAny(pages)) return;
    final generation = _turnGeneration;
    // Image error builders run during build. Do not hide retry behind either
    // the outgoing picture or a zero-opacity fade while waiting for a timeout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          generation == _turnGeneration &&
          _turnReady.includesAny(pages)) {
        setState(_stopPageTurn);
      }
    });
  }

  Widget _pageImageFailure(int page, Object error) {
    _onPagePaintFailed([page]);
    return Center(child: Text(_pageError(error), textAlign: TextAlign.center));
  }

  void _onPagePaintReady(int page) {
    if (_openingPagePending) _settleOpening([page]);
    final cache = _pageCache;
    final turnGeneration = _turnGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(cache, _pageCache)) return;
      if (page == _page || _pagesFor(_page).contains(page)) {
        _schedulePageDetail();
        _refreshSuperResolution();
      }
      if (!_interactivePageTurn &&
          turnGeneration == _turnGeneration &&
          _turnReady.ready(page)) {
        _pageReveal.forward(from: 0);
      }
      final box = _imageKeys[page]?.currentContext?.findRenderObject();
      if (_layout == ReaderLayout.continuous &&
          box is RenderCustomPaint &&
          box.painter is ReaderCropPainter &&
          page == widget.document.pageCount - 1 &&
          _hasVolumeEnd &&
          !_continuousLastImageReady) {
        setState(() => _continuousLastImageReady = true);
      }
      if (box is RenderImage && box.image != null) {
        final image = box.image!;
        final bytes = _pageCache.cachedPage(page);
        final aspect = bytes == null
            ? null
            : _readerImages.sourceAspectRatio(bytes);
        _onPageAspectRatioDetected(page, aspect ?? image.width / image.height);
      }
      _publishPendingReadingPosition();
    });
    _scheduleRestore();
    final timing = _pageTiming;
    if (timing == null || timing.page != page || _page != page) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _leavingReader ||
          !identical(cache, _pageCache) ||
          _page != page ||
          !identical(_pageTiming?.clock, timing.clock)) {
        return;
      }
      _pageTiming = null;
      _publishReadingPause();
      widget.onPageFrameReady?.call((
        fromPage: timing.fromPage,
        page: page,
        elapsed: timing.clock.elapsed,
      ));
    });
  }

  Widget _continuousPages(
    Map<PageId, List<Annotation>> pageAnnotations, {
    required bool returnGestureLocked,
  }) {
    final physics = (_isZoomed || _annotationMode || returnGestureLocked)
        ? const NeverScrollableScrollPhysics()
        : null;
    // Short placeholders can mount pages that will end up offscreen after
    // the opening image is decoded. Keep the target's slot and scroll anchor.
    final limitOpeningPages = _canCancelOpening && !_sourceCentered;
    if (!_sourceCentered && _continuousOrigin == 0) {
      return ListView.builder(
        key: ObjectKey(widget.document),
        controller: _continuousController,
        padding: EdgeInsets.zero,
        physics: physics,
        itemCount: limitOpeningPages ? 1 : widget.document.pageCount,
        itemBuilder: (_, index) => _continuousItem(index, pageAnnotations),
      );
    }
    // Anchor source lookups at their stable page. Earlier pages grow upward,
    // so resolving a long page does not move the requested source out of view.
    final origin = _continuousOrigin;
    return CustomScrollView(
      key: ValueKey((ObjectKey(widget.document), origin)),
      controller: _continuousController,
      physics: physics,
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      center: _sourceCenterKey,
      slivers: [
        if (origin > 0)
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (_, index) =>
                  _continuousItem(origin - index - 1, pageAnnotations),
              childCount: limitOpeningPages ? 0 : origin,
            ),
          ),
        SliverList(
          key: _sourceCenterKey,
          delegate: SliverChildBuilderDelegate(
            (_, index) => _continuousItem(origin + index, pageAnnotations),
            // Keep the next page available for an immediate forward scroll.
            childCount: limitOpeningPages
                ? math.min(2, widget.document.pageCount - origin)
                : widget.document.pageCount - origin,
          ),
        ),
      ],
    );
  }

  Widget _continuousItem(
    int index,
    Map<PageId, List<Annotation>> pageAnnotations,
  ) => ReaderPageViewport(
    key: ValueKey(index),
    cache: _pageCache,
    images: _continuousImages,
    pages: [index],
    builder: (context, snapshot, retry) {
      if (!snapshot.hasData) {
        if (snapshot.hasError) _onPagePaintFailed([index]);
        return SizedBox(
          height: 240,
          child: Center(
            child: snapshot.hasError
                ? _pageFailure(snapshot.error, retry)
                : _openingPagePending
                ? null
                : const CircularProgressIndicator(),
          ),
        );
      }
      final bounds = _visibleGutterBounds([index], snapshot.data!);
      final page = _continuousPage(
        index,
        snapshot.data!.single,
        pageAnnotations,
        crop: bounds == null ? null : ReaderPageCrop.removing(bounds),
      );
      if (!_hasVolumeEnd || index != widget.document.pageCount - 1) return page;
      return Column(
        children: [
          page,
          if (_continuousLastImageReady) ...[
            _volumeEnd(),
            SizedBox(
              height:
                  ReaderPageScrubber.overlayHeight(context) +
                  MediaQuery.paddingOf(context).bottom,
            ),
          ],
        ],
      );
    },
  );

  Widget _continuousPage(
    int page,
    Uint8List bytes,
    Map<PageId, List<Annotation>> pageAnnotations, {
    ReaderPageCrop? crop,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _continuousPageMaxWidth),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final rotation = _rotationFor(page);
            final target = _viewportDecode(
              page,
              Size(
                math.min(_decodeViewportSize.width, _continuousPageMaxWidth),
                0,
              ),
              fit: BoxFit.fitWidth,
              crop: crop,
            );
            return Stack(
              children: [
                _pageMatte(
                  page,
                  bytes,
                  crop != null
                      ? _pageVisual(bytes, page, target, crop: crop)
                      : _tonePage(
                          RotatedBox(
                            quarterTurns: rotation.quarterTurns,
                            child: Image(
                              image: _pageImage(bytes, page, target),
                              key: _continuousImages[page]!,
                              fit: _fitForRotation(
                                BoxFit.fitWidth,
                                rotation.quarterTurns,
                              ),
                              excludeFromSemantics: true,
                              gaplessPlayback: true,
                              width: rotation.quarterTurns.isEven
                                  ? double.infinity
                                  : null,
                              height: rotation.quarterTurns.isOdd
                                  ? constraints.maxWidth
                                  : null,
                              filterQuality: FilterQuality.medium,
                              errorBuilder: (_, error, _) =>
                                  _pageImageFailure(page, error),
                              frameBuilder:
                                  (context, child, frame, synchronous) {
                                    final ready = frame != null;
                                    if (page == widget.document.pageCount - 1 &&
                                        _hasVolumeEnd &&
                                        ready != _continuousLastImageReady) {
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                            if (!mounted) return;
                                            final box = _continuousImages[page]
                                                ?.currentContext
                                                ?.findRenderObject();
                                            final hasImage =
                                                box is RenderImage &&
                                                box.image != null;
                                            if (hasImage !=
                                                _continuousLastImageReady) {
                                              setState(
                                                () =>
                                                    _continuousLastImageReady =
                                                        hasImage,
                                              );
                                            }
                                          });
                                    }
                                    if (ready) _onPagePaintReady(page);
                                    return child;
                                  },
                            ),
                          ),
                        ),
                ),
                Positioned.fill(
                  child: _pageAnnotationCanvas(
                    page,
                    pageAnnotations[_pageIdAt(page)] ?? const [],
                    crop: crop,
                  ),
                ),
                _sourceHighlight(page, crop: crop),
              ],
            );
          },
        ),
      ),
    ),
  );

  static Widget _pageFailure(Object? error, VoidCallback retry) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_pageError(error), textAlign: TextAlign.center),
        TextButton.icon(
          onPressed: retry,
          icon: const CNSystemSymbol(
            'arrow.clockwise',
            fallback: CupertinoIcons.arrow_clockwise,
            size: 16,
          ),
          label: Text(tr('重试')),
        ),
      ],
    ),
  );

  static String _pageError(Object? error) {
    if (error is ComicPageUnavailable) return error.message;
    if (error is SourceException) {
      return switch (error.kind) {
        SourceErrorKind.cancelled => tr('来源已断开或请求已取消，请从书库重新打开。'),
        SourceErrorKind.offline => tr('来源当前离线，请重新打开漫画重试。'),
        SourceErrorKind.timeout => tr('页面加载超时，请重新打开漫画重试。'),
        SourceErrorKind.unauthorized => tr('来源需要重新授权，请检查来源账户。'),
        SourceErrorKind.forbidden => tr('无法访问该文件，书库数据已保留。'),
        SourceErrorKind.originalUnavailable => tr('当前来源限制访问此文件的原件。'),
        SourceErrorKind.notFound => tr('该文件已不可用，书库数据已保留。'),
        SourceErrorKind.integrity => tr('文件内容已改变或校验失败，原阅读记录仍保留。'),
        SourceErrorKind.rangeUnsupported => tr('此文件暂时无法在线读取。可从书库尝试下载整本后阅读。'),
        _ => tr('来源不可用，请检查来源账户后重试。'),
      };
    }
    if (error is AccountException) return tr('来源账户异常，请检查来源账户。');
    return tr('无法读取此页，图片或漫画文件可能已损坏。');
  }

  static int _cacheWidth(BuildContext context) =>
      readerPageDecodeWidth(MediaQuery.sizeOf(context).width);
}

enum _ReaderPageAction {
  export('导出此页图片…'),
  note('整页笔记'),
  bookmark('页面书签');

  const _ReaderPageAction(this._label);
  final String _label;
  String get label => tr(_label);
}

enum _ReaderShareAction {
  image('分享图片…'),
  notes('分享图片和笔记…'),
  photos('存入相册'),
  export('保存图片…'),
  copy('复制漫画图片');

  const _ReaderShareAction(this._label);
  final String _label;
  String get label => tr(_label);
}

enum _ReaderPanelDestination { gutter, setDefaults, translation }

enum _ReaderTranslationAction {
  enable('开启翻译辅助'),
  region('框选翻译'),
  page('翻译当前页（原始整页）'),
  reopen('重新打开上次翻译'),
  cancel('退出翻译选区'),
  disable('关闭翻译辅助');

  const _ReaderTranslationAction(this._label);
  final String _label;
  String get label => tr(_label);
}

enum _ReaderRotation {
  left('向左旋转 90°', -1, ReaderShortcut.rotateLeft),
  right('向右旋转 90°', 1, ReaderShortcut.rotateRight),
  upsideDown('旋转 180°', 2),
  reset('恢复原始方向', 0);

  const _ReaderRotation(this._label, this.turns, [this.shortcut]);
  final String _label;
  String get label => tr(_label);
  final int turns;
  final ReaderShortcut? shortcut;
}

enum _ReaderCapture {
  quick('收藏画面'),
  region('画面笔记', ReaderShortcut.captureRegion),
  point('点批注'),
  page('整页笔记', ReaderShortcut.capturePage),
  spread('双页整页笔记'),
  bookmark('页面书签'),
  cancel('退出批注模式');

  const _ReaderCapture(this._label, [this.shortcut]);
  final String _label;
  String get label => tr(_label);
  final ReaderShortcut? shortcut;
}

enum ReaderFit {
  page('适合整页'),
  height('适合高度'),
  width('适合宽度');

  const ReaderFit(this._label);
  final String _label;
  String get label => tr(_label);

  BoxFit get boxFit => switch (this) {
    ReaderFit.page => BoxFit.contain,
    ReaderFit.height => BoxFit.fitHeight,
    ReaderFit.width => BoxFit.fitWidth,
  };
}

class _ReturnHomeIndicator extends StatelessWidget {
  const _ReturnHomeIndicator({
    required this.down,
    required this.distance,
    required this.progress,
    required this.returnsHome,
  });

  final bool down, returnsHome;
  final double distance;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final ready = progress >= 1;
    final action = returnsHome ? tr('返回主页') : tr('关闭阅读器');
    final color = ready ? palette.accent : palette.textPrimary;
    final center = math.min(distance / 2, 58.0);
    final size = math.min(distance * .63, 32.0);
    return IgnorePointer(
      child: ColoredBox(
        color: palette.canvas,
        child: Align(
          alignment: down ? Alignment.topCenter : Alignment.centerLeft,
          child: Padding(
            padding: down
                ? EdgeInsets.only(top: center - size / 2)
                : EdgeInsets.only(left: center - size / 2),
            child: SizedBox.square(
              dimension: size,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    key: const ValueKey('reader-return-progress'),
                    value: progress,
                    color: color,
                    backgroundColor: palette.textSecondary.withValues(
                      alpha: .24,
                    ),
                    strokeWidth: math.min(size / 5, 2.5),
                    strokeCap: StrokeCap.round,
                    semanticsLabel: ready
                        ? trf('松手{action}', {'action': action})
                        : action,
                  ),
                  ExcludeSemantics(
                    child: Icon(
                      ready
                          ? CupertinoIcons.check_mark
                          : returnsHome
                          ? CupertinoIcons.house
                          : CupertinoIcons.chevron_back,
                      color: color,
                      size: size * .52,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum ReaderLayout { horizontal, vertical, continuous }

enum ComicReadingDirection { leftToRight, rightToLeft }

typedef _ReaderAnchor = ({int page, PageId id, Offset point});
typedef _SpreadCrop = ({int page, NormalizedRect source, Rect destination});

class _ProjectedPageImage extends StatefulWidget {
  const _ProjectedPageImage({
    required this.imageKey,
    required this.imageProvider,
    required this.rotation,
    required this.wide,
    required this.fit,
    required this.halfFromLeft,
    required this.crop,
    required this.fitAvailableWidth,
    required this.onAspectRatioChanged,
    required this.onPaintReady,
    required this.onPaintFailed,
    required this.showLoadingIndicator,
  });

  final GlobalKey imageKey;
  final ImageProvider imageProvider;
  final ReaderPageRotation rotation;
  final bool? wide;
  final BoxFit fit;
  final int? halfFromLeft;
  final ReaderPageCrop? crop;
  final bool fitAvailableWidth;
  final ValueChanged<double> onAspectRatioChanged;
  final VoidCallback onPaintReady;
  final VoidCallback onPaintFailed;
  final bool showLoadingIndicator;

  @override
  State<_ProjectedPageImage> createState() => _ProjectedPageImageState();
}

class _ProjectedPageImageState extends State<_ProjectedPageImage> {
  ui.Image? _image;
  bool _failed = false;
  ImageStream? _stream;
  late final ImageStreamListener _listener = ImageStreamListener(
    (info, _) {
      if (!mounted) {
        info.dispose();
        return;
      }
      final image = info.image.clone();
      info.dispose();
      final oldImage = _image;
      setState(() => _image = image);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldImage?.dispose();
        if (mounted) widget.onAspectRatioChanged(image.width / image.height);
      });
    },
    onError: (Object error, StackTrace? stackTrace) {
      if (mounted) setState(() => _failed = true);
    },
  );

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(covariant _ProjectedPageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageProvider != widget.imageProvider) {
      _listen();
    }
  }

  void _listen() {
    final stream = widget.imageProvider.resolve(const ImageConfiguration());
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _failed = false;
    _stream = stream;
    stream.addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      if (_failed) {
        widget.onPaintFailed();
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(CupertinoIcons.photo, size: 28),
                const SizedBox(height: 8),
                Text(tr('无法读取此页，图片或漫画文件可能已损坏。'), textAlign: TextAlign.center),
              ],
            ),
          ),
        );
      }
      if (!widget.showLoadingIndicator) return const SizedBox.shrink();
      return const Center(child: CircularProgressIndicator());
    }
    widget.onPaintReady();
    final turns = widget.rotation.quarterTurns;
    final width = (turns.isOdd ? image.height : image.width).toDouble();
    final height = (turns.isOdd ? image.width : image.height).toDouble();
    final half = widget.halfFromLeft;
    final showHalf = half != null && (widget.wide ?? (width > height));
    final crop = widget.crop;
    if (!showHalf && crop == null) {
      return RotatedBox(
        quarterTurns: turns,
        child: RawImage(
          key: widget.imageKey,
          image: image,
          fit: _ComicReaderScreenState._fitForRotation(widget.fit, turns),
        ),
      );
    }
    final rotation = ReaderPageRotation(
      quarterTurns: turns,
      sourceAspectRatio: image.width / image.height,
    );
    final projection = crop ?? ReaderPageCrop(half! / 2, (half + 1) / 2);
    final painter = crop == null
        ? _SplitHalfPainter(image: image, rotation: rotation, crop: projection)
        : ReaderCropPainter(image: image, rotation: rotation, crop: projection);
    final canvas = SizedBox(
      width: width * projection.width,
      height: height,
      child: CustomPaint(key: widget.imageKey, painter: painter),
    );
    final fitted = FittedBox(fit: widget.fit, child: canvas);
    return widget.fitAvailableWidth
        ? SizedBox(width: double.infinity, child: fitted)
        : fitted;
  }
}

class _SplitHalfPainter extends ReaderCropPainter {
  const _SplitHalfPainter({
    required super.image,
    required super.rotation,
    required super.crop,
  });
}
