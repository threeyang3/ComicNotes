import 'reader_drag_turn.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderCustomPaint, RenderImage, ScrollCacheExtent;
import 'package:flutter/services.dart';

import 'annotation_canvas.dart';
import 'reader_core.dart';
import 'reader_opening_indicator.dart';
import 'reader_preferences.dart';
import 'reader_navigator.dart';
import 'reader_page_cache.dart';
import 'reader_preview_cache.dart';
import 'reader_image.dart';
import 'reader_page_rotation.dart';
import 'reader_share_image.dart';
import 'reader_page_curl.dart';
import 'reader_page_slide.dart';

/// Owns fullscreen for a reading route, including its in-place volume changes.
class ReaderFullscreenSession {
  static const _channel = MethodChannel('comicnotes/reader-window');
  static ReaderFullscreenSession? _observer;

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

  void close() {
    _closed = true;
    if (identical(_observer, this)) {
      _observer = null;
      _channel.setMethodCallHandler(null);
    }
    if (_ownsFullscreen) unawaited(_exit().catchError((Object _) {}));
  }
}

class ComicReaderScreen extends StatefulWidget {
  const ComicReaderScreen({
    super.key,
    required this.document,
    this.initialPage = 0,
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
    this.annotations = const [],
    this.navigatorAnnotations,
    this.onNavigateToAnnotation,
    this.chapterProvider,
    this.onEditDocument,
    this.onRegionCreated,
    this.createAnnotation,
    this.createSpreadAnnotation,
    this.onSpreadImageCaptured,
    this.onSaveAnnotation,
    this.onQuickAnnotationSaved,
    this.annotationEditorBuilder,
    this.confirmDiscardAnnotation,
    this.preferences = const ReaderPreferences(),
    this.controlsAutoHideSeconds = 3,
    this.onPreferencesChanged,
    this.onSetDefaults,
    this.onResetPreferences,
    this.pageRotations = const {},
    this.onPageRotationChanged,
    this.onPreviousVolume,
    this.onNextVolume,
    this.onChooseVolume,
    this.previousVolumeTitle,
    this.nextVolumeTitle,
    this.nextVolumeWarning,
    this.showVolumeEnd = false,
    this.volumeLoadingLabel,
    this.onCancelVolume,
    this.onReturnFromVolumeEnd,
    this.onReturnHome,
    this.onReadingPausedChanged,
    this.fullscreenSession,
  });

  final ReaderPreferences preferences;

  /// Inactivity before controls revealed by tapping the page are hidden.
  final int controlsAutoHideSeconds;
  final ValueChanged<ReaderPreferences>? onPreferencesChanged, onSetDefaults;
  final ReaderPreferences Function()? onResetPreferences;
  final Map<PageId, ReaderPageRotation> pageRotations;
  final void Function(PageId page, ReaderPageRotation? rotation)?
  onPageRotationChanged;
  final VoidCallback? onPreviousVolume, onNextVolume, onChooseVolume;
  final String? previousVolumeTitle, nextVolumeTitle, nextVolumeWarning;
  final bool showVolumeEnd;
  final String? volumeLoadingLabel;
  final VoidCallback? onCancelVolume, onReturnFromVolumeEnd;
  final VoidCallback? onReturnHome;

  /// Pauses active reading while an embedded editor or native panel is used.
  /// Modal Flutter routes and application lifecycle are observed by the host.
  final ValueChanged<bool>? onReadingPausedChanged;
  final ReaderFullscreenSession? fullscreenSession;
  final ComicDocument document;

  /// Show opening feedback until the initial viewport renders or fails.
  final bool showOpeningIndicator;
  final VoidCallback? onCancelOpening;
  final String? title;
  final String? subtitle;
  final int initialPage;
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

  /// Reports the current page anchor and whether its visible group contains
  /// the last page, including the first frame of normal reading.
  final void Function(int pageIndex, bool completed)? onProgressChanged;
  final List<Annotation> annotations;

  /// Reads current bookmarks and notes across the series when navigation opens.
  final List<ReaderNavigatorAnnotation> Function()? navigatorAnnotations;

  /// Returns a page in this document, or null after handling a volume switch.
  final Future<int?> Function(Annotation)? onNavigateToAnnotation;
  final List<ComicChapter> Function()? chapterProvider;
  final Future<int?> Function(int pageIndex, int quarterTurns)? onEditDocument;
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
  late int _page = widget.initialPage.clamp(
    0,
    widget.document.pages.length - 1,
  );
  ({int? fromPage, int page, Stopwatch clock})? _pageTiming;
  final _readerImages = ReaderImageScope();
  late final ReaderPageCache _pageCache = ReaderPageCache(
    readPage: widget.document.readPage,
    pageCount: widget.document.pageCount,
    onEvicted: _readerImages.evict,
  );
  late final _previewCache = ReaderPreviewCache(pages: _pageCache);

  @override
  void initState() {
    super.initState();
    _openingPagePending = widget.showOpeningIndicator;
    CNModalActivity.active.addListener(_modalActivityChanged);
    _pageReveal = AnimationController(
      vsync: this,
      value: 1,
      duration: const Duration(milliseconds: 150),
    )..addStatusListener(_pageRevealStatusChanged);
    _trackpadHomePull = AnimationController.unbounded(vsync: this);
    WidgetsBinding.instance.addObserver(this);
    _applyPreferences(widget.preferences);
    if (widget.onPageFrameReady != null) {
      _pageTiming = (
        fromPage: null,
        page: _page,
        clock: widget.openPageClock ?? (Stopwatch()..start()),
      );
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _applicationActive =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _listenForTrackpadHomeGestures();
    _updateReadAheadPause();
    _pageCache.focus(_pagesFor(_page));
    if (!_canCancelOpening) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _reportInitialProgress(),
      );
    }
  }

  void _reportInitialProgress() {
    if (!mounted || _lookupOnly || _leavingReader) return;
    widget.onProgressChanged?.call(
      _page,
      _pagesFor(_page).contains(widget.document.pageCount - 1),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reducePageMotion &&
        (_animatedPosition != null ||
            _pageTurnFrame != null ||
            _revealPage != null ||
            _pageReveal.isAnimating)) {
      _stopPageTurn();
    }
    _scheduleControlsHide();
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
    if ((oldWidget.onReturnHome != null) != (widget.onReturnHome != null)) {
      _listenForTrackpadHomeGestures();
    }
    if (_tapRevealedControls &&
        oldWidget.controlsAutoHideSeconds != widget.controlsAutoHideSeconds) {
      _cancelControlsHide();
    }
    if ((oldWidget.volumeLoadingLabel != null) != _volumeBusy) {
      if (_volumeBusy) _stopPageTurn();
      _updateReadAheadPause();
      if (_volumeBusy) _focusNode.requestFocus();
    }
  }

  @override
  void didHaveMemoryPressure() {
    if (!mounted) return;
    _pageCache.trimMemory();
    _previewCache.clear();
    setState(() {
      _pageTurnMemoryPressure = Stopwatch()..start();
      _stopPageTurn();
    });
    _readerImages.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _applicationActive = state == AppLifecycleState.resumed;
    if (!_applicationActive) {
      _pointersDown.clear();
      _clearPageTap();
      _clearRecentControlTap();
      _lastPageTapAt = null;
      _lastPageTapPosition = null;
      _cancelTrackpadHomeGesture(immediately: true);
    }
    if (!_applicationActive && mounted) setState(_stopPageTurn);
    _scheduleControlsHide();
    _updateReadAheadPause();
  }

  void _updateReadAheadPause() => _pageCache.setReadAheadPaused(
    _leavingReader ||
        _volumeBusy ||
        !_applicationActive ||
        _pageTurnFrame != null,
  );

  late PageController _pageController = PageController(
    initialPage: _positionForPage(_page),
  );
  late final AnimationController _pageReveal;
  late final _pageRevealProgress = _pageReveal.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );
  int? _revealPage;
  int _turnGeneration = 0;
  int? _animatedPosition;
  final _pageTurnViewportKey = GlobalKey();
  ReaderCurlFrame? _pageTurnFrame;
  Rect _pageTurnBounds = Rect.zero;
  final _pageTurnAwaitingPages = <int>{};
  Timer? _pageTurnWaitTimer;
  Stopwatch? _pageTurnMemoryPressure;
  bool _pageTurnReverse = false;
  bool _slidingPageTurn = false;
  bool _interactivePageTurn = false;
  bool _interactivePageTurnCompleting = false;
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
  Duration? _lastPageTapAt;
  Offset? _lastPageTapPosition;
  bool _pageTapMoved = false;
  _ReaderControlTap? _recentControlTap;
  Timer? _doubleTapTimer;
  int _nativePanelDepth = 0;
  bool? _reportedReadingPaused;
  bool _readingPauseScheduled = false;
  final _continuousController = ScrollController(keepScrollOffset: false);
  late final List<Annotation> _annotations = [...widget.annotations];
  bool _annotationMode = false;
  bool _quickCapture = false;
  Annotation? _draft;
  bool _savingCapture = false;
  bool _allowClose = false;
  bool _leavingReader = false;
  bool _continuousLastImageReady = false;
  bool get _volumeBusy => widget.volumeLoadingLabel != null;
  bool get _canChangeVolume => !_volumeBusy && !_savingCapture;
  bool get _canCapture => _canChangeVolume && _draft == null;
  bool get _supportsSpreadCapture =>
      widget.createSpreadAnnotation != null &&
      widget.onSpreadImageCaptured != null;
  bool get _showsSpreadCapture =>
      _supportsSpreadCapture && _pagesFor(_page).length == 2;
  String get _captureHint {
    final target = _showsSpreadCapture ? '框选单页或跨两页的画面' : '框选画面';
    return _quickCapture
        ? '拖动${target}后直接收藏 · 按 Esc 取消选区'
        : '拖动$target，在侧栏记录笔记 · 按 Esc 取消选区';
  }

  bool get _hasVolumeEnd =>
      widget.showVolumeEnd ||
      widget.onNextVolume != null ||
      widget.onReturnHome != null;
  late bool _lookupOnly = widget.lookupOnly;
  bool _sourceHighlightVisible = true;
  bool _sourceHighlightStarted = false;
  bool _sourcePageWidthKnown = false;
  Timer? _sourceHighlightTimer;
  final _sourceRegionKey = GlobalKey();
  final _sourceCenterKey = GlobalKey();
  late int _continuousOrigin = widget.initialPage.clamp(
    0,
    widget.document.pageCount - 1,
  );
  bool get _sourceCentered =>
      widget.sourceAnnotation != null || widget.lookupOnly;

  void _continueReading() {
    setState(() => _lookupOnly = false);
    if (widget.onContinueReading case final callback?) {
      callback(_page);
    } else {
      widget.onPageChanged?.call(_page);
    }
    widget.onProgressChanged?.call(
      _page,
      _pagesFor(_page).contains(widget.document.pageCount - 1),
    );
    _focusNode.requestFocus();
  }

  void _reportPage(int page) {
    if (_canCancelOpening || _leavingReader) return;
    if (_lookupOnly) {
      widget.onLookupPageChanged?.call();
      return;
    }
    widget.onPageChanged?.call(page);
    widget.onProgressChanged?.call(
      page,
      _pagesFor(page).contains(widget.document.pageCount - 1),
    );
  }

  Future<void> _capture(
    int pageIndex,
    NormalizedRect? region, {
    AnnotationKind kind = AnnotationKind.region,
  }) async {
    if (!_canCapture) return;
    final create = widget.createAnnotation;
    if (create == null) {
      if (region == null) return;
      final note = await widget.onRegionCreated?.call(
        pageIndex,
        _pageIdAt(pageIndex),
        region,
      );
      if (mounted) {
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
        (kind == AnnotationKind.region && _quickCapture) ||
        kind == AnnotationKind.bookmark;
    if (!saveImmediately) _preservePosition();
    setState(() {
      _draft = draft;
      _annotationMode = false;
      _savingCapture = saveImmediately;
    });
    if (!saveImmediately) return;
    try {
      await widget.onSaveAnnotation!(draft);
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingCapture = false);
      cnShowNotice(
        context,
        const CNNotice(title: '未能保存，已保留选区。请在侧栏重试。', kind: CNNoticeKind.error),
      );
      return;
    }
    if (!mounted) return;
    _savedAnnotation(draft);
    final showNamingPrompt = widget.onQuickAnnotationSaved;
    if (showNamingPrompt != null) {
      showNamingPrompt(
        draft,
        (saved) {
          if (!mounted ||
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
          if (mounted) _focusNode.requestFocus();
        },
      );
      return;
    }
    cnShowNotice(
      context,
      CNNotice(
        title: kind == AnnotationKind.bookmark ? '已添加页面书签' : '已收藏画面',
        kind: CNNoticeKind.success,
      ),
      fallbackDuration: const Duration(seconds: 2),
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
    final local = Rect.fromLTRB(
      selection.left * box.size.width,
      selection.top * box.size.height,
      selection.right * box.size.width,
      selection.bottom * box.size.height,
    );
    final global = MatrixUtils.transformRect(box.getTransformTo(null), local)
        .intersect(
          MatrixUtils.transformRect(
            viewport.getTransformTo(null),
            Offset.zero & viewport.size,
          ),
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
    final Annotation draft;
    try {
      final bytes = await Future.wait(
        parts.map((part) => _bytesForPage(part.page)),
      );
      if (!mounted) return;
      final png = await encodeReaderSpreadCapture(bytes, spread);
      if (!mounted) return;
      draft = create(
        primary.page,
        _pageIdAt(primary.page),
        kind == AnnotationKind.region ? primary.source : null,
        kind,
        spread,
      );
      deliver(draft.id, png);
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingCapture = false);
      _showSpreadCaptureError();
      return;
    }
    await _presentCapture(draft);
  }

  void _showSpreadCaptureError() => cnShowNotice(
    context,
    const CNNotice(title: '未能获取双页画面，请等页面加载后重试。', kind: CNNoticeKind.error),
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
    if (_volumeBusy) widget.onCancelVolume?.call();
    if (_draft != null &&
        !(await widget.confirmDiscardAnnotation?.call() ?? false)) {
      return;
    }
    if (!mounted || route?.isCurrent == false) return;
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
    _leavingReader = true;
    _stopPageTurn();
    _updateReadAheadPause();
  }

  bool get _readerInteractionBlocked =>
      _annotationMode ||
      _draft != null ||
      _savingCapture ||
      _sharingPage ||
      _editorialOpen ||
      _volumeBusy ||
      _leavingReader ||
      CNModalActivity.active.value ||
      _nativePanelDepth > 0;

  bool get _readingPaused =>
      _readerInteractionBlocked ||
      _pageTiming != null ||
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
      _clearRecentControlTap();
      _cancelTrackpadHomeGesture(immediately: true);
    }
    _publishReadingPause();
    if (mounted) _scheduleControlsHide();
  }

  Future<String?> _showNativePanel(CNNativePanel panel) async {
    setState(() => _nativePanelDepth++);
    try {
      return await panel.show();
    } finally {
      if (mounted) setState(() => _nativePanelDepth--);
    }
  }

  Widget _withAnnotationEditor(Widget reader) {
    final draft = _draft;
    final builder = widget.annotationEditorBuilder;
    if (draft == null || builder == null || _savingCapture) return reader;
    final editor = ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: IgnorePointer(
        ignoring: _volumeBusy,
        child: ExcludeFocus(
          excluding: _volumeBusy,
          child: builder(context, draft, () {
            _preservePosition();
            _releaseSpreadImage(draft);
            setState(() => _draft = null);
            _focusNode.requestFocus();
          }, _savedAnnotation),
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
  bool _currentPageIsWide = false;
  int _splitHalf = 0;
  late final _pageRotations = Map<PageId, ReaderPageRotation>.of(
    widget.pageRotations,
  );
  final _sourceAspectRatios = <int, double>{};
  late List<int> _standalonePages =
      _pageRotations.isEmpty
            ? []
            : [
                for (final page in widget.document.documentPages)
                  if (_pageRotations[page.id]?.isWide ?? false) page.pageIndex,
              ]
        ..sort();
  int _spreadRevision = 0;
  late final FocusNode _focusNode = FocusNode(debugLabel: 'comic-reader');
  final _viewportKey = GlobalKey();
  final _pagedImages = <int, GlobalKey>{};
  final _continuousImages = <int, GlobalKey>{};
  // Keep the original point across reversible display changes, even when an
  // unzoomed page cannot put that point at the center of the viewport.
  _ReaderAnchor? _heldAnchor, _pendingAnchor, _lastAnchor;
  bool _restoreScheduled = false, _restoringScroll = false;
  late final List<PageReference> _pageReferences = [
    for (var index = 0; index < widget.document.pageCount; index++)
      PageReference(
        documentId: widget.document.id,
        pageId: _pageIdAt(index),
        pageIndex: index,
      ),
  ];
  int? _scrubPage;
  final _transform = TransformationController();
  Size _viewportSize = Size.zero;
  double _zoomScale = 1, _brightness = 1;
  late ReaderTone _tone;
  bool _focusMode = false;
  bool _hoverControls = false;
  bool _tapRevealedControls = false;
  bool _pointerAtEdge = false;
  final _hoveredControlRegions = <bool>{};
  final _pointersDown = <int>{};
  Timer? _controlsHideTimer;
  bool get _controlsVisible =>
      !_focusMode || _hoverControls || _tapRevealedControls;
  bool _sharingPage = false;
  final _shareToolbar = GlobalKey();
  late final _fullscreen =
      widget.fullscreenSession ?? ReaderFullscreenSession();
  static const _readerShare = MethodChannel('comicnotes/reader-share');
  static const _imageClipboard = MethodChannel('comicnotes/image-clipboard');
  bool get _isNativeMacOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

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
    turnEffect: _turnEffect.name,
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
    _tone = value.tone;
    _turnEffect = ReaderTurnEffect.values.byName(value.turnEffect);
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

  bool _isSplitPage(int page) =>
      _splitWidePages &&
      !_usesSpreads &&
      _layout != ReaderLayout.continuous &&
      _rotationFor(page).isWide;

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

  void _rotatePage(_ReaderRotation action) {
    if (!_canRotate) return;
    final page = _layout == ReaderLayout.continuous
        ? _capturePosition()?.page ?? _page
        : _page;
    final previous = _rotationFor(page);
    final turns = action == _ReaderRotation.reset
        ? 0
        : (previous.quarterTurns + action.turns) % 4;
    if (turns == previous.quarterTurns) return;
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
    _focusNode.requestFocus();
  }

  int _spreadStart(int page) =>
      _layoutEngine.pageAtPosition(_layoutEngine.positionForPage(page));

  void _zoom(double scale, {Offset? anchor}) {
    if (scale > 1.01) _cancelTrackpadHomeGesture();
    _stopPageTurn();
    _forgetAnchor();
    final target = scale.clamp(1.0, 4.0);
    final point = anchor ?? _viewportSize.center(Offset.zero);
    final scene = _transform.toScene(point);
    setState(() {
      _zoomScale = target;
      _transform.value = target == 1
          ? Matrix4.identity()
          : (Matrix4.diagonal3Values(target, target, 1)..setTranslationRaw(
              point.dx - scene.dx * target,
              point.dy - scene.dy * target,
              0,
            ));
    });
  }

  static const _navigatorTitle = '章节目录';
  static const _annotationActionPrefix = 'annotation:';
  bool _editorialOpen = false;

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

  Future<void> _openNavigator() async {
    final annotations =
        widget.navigatorAnnotations?.call() ?? _currentNavigatorAnnotations();
    final target = CNNativeForms.available
        ? await _nativeNavigator(annotations)
        : await showDialog<Object>(
            context: context,
            builder: (_) => ReaderNavigator(
              document: widget.document,
              page: _page,
              annotations: annotations,
              chapters: widget.chapterProvider?.call(),
            ),
          );
    if (!mounted || _leavingReader || _volumeBusy) return;
    final page = switch (target) {
      final int page => page,
      final Annotation annotation =>
        widget.onNavigateToAnnotation != null
            ? await widget.onNavigateToAnnotation!(annotation)
            : annotations
                  .where((item) => item.annotation.id == annotation.id)
                  .firstOrNull
                  ?.pageIndex,
      _ => null,
    };
    if (mounted &&
        !_leavingReader &&
        !_volumeBusy &&
        page != null &&
        page >= 0 &&
        page < widget.document.pageCount) {
      _setPage(page);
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
    _cancelTrackpadHomeGesture(immediately: true);
    _stopPageTurn(resumeReadAhead: false);
    _preservePosition();
    final previousPage = _page;
    final wasContinuous = _layout == ReaderLayout.continuous;
    final oldPaging = _paging;
    setState(() {
      change();
      final anchor = _pendingAnchor;
      if (anchor != null) _page = anchor.page;
      if (_layout == ReaderLayout.continuous) {
        if (!wasContinuous) _continuousOrigin = _page;
        _currentPageIsWide = false;
      } else {
        if (anchor != null) {
          _splitHalf = _halfForSourcePoint(anchor.page, anchor.point);
        }
        _currentPageIsWide = _isSplitPage(_page);
        if (_paging != oldPaging) _resetPageController();
      }
      _scrubPage = null;
    });
    if (_lookupOnly && _page != previousPage) {
      widget.onLookupPageChanged?.call();
    }
    if (savePreferences) _savePreferences();
    _pageCache.focus(_pagesFor(_page));
    _updateReadAheadPause();
  }

  RenderBox? get _viewportBox {
    final box = _viewportKey.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  Map<int, GlobalKey> get _imageKeys =>
      _layout == ReaderLayout.continuous ? _continuousImages : _pagedImages;

  _ReaderImageGeometry? _geometryFor(int page) =>
      _ReaderImageGeometry.from(_imageKeys[page]?.currentContext);

  Offset? get _viewportCenter {
    final viewport = _viewportBox;
    return viewport?.localToGlobal(viewport.size.center(Offset.zero));
  }

  _ReaderAnchor? _capturePosition() {
    final center = _viewportCenter;
    if (center == null) return null;
    final page = _layout == ReaderLayout.continuous
        ? _closestContinuousPage(center)
        : _page;
    final point = _geometryFor(page)?.pointAt(center);
    if (point == null) return null;
    return (page: page, id: _pageIdAt(page), point: point);
  }

  int _closestContinuousPage(Offset reference) {
    var closest = _page;
    var distance = double.infinity;
    for (final page in _continuousImages.keys) {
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
          geometry.source.width == .5 &&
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
  ) async {
    final chapters =
        widget.chapterProvider?.call() ??
        widget.document.embeddedComicInfo?.chapters ??
        const [];
    final notes = <Map<String, Object?>>[];
    final bookmarks = <Map<String, Object?>>[];
    for (final (index, item) in annotations.indexed) {
      final list = item.annotation.kind == AnnotationKind.bookmark
          ? bookmarks
          : notes;
      list.add({
        'title': item.title,
        'page': item.pageIndex,
        'detail': item.detail,
        'action': '$_annotationActionPrefix$index',
      });
    }
    final panel = CNNativePanel(
      title: _navigatorTitle,
      glassBackground: true,
      dismissOnOutsideClick: true,
      items: [
        {
          'type': 'navigator',
          'currentPage': _page,
          'pageCount': widget.document.pageCount,
          'chapters': [
            for (final chapter in chapters)
              {'title': chapter.title, 'page': chapter.pageIndex},
          ],
          'notes': notes,
          'bookmarks': bookmarks,
        },
      ],
      onAction: (_, _) async {},
    );
    final result = await _showNativePanel(panel);
    if (result == null) return null;
    if (!result.startsWith(_annotationActionPrefix))
      return int.tryParse(result);
    final index = int.tryParse(
      result.substring(_annotationActionPrefix.length),
    );
    return index != null && index >= 0 && index < annotations.length
        ? annotations[index].annotation
        : null;
  }

  Future<void> _nativePictureTools() async {
    late CNNativePanel panel;
    List<Map<String, Object?>> items() => [
      {
        'type': 'choice',
        'id': 'fit',
        'label': '页面适配',
        'value': _fit.name,
        'options': [
          for (final fit in ReaderFit.values)
            {'value': fit.name, 'label': fit.label},
        ],
      },
      {'type': 'heading', 'label': '缩放 ${(_zoomScale * 100).round()}%'},
      {
        'type': 'slider',
        'id': 'zoom',
        'label': '缩放',
        'min': 1.0,
        'max': 4.0,
        'value': _zoomScale,
      },
      {'type': 'button', 'id': 'resetZoom', 'label': '重置缩放'},
      {'type': 'heading', 'label': '阅读亮度 ${(_brightness * 100).round()}%'},
      {
        'type': 'slider',
        'id': 'brightness',
        'label': '阅读亮度',
        'min': .2,
        'max': 1.0,
        'value': _brightness,
      },
      {
        'type': 'choice',
        'id': 'tone',
        'label': '页面色调',
        'value': _tone.name,
        'options': [
          for (final tone in ReaderTone.values)
            {'value': tone.name, 'label': tone.label},
        ],
      },
      {'label': 'G 章节目录 · ＋ / － 缩放 · 0 重置 · F 沉浸阅读'},
    ];
    panel = CNNativePanel(
      title: '画面调整',
      glassBackground: true,
      dismissOnOutsideClick: true,
      items: items(),
      onAction: (id, value) async {
        if (!mounted) {
          await panel.close();
          return;
        }
        switch (id) {
          case 'fit':
            final fit = ReaderFit.values.byName(value as String);
            _changeDisplay(() => _fit = fit);
          case 'zoom':
            _zoom((value as num).toDouble());
          case 'resetZoom':
            _zoom(1);
          case 'brightness':
            _setReadingBrightness((value as num).toDouble());
          case 'tone':
            _setReadingTone(ReaderTone.values.byName(value as String));
        }
        await panel.update(items());
      },
    );
    await _showNativePanel(panel);
    if (mounted) _focusNode.requestFocus();
  }

  void _setReadingBrightness(double value) {
    setState(() => _brightness = value.clamp(.2, 1));
    _savePreferences();
  }

  void _setReadingTone(ReaderTone tone) {
    if (_tone == tone) return;
    setState(() {
      _stopPageTurn();
      _tone = tone;
    });
    _savePreferences();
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

  Widget _toneChoices(VoidCallback refresh) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final tone in ReaderTone.values)
        ChoiceChip(
          avatar: CircleAvatar(
            radius: 7,
            backgroundColor: switch (tone) {
              ReaderTone.original => Colors.white,
              ReaderTone.paper => const Color(0xFFFAEDD7),
              ReaderTone.kindle => const Color(0xFFFEFAF0),
            },
          ),
          label: Text(tone.label),
          selected: _tone == tone,
          showCheckmark: false,
          onSelected: (_) {
            _setReadingTone(tone);
            refresh();
          },
        ),
    ],
  );

  Widget _readingBrightnessSlider(VoidCallback refresh) => _readerSliderOverlay(
    Slider(
      value: _brightness,
      min: .2,
      max: 1,
      divisions: 16,
      label: '${(_brightness * 100).round()}%',
      onChanged: (value) {
        _setReadingBrightness(value);
        refresh();
      },
    ),
  );

  Future<void> _openReadingBrightness() async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => CNDialog(
          maxWidth: 340,
          title: const Text('亮度与色调'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Icon(CupertinoIcons.sun_max, size: 18),
                  Text('${(_brightness * 100).round()}%'),
                ],
              ),
              _readingBrightnessSlider(() => refresh(() {})),
              const Divider(height: 24),
              const Text('页面色调', style: TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              _toneChoices(() => refresh(() {})),
            ],
          ),
          actions: [
            TextButton(
              onPressed: _brightness == 1
                  ? null
                  : () {
                      _setReadingBrightness(1);
                      refresh(() {});
                    },
              child: const Text('恢复 100%'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
    if (mounted) _focusNode.requestFocus();
  }

  Future<void> _openPictureTools() => CNNativeForms.available
      ? _nativePictureTools()
      : showDialog<void>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, refresh) => CNDialog(
              title: const Text(
                '画面调整',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              content: SizedBox(
                width: 400,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('页面适配', style: TextStyle(fontSize: 13)),
                      const SizedBox(height: 8),
                      CNSegmentedButton<ReaderFit>(
                        segments: [
                          for (final fit in ReaderFit.values)
                            ButtonSegment(value: fit, label: Text(fit.label)),
                        ],
                        selected: {_fit},
                        onSelectionChanged: (selected) {
                          _changeDisplay(() => _fit = selected.single);
                          refresh(() {});
                        },
                      ),
                      const Divider(height: 24),
                      const Text('画面缩放', style: TextStyle(fontSize: 13)),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            tooltip: '缩小',
                            onPressed: _zoomScale <= 1
                                ? null
                                : () {
                                    _zoom(_zoomScale / 1.25);
                                    refresh(() {});
                                  },
                            icon: const Icon(Icons.zoom_out),
                          ),
                          Text(
                            '${(_zoomScale * 100).round()}%',
                            style: const TextStyle(fontSize: 13),
                          ),
                          IconButton(
                            tooltip: '放大',
                            onPressed: _zoomScale >= 4
                                ? null
                                : () {
                                    _zoom(_zoomScale * 1.25);
                                    refresh(() {});
                                  },
                            icon: const Icon(Icons.zoom_in),
                          ),
                          TextButton(
                            onPressed: () {
                              _zoom(1);
                              refresh(() {});
                            },
                            child: const Text('重置缩放'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '阅读亮度  ${(_brightness * 100).round()}%',
                        style: const TextStyle(fontSize: 13),
                      ),
                      _readingBrightnessSlider(() => refresh(() {})),
                      const Divider(),
                      const Text('页面色调', style: TextStyle(fontSize: 13)),
                      _toneChoices(() => refresh(() {})),
                      const Divider(),
                      const Text('''G  章节目录
＋ / －  缩放    0  重置
F  沉浸阅读    Esc  恢复工具栏
鼠标移到上下边缘，临时显示工具栏
Shift + ↑ / ↓  左转／右转当前页
方向键 / PgUp / PgDn  翻页
双击画面放大，再双击恢复
触控板双指滑动翻页，捏合缩放
放大后双指移动画面''', style: TextStyle(fontSize: 12, height: 1.8)),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('完成'),
                ),
              ],
            ),
          ),
        );

  Widget _readingLayoutMenu(
    ButtonStyle? toolbarButton,
  ) => CNPopupMenuButton<Object>(
    tooltip: '阅读布局',
    enabled: !_volumeBusy,
    style: toolbarButton,
    padding: toolbarButton == null ? const EdgeInsets.all(8) : EdgeInsets.zero,
    icon: Icon(CupertinoIcons.book, size: toolbarButton == null ? null : 14),
    onSelected: _selectLayoutAction,
    constraints: const BoxConstraints(minWidth: 204, maxWidth: 288),
    itemBuilder: _readingLayoutItems,
  );

  List<PopupMenuEntry<Object>> _readingLayoutItems(BuildContext menuContext) {
    final theme = Theme.of(menuContext);
    final showHeadings = const {
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }.contains(theme.platform);
    const divider = PopupMenuDivider(height: 7);

    PopupMenuItem<Object> heading(String label) => PopupMenuItem<Object>(
      enabled: false,
      height: 22,
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: TextStyle(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );

    return [
      if (showHeadings) heading('翻页方式'),
      _readingLayoutItem(
        'horizontal',
        '水平翻页',
        CupertinoIcons.arrow_left_right,
        checked: _layout == ReaderLayout.horizontal,
      ),
      _readingLayoutItem(
        'vertical',
        '垂直翻页',
        CupertinoIcons.arrow_up_down,
        checked: _layout == ReaderLayout.vertical,
      ),
      _readingLayoutItem(
        'continuous',
        '连续滚动',
        CupertinoIcons.rectangle_grid_1x2,
        checked: _layout == ReaderLayout.continuous,
      ),
      divider,
      if (showHeadings) heading('阅读方向'),
      _readingLayoutItem(
        'ltr',
        '从左向右',
        CupertinoIcons.arrow_right,
        checked: _direction == ComicReadingDirection.leftToRight,
      ),
      _readingLayoutItem(
        'rtl',
        '从右向左',
        CupertinoIcons.arrow_left,
        checked: _direction == ComicReadingDirection.rightToLeft,
      ),
      divider,
      if (showHeadings) heading('页面显示'),
      _readingLayoutItem(
        'single',
        '单页',
        CupertinoIcons.doc,
        checked: !_doublePage,
      ),
      _readingLayoutItem(
        'double',
        '双页',
        CupertinoIcons.book,
        checked: _doublePage,
      ),
      if (_usesSpreads) ...[
        _readingLayoutItem(
          'pairPrevious',
          '双页配对前移一页',
          CupertinoIcons.arrow_left_to_line,
          enabled: _spreadStart(_page) > 0,
        ),
        _readingLayoutItem(
          'pairNext',
          '双页配对后移一页',
          CupertinoIcons.arrow_right_to_line,
          enabled: _spreadStart(_page) + 1 < widget.document.pageCount,
        ),
      ],
      divider,
      _readingLayoutItem(
        'cover',
        '双页时封面独立',
        CupertinoIcons.bookmark,
        checked: _coverAlone,
      ),
      _readingLayoutItem(
        'split',
        '宽页分半阅读',
        CupertinoIcons.scissors,
        checked: _splitWidePages,
      ),
      if (_splitWidePages)
        _readingLayoutItem(
          'swapSplit',
          '裁剪后左右调换',
          CupertinoIcons.arrow_2_squarepath,
          checked: _swapSplitHalves,
        ),
      divider,
      if (showHeadings) heading('阅读预设'),
      for (final preset in ReaderPreset.values)
        _readingLayoutItem(preset, preset.label, switch (preset) {
          ReaderPreset.manga => CupertinoIcons.book_fill,
          ReaderPreset.leftToRight => CupertinoIcons.book,
          ReaderPreset.webtoon => CupertinoIcons.list_bullet,
        }, checked: preset.matches(_preferences)),
      divider,
      if (showHeadings) heading('调整与设置'),
      _readingLayoutItem(
        'turnEffect',
        '翻页动画…',
        CupertinoIcons.rectangle_on_rectangle,
      ),
      _readingLayoutItem(
        'picture',
        '画面调整…',
        CupertinoIcons.slider_horizontal_3,
      ),
      if (widget.onEditDocument != null)
        _readingLayoutItem('editorial', '章节、资料与文字识别…', CupertinoIcons.doc_text),
      if (widget.onSetDefaults != null)
        _readingLayoutItem('defaults', '设为全局默认', CupertinoIcons.star),
      if (widget.onResetPreferences != null)
        _readingLayoutItem(
          'reset',
          '本系列恢复继承设置',
          CupertinoIcons.arrow_counterclockwise,
        ),
    ];
  }

  PopupMenuItem<Object> _readingLayoutItem(
    Object value,
    String label,
    IconData icon, {
    bool? checked,
    bool enabled = true,
  }) {
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 18, child: Icon(icon, size: 14)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
    if (checked != null) {
      return CNCheckedMenuItem<Object>(
        value: value,
        checked: checked,
        enabled: enabled,
        child: child,
      );
    }
    return PopupMenuItem<Object>(
      value: value,
      enabled: enabled,
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 22),
          Flexible(child: child),
        ],
      ),
    );
  }

  void _selectLayoutAction(Object action) {
    if (_volumeBusy) return;
    switch (action) {
      case ReaderPreset preset:
        _selectPreset(preset);
        return;
      case 'picture':
        unawaited(_openPictureTools());
        return;
      case 'editorial':
        unawaited(_editDocument());
        return;
      case 'turnEffect':
        unawaited(_chooseTurnEffect());
        return;
      case 'defaults':
        widget.onSetDefaults?.call(_preferences);
        cnShowNotice(
          context,
          const CNNotice(title: '已设为全局默认', kind: CNNoticeKind.success),
        );
        return;
      case 'reset':
        if (widget.onResetPreferences?.call() case final defaults?) {
          _changeDisplay(
            () => _applyPreferences(defaults),
            savePreferences: false,
          );
        }
        return;
    }
    _changeDisplay(() {
      switch (action) {
        case 'horizontal':
          _layout = ReaderLayout.horizontal;
        case 'vertical':
          _layout = ReaderLayout.vertical;
        case 'continuous':
          _layout = ReaderLayout.continuous;
        case 'ltr':
          _direction = ComicReadingDirection.leftToRight;
        case 'rtl':
          _direction = ComicReadingDirection.rightToLeft;
        case 'single':
          _doublePage = false;
        case 'double':
          _doublePage = true;
        case 'cover':
          _coverAlone = !_coverAlone;
        case 'pairPrevious':
          _shiftPair(-1);
        case 'pairNext':
          _shiftPair(1);
        case 'swapSplit':
          _swapSplitHalves = !_swapSplitHalves;
        case 'split':
          _splitWidePages = !_splitWidePages;
      }
    });
  }

  Future<void> _chooseTurnEffect() async {
    final ReaderTurnEffect? effect;
    if (CNNativeForms.available) {
      final result = await CNNativeForms.show(
        title: '翻页动画',
        message: [
          for (final value in ReaderTurnEffect.values)
            '${value.label}：${value.description}',
          if (_reducePageMotion) '系统已启用减少动态效果，当前使用无动画翻页。',
          '连续滚动保持跟手滚动。',
        ].join('\n'),
        submit: '应用',
        fields: [
          {
            'id': 'effect',
            'label': '翻页效果',
            'value': _turnEffect.name,
            'options': [
              for (final value in ReaderTurnEffect.values)
                {'value': value.name, 'label': value.label},
            ],
          },
        ],
      );
      effect = ReaderTurnEffect.values
          .where((value) => value.name == result?['effect'])
          .firstOrNull;
    } else {
      effect = await showDialog<ReaderTurnEffect>(
        context: context,
        builder: (dialogContext) => CNDialog(
          title: const Text('翻页动画'),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final effect in ReaderTurnEffect.values)
                  ListTile(
                    leading: Icon(
                      effect == _turnEffect
                          ? CupertinoIcons.check_mark_circled_solid
                          : CupertinoIcons.circle,
                    ),
                    title: Text(effect.label),
                    subtitle: Text(effect.description),
                    onTap: () => Navigator.pop(dialogContext, effect),
                  ),
                if (_reducePageMotion)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('系统已启用减少动态效果，当前使用无动画翻页。'),
                  ),
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('连续滚动保持跟手滚动。'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
          ],
        ),
      );
    }
    final selected = effect;
    if (!mounted || selected == null || selected == _turnEffect) return;
    _stopPageTurn();
    setState(() => _turnEffect = selected);
    _savePreferences();
    _focusNode.requestFocus();
  }

  void _toggleAnnotationSelection({required bool quick}) {
    setState(() {
      final wasActive = _annotationMode && _quickCapture == quick;
      _quickCapture = quick;
      _annotationMode = !wasActive;
    });
  }

  Widget _rotationMenu(ButtonStyle? toolbarButton) =>
      CNPopupMenuButton<_ReaderRotation>(
        tooltip: '旋转当前页',
        enabled: _canRotate,
        style: toolbarButton,
        padding: toolbarButton == null
            ? const EdgeInsets.all(8)
            : EdgeInsets.zero,
        icon: Icon(
          CupertinoIcons.rotate_right,
          size: toolbarButton == null ? null : 14,
        ),
        onSelected: _rotatePage,
        itemBuilder: (_) => [
          PopupMenuItem<_ReaderRotation>(
            enabled: false,
            child: Text('第 ${_page + 1} 页 · 仅调整当前页'),
          ),
          for (final action in _ReaderRotation.values)
            PopupMenuItem(
              value: action,
              enabled:
                  action != _ReaderRotation.reset ||
                  _rotationFor(_page).quarterTurns != 0,
              child: Text(action.label),
            ),
        ],
      );

  void _selectCaptureAction(_ReaderCapture action) {
    if (!_canCapture) return;
    switch (action) {
      case _ReaderCapture.quick:
        _toggleAnnotationSelection(quick: true);
      case _ReaderCapture.region:
        _toggleAnnotationSelection(quick: false);
      case _ReaderCapture.page:
        unawaited(_capture(_page, null, kind: AnnotationKind.pageNote));
      case _ReaderCapture.spread:
        unawaited(_captureWholeSpread());
      case _ReaderCapture.bookmark:
        unawaited(_capture(_page, null, kind: AnnotationKind.bookmark));
      case _ReaderCapture.cancel:
        setState(() => _annotationMode = false);
    }
  }

  Widget _annotationMenu(ButtonStyle? toolbarButton) {
    final iconSize = toolbarButton == null ? null : 14.0;
    final accent = _annotationMode ? CNPalette.of(context).accent : null;
    if (widget.createAnnotation == null) {
      return IconButton(
        tooltip: _annotationMode ? '退出批注模式' : '选择区域添加批注',
        onPressed: _canCapture
            ? () => _toggleAnnotationSelection(quick: false)
            : null,
        color: accent,
        style: toolbarButton,
        icon: Icon(
          CupertinoIcons.pencil,
          size: iconSize,
          color: toolbarButton == null ? null : accent,
        ),
      );
    }
    return CNPopupMenuButton<_ReaderCapture>(
      tooltip: '添加笔记',
      enabled: _canCapture,
      style: toolbarButton,
      padding: toolbarButton == null
          ? const EdgeInsets.all(8)
          : EdgeInsets.zero,
      icon: Icon(CupertinoIcons.pencil, size: iconSize, color: accent),
      itemBuilder: (_) => [
        for (final action in _ReaderCapture.values)
          if ((action != _ReaderCapture.cancel || _annotationMode) &&
              (action != _ReaderCapture.spread || _showsSpreadCapture))
            CNCheckedMenuItem(
              value: action,
              checked:
                  _annotationMode &&
                  action ==
                      (_quickCapture
                          ? _ReaderCapture.quick
                          : _ReaderCapture.region),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(action.label),
                  if (action.shortcut case final shortcut?) ...[
                    const SizedBox(width: 16),
                    Text(
                      shortcut,
                      style: TextStyle(
                        color: CNPalette.of(context).textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
      ],
      onSelected: _selectCaptureAction,
    );
  }

  Offset _trackpadPan = Offset.zero;
  bool _trackpadCanTurn = false;
  static const _trackpadHomeThreshold = 80.0;
  late final AnimationController _trackpadHomePull;
  ReaderLayout? _trackpadHomeLayout;
  bool _trackpadHomePullsDown = true;
  bool _trackpadHomeDirectionLocked = false;
  bool _trackpadHomeCompleting = false;
  StreamSubscription<Object?>? _trackpadHomeSubscription;
  static const _trackpadChannel = OptionalMethodChannel(
    'comicnotes/reader-gestures',
  );
  static final StreamController<Object?> _trackpadEvents =
      StreamController<Object?>.broadcast(
        onListen: () {
          _trackpadChannel.setMethodCallHandler((call) async {
            if (call.method == 'gesture') _trackpadEvents.add(call.arguments);
          });
          unawaited(_trackpadChannel.invokeMethod<void>('setListening', true));
        },
        onCancel: () {
          _trackpadChannel.setMethodCallHandler(null);
          unawaited(_trackpadChannel.invokeMethod<void>('setListening', false));
        },
      );

  void _listenForTrackpadHomeGestures() {
    if (_isNativeMacOS && widget.onReturnHome != null) {
      _trackpadHomeSubscription ??= _trackpadEvents.stream.listen(
        _handleTrackpadHomeGesture,
      );
    } else {
      _cancelTrackpadHomeGesture(immediately: true);
      unawaited(_trackpadHomeSubscription?.cancel());
      _trackpadHomeSubscription = null;
    }
  }

  bool get _canReturnHomeWithTrackpad =>
      mounted &&
      _applicationActive &&
      !_readerInteractionBlocked &&
      !_openingPagePending &&
      !_fullscreen._opening &&
      _zoomScale <= 1.01 &&
      _scrubPage == null &&
      _pointersDown.isEmpty &&
      !_textInputFocused &&
      ModalRoute.isCurrentOf(context) != false;

  void _handleTrackpadHomeGesture(Object? event) {
    if (event case {'phase': 'began', 'x': final num x, 'y': final num y}) {
      if (_trackpadHomeCompleting) return;
      _cancelTrackpadHomeGesture(immediately: true);
      if (!_canReturnHomeWithTrackpad) return;
      final box = _viewportBox;
      final point = Offset(x.toDouble(), y.toDouble());
      if (box != null &&
          (Offset.zero & box.size).contains(box.globalToLocal(point))) {
        _trackpadHomeLayout = _layout;
        _trackpadHomePullsDown = _layout == ReaderLayout.horizontal;
      }
      return;
    }
    if (_trackpadHomeLayout == null) return;
    if (_trackpadHomeLayout != _layout || !_canReturnHomeWithTrackpad) {
      _cancelTrackpadHomeGesture();
      return;
    }
    switch (event) {
      case {'phase': 'changed', 'dx': final num dx, 'dy': final num dy}:
        final distance = (_trackpadHomePullsDown ? dy : dx).toDouble();
        final cross = (_trackpadHomePullsDown ? dx : dy).abs();
        if (!distance.isFinite || !cross.isFinite) return;
        if (!_trackpadHomeDirectionLocked) {
          if (distance <= -36 ||
              (cross >= 36 && cross > distance.abs() * 1.5)) {
            _cancelTrackpadHomeGesture();
            return;
          }
          // Give a short diagonal or backward start room to settle into the
          // return direction. Only take over paging once the pull is clear.
          if (distance < 8 || distance < cross * 1.25) {
            if (_trackpadHomePull.value != 0) _trackpadHomePull.value = 0;
            return;
          }
          if (distance >= 24) {
            _trackpadHomeDirectionLocked = true;
            _trackpadCanTurn = false;
          }
        } else if (cross >= 48 && cross > distance.abs() * 1.8) {
          _cancelTrackpadHomeGesture();
          return;
        }
        final overshoot = math.max(0.0, distance - _trackpadHomeThreshold);
        final offset =
            distance.clamp(0.0, _trackpadHomeThreshold) +
            math.min(overshoot * .32, 60);
        if (_trackpadHomePull.value != offset) _trackpadHomePull.value = offset;
      case {'phase': 'ended'}:
        final returnHome = widget.onReturnHome;
        if (returnHome != null &&
            _trackpadHomePull.value >= _trackpadHomeThreshold) {
          _trackpadHomeLayout = null;
          _trackpadHomeDirectionLocked = false;
          unawaited(_completeTrackpadHomeGesture(returnHome));
        } else {
          _cancelTrackpadHomeGesture();
        }
      case {'phase': 'cancelled'}:
        _cancelTrackpadHomeGesture();
    }
  }

  void _cancelTrackpadHomeGesture({bool immediately = false}) {
    _trackpadHomeLayout = null;
    _trackpadHomeDirectionLocked = false;
    _trackpadHomeCompleting = false;
    if (_trackpadHomePull.value == 0) return;
    if (immediately || MediaQuery.disableAnimationsOf(context)) {
      _trackpadHomePull.value = 0;
    } else {
      _trackpadHomePull.animateTo(
        0,
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _completeTrackpadHomeGesture(VoidCallback returnHome) async {
    _trackpadHomeCompleting = true;
    try {
      if (!MediaQuery.disableAnimationsOf(context)) {
        await _trackpadHomePull
            .animateTo(
              _trackpadHomeThreshold + 76,
              duration: const Duration(milliseconds: 135),
              curve: Curves.easeInCubic,
            )
            .orCancel;
      }
      if (_canReturnHomeWithTrackpad) {
        await _closeReader(onClose: returnHome);
      }
    } on TickerCanceled {
      return;
    } finally {
      if (mounted && !_leavingReader && _trackpadHomeCompleting) {
        _cancelTrackpadHomeGesture();
      }
    }
  }

  Widget _trackpadHomeTransition(Widget child) => AnimatedBuilder(
    animation: _trackpadHomePull,
    child: child,
    builder: (context, child) {
      final distance = _trackpadHomePull.value;
      final down = _trackpadHomePullsDown;
      return ClipRect(
        clipBehavior: distance > 0 ? Clip.hardEdge : Clip.none,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (distance > 0)
              _TrackpadHomeIndicator(
                down: down,
                distance: distance,
                progress: (distance / _trackpadHomeThreshold).clamp(0, 1),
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
    _trackpadPan = Offset.zero;
    _trackpadCanTurn =
        !_trackpadHomeDirectionLocked &&
        !_annotationMode &&
        _zoomScale <= 1.01 &&
        _layout != ReaderLayout.continuous;
  }

  void _trackpadUpdate(PointerPanZoomUpdateEvent event) {
    _trackpadPan = event.pan;
    if ((event.scale - 1).abs() > .02 || _zoomScale > 1.01 || _annotationMode) {
      _trackpadCanTurn = false;
    }
  }

  void _trackpadEnd(PointerPanZoomEndEvent event) {
    final allowed = _trackpadCanTurn;
    _trackpadCanTurn = false;
    if (!allowed || _annotationMode || _zoomScale > 1.01) return;
    final horizontal = _layout == ReaderLayout.horizontal;
    final distance = horizontal ? _trackpadPan.dx : _trackpadPan.dy;
    final cross = horizontal ? _trackpadPan.dy : _trackpadPan.dx;
    if (distance.abs() < 70 || distance.abs() < cross.abs() * 1.2) return;
    final next = ReaderDragTurn.forward(
      distance,
      axis: _turnAxis,
      rightToLeft: _direction == ComicReadingDirection.rightToLeft,
    );
    if (next) {
      _nextReadingStep();
    } else {
      _previousReadingStep();
    }
  }

  Axis get _turnAxis =>
      _layout == ReaderLayout.horizontal ? Axis.horizontal : Axis.vertical;

  bool get _usesStepDragGestures => _layout != ReaderLayout.continuous;

  bool _isDragStart(Offset position) =>
      (Offset.zero & _viewportSize).contains(position);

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
    if (start == null || _interactivePageTurnCompleting) return;
    _rawPageTurnVelocity?.addPosition(event.timeStamp, event.position);
    final delta = event.localPosition - start;
    // Once owned, EVERY move updates the turn, including a retreat to origin.
    if (_rawPageTurnActive) {
      _updateInteractiveTurnAt(delta);
      return;
    }
    if (delta.distance <= _tapMovementTolerance(event.kind)) return;
    if (!ReaderDragTurn.followsAxis(delta, _turnAxis) ||
        !_beginInteractiveTurn(start)) {
      _rawPageTurnPointer = null;
      _rawPageTurnStart = null;
      _rawPageTurnVelocity = null;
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
    _rawPageTurnPointer = null;
    _rawPageTurnStart = null;
    _rawPageTurnVelocity = null;
    if (!_rawPageTurnActive) return;
    _rawPageTurnActive = false;
    _endInteractiveTurnWithVelocity(velocity);
  }

  void _cancelRawPageTurn() {
    _rawPageTurnPointer = null;
    _rawPageTurnStart = null;
    _rawPageTurnVelocity = null;
    if (!_interactivePageTurn || _interactivePageTurnCompleting) return;
    _rawPageTurnActive = false;
    unawaited(_finishInteractiveTurn(commit: false));
  }

  Widget _viewport(Widget child) => LayoutBuilder(
    key: _viewportKey,
    builder: (context, constraints) {
      if (_viewportSize != constraints.biggest) {
        // The recorded page uses the old viewport's coordinates. Resizing
        // settles the page instead of stretching an obsolete turn surface.
        if (_pageTurnFrame != null) _stopPageTurn();
        _pendingAnchor ??= _heldAnchor ?? _lastAnchor;
      }
      _viewportSize = constraints.biggest;
      _scheduleRestore();
      final viewport = Listener(
        key: const ValueKey('reader-trackpad'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.buttons != kPrimaryButton || _pageTapPointer != null) {
            _pageTapMoved = true;
            _clearRecentControlTap();
            _cancelRawPageTurn();
            return;
          }
          _focusImage(event);
          _pageTapPointer = event.pointer;
          _pageTapStart = event.localPosition;
          _pageTapStartedAt = event.timeStamp;
          _pageTapMoved = false;
          _startRawPageTurnCandidate(event);
        },
        onPointerMove: (event) {
          if (event.pointer != _pageTapPointer || _pageTapStart == null) return;
          if (!_pageTapMoved &&
              (event.localPosition - _pageTapStart!).distance >
                  _tapMovementTolerance(event.kind)) {
            _pageTapMoved = true;
            _clearRecentControlTap();
          }
          _updateRawPageTurn(event);
        },
        onPointerUp: (event) {
          _finishRawPageTurn(event);
          _finishPageTap(event);
        },
        onPointerCancel: (event) {
          if (event.pointer == _pageTapPointer) {
            _cancelRawPageTurn();
            _clearPageTap();
            _clearRecentControlTap();
          }
        },
        onPointerSignal: (_) {
          if (_layout == ReaderLayout.continuous) _forgetAnchor();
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
                minScale: 1,
                maxScale: 4,
                panEnabled: !_annotationMode && _zoomScale > 1.01,
                scaleEnabled: !_annotationMode,
                onInteractionUpdate: (_) {
                  if (_pageTurnFrame != null && !_rawPageTurnActive)
                    _stopPageTurn();
                  _forgetAnchor();
                  _scheduleRestore();
                  final scale = _transform.value.getMaxScaleOnAxis();
                  if ((scale - _zoomScale).abs() > .01)
                    setState(() => _zoomScale = scale);
                },
                child: SizedBox(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  child: child,
                ),
              ),
              if (_brightness < 1)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(
                      key: const ValueKey('reader-dimming'),
                      color: Colors.black.withValues(alpha: 1 - _brightness),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      return _isNativeMacOS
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
  }) {
    if (page < 0 || page >= widget.document.pages.length || page == _page)
      return;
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
      _page = page;
      _transform.value = Matrix4.identity();
      _zoomScale = 1;
      _splitHalf = initialSplitHalf;
      _currentPageIsWide = _isSplitPage(page);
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
            _startPageReveal(page);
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
    if (_splitWidePages && _currentPageIsWide && _splitHalf == 0) {
      _forgetAnchor();
      _startSplitTurn(1);
      setState(() => _splitHalf = 1);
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
    if (_splitWidePages && _currentPageIsWide && _splitHalf == 1) {
      _forgetAnchor();
      _startSplitTurn(-1);
      setState(() => _splitHalf = 0);
      return;
    }
    final previous = _positionForPage(_page) - 1;
    if (previous < 0) return;
    _setPage(
      _pageAtPosition(previous),
      initialSplitHalf: _splitWidePages && !_usesSpreads ? 1 : 0,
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

  Color get _readerBackground => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xff191919)
      : const Color(0xffe9e9e7);

  /// Record drawing commands using the already decoded image handles. No
  /// viewport screenshot, full-size pixel copy or second document read is
  /// needed. Only one outgoing spread is retained, for a bounded interval.
  ReaderCurlFrame? _captureTurnFrame() {
    if (!_applicationActive ||
        _annotationMode ||
        _zoomScale > 1.01 ||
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
        <({RenderBox box, ui.Image image, _SplitHalfPainter? split})>[];
    var decodedPixels = 0;
    Rect? paperBounds;
    for (final page in _pagesFor(_page)) {
      final box = _pagedImages[page]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return null;
      final painter = box is RenderCustomPaint ? box.painter : null;
      final split = painter is _SplitHalfPainter ? painter : null;
      final image = box is RenderImage ? box.image : split?.image;
      if (image == null || box.size.isEmpty) return null;
      final geometry = _geometryFor(page);
      if (geometry == null) return null;
      final visible = MatrixUtils.transformRect(
        box.getTransformTo(viewport),
        geometry.destination,
      ).intersect(Offset.zero & viewport.size);
      if (visible.isEmpty) return null;
      paperBounds = paperBounds?.expandToInclude(visible) ?? visible;
      decodedPixels += image.width * image.height;
      // Clones share the texture, but retaining an unusually large old spread
      // while decoding the next is still costly. Use an instant turn there.
      if (decodedPixels > 16 * 1024 * 1024) return null;
      sources.add((box: box, image: image, split: split));
    }
    if (paperBounds == null) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Offset.zero & paperBounds.size);
    final handles = <ui.Image>[];
    canvas.drawRect(
      Offset.zero & paperBounds.size,
      Paint()..color = _readerBackground,
    );
    // Record only the physical page area. Curl keeps the surrounding matte
    // stationary; slide moves this drawing alongside the incoming viewport.
    // The captured geometry already includes rotation and splits.
    canvas.translate(-paperBounds.left, -paperBounds.top);
    try {
      for (final source in sources) {
        final image = source.image.clone();
        handles.add(image);
        canvas.save();
        canvas.transform(source.box.getTransformTo(viewport).storage);
        final split = source.split;
        if (split != null) {
          _SplitHalfPainter(
            image: image,
            half: split.half,
            rotation: split.rotation,
            colorFilter: _toneFilter,
          ).paint(canvas, source.box.size);
        } else {
          final box = source.box as RenderImage;
          paintImage(
            canvas: canvas,
            rect: Offset.zero & box.size,
            image: image,
            scale: box.scale,
            fit: box.fit,
            alignment: box.alignment.resolve(box.textDirection),
            colorFilter: _toneFilter,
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
      _startPageReveal(_page);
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
    _pageTurnAwaitingPages
      ..clear()
      ..addAll(_pagesFor(_page));
    _pageReveal
      ..duration = Duration(milliseconds: slide ? 240 : 360)
      ..value = 0;
    _updateReadAheadPause();
    // A remote/decode failure should not pin the outgoing texture indefinitely
    // or obscure the new page's loading/error UI.
    _pageTurnWaitTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted && _pageTurnAwaitingPages.isNotEmpty) {
        setState(_stopPageTurn);
      }
    });
  }

  bool get _canStartInteractiveTurn =>
      _canCapture &&
      !_annotationMode &&
      !_interactivePageTurnCompleting &&
      _zoomScale <= 1.01 &&
      _layout != ReaderLayout.continuous &&
      (!_atFirstStep || !_atLastStep || _hasVolumeEnd);

  bool _beginInteractiveTurn(Offset localPosition) {
    if (!_canStartInteractiveTurn || !_isDragStart(localPosition)) return false;
    if (_pageTurnFrame != null || _animatedPosition != null) {
      _stopPageTurn(preserveDragCandidate: true);
    }
    // Freeze the DEPARTING render before moving the PageView underneath it.
    final outgoing = _effectiveTurnEffect == ReaderTurnEffect.none
        ? null
        : _captureTurnFrame();
    _interactiveTurnGeneration++;
    setState(() {
      _interactivePageTurn = true;
      _interactivePageTurnCompleting = false;
      _interactiveTurnForward = null;
      _interactiveTurnDistance = 0;
      _interactivePreviewPage = null;
      _interactivePreviewHalf = null;
      _pageTurnFrame = outgoing;
      _slidingPageTurn = false;
      _pageReveal.value = 0;
    });
    _updateReadAheadPause();
    return true;
  }

  ({int page, int half})? _dragDestination(bool forward) {
    if (_splitWidePages && !_usesSpreads && _currentPageIsWide) {
      if (forward && _splitHalf == 0) return (page: _page, half: 1);
      if (!forward && _splitHalf == 1) return (page: _page, half: 0);
    }
    final position = _positionForPage(_page) + (forward ? 1 : -1);
    if (position < 0 || position >= _displayCount) return null;
    return (
      page: _pageAtPosition(position),
      half: !forward && _splitWidePages && !_usesSpreads ? 1 : 0,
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
    _interactivePageTurnCompleting = true;
    final forward = _interactiveTurnForward;
    final destination = forward == null ? null : _dragDestination(forward);
    final completing = commit && forward != null;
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
    if (!completing) {
      setState(() {
        _restoreDragViewport();
        _releasePageTurn();
      });
      return;
    }
    if (destination == null) {
      setState(() {
        _restoreDragViewport();
        _releasePageTurn();
      });
      if (forward == true && _atLastStep) unawaited(_showVolumeCompletion());
      return;
    }
    if (destination.page == _page) {
      // Split halves share a PageView position; do not skip to the next page.
      _forgetAnchor();
      setState(() {
        _releasePageTurn();
        _splitHalf = destination.half;
      });
      return;
    }
    // No progress or onPageChanged was emitted for the preview. Commit once.
    _setPage(
      destination.page,
      initialSplitHalf: destination.half,
      animate: false,
    );
  }

  Widget _pageTurnPreview(ReaderCurlFrame frame, bool horizontal) {
    if (!_interactivePageTurn) {
      return ReaderPageCurl(
        key: const ValueKey('reader-page-curl'),
        outgoing: frame,
        progress: _pageRevealProgress,
        axis: horizontal ? Axis.horizontal : Axis.vertical,
        reverse: _pageTurnReverse,
        paperColor: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xffc9c7c2)
            : const Color(0xfffbfaf6),
      );
    }
    return switch (_effectiveTurnEffect) {
      ReaderTurnEffect.curl => ReaderPageCurl(
        key: const ValueKey('reader-page-curl'),
        outgoing: frame,
        progress: _pageRevealProgress,
        axis: horizontal ? Axis.horizontal : Axis.vertical,
        reverse: _pageTurnReverse,
        paperColor: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xffc9c7c2)
            : const Color(0xfffbfaf6),
      ),
      ReaderTurnEffect.slide => _InteractivePageFramePreview(
        key: const ValueKey('reader-drag-page-slide'),
        frame: frame,
        progress: _pageRevealProgress,
        axis: horizontal ? Axis.horizontal : Axis.vertical,
        reverse: _pageTurnReverse,
        fade: false,
      ),
      ReaderTurnEffect.fade => _InteractivePageFramePreview(
        key: const ValueKey('reader-drag-page-fade'),
        frame: frame,
        progress: _pageRevealProgress,
        axis: horizontal ? Axis.horizontal : Axis.vertical,
        reverse: _pageTurnReverse,
        fade: true,
      ),
      ReaderTurnEffect.none => const SizedBox.shrink(),
    };
  }

  void _releasePageTurn({bool resumeReadAhead = true}) {
    _pageTurnWaitTimer?.cancel();
    _pageTurnWaitTimer = null;
    _pageTurnAwaitingPages.clear();
    final outgoing = _pageTurnFrame;
    _pageTurnFrame = null;
    _slidingPageTurn = false;
    _interactivePageTurn = false;
    _interactivePageTurnCompleting = false;
    _rawPageTurnActive = false;
    _interactiveTurnForward = null;
    _interactiveTurnDistance = 0;
    _interactivePreviewPage = null;
    _interactivePreviewHalf = null;
    outgoing?.dispose();
    if (resumeReadAhead) _updateReadAheadPause();
    if (outgoing != null && mounted && !_leavingReader) _reportReadingPause();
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
      _rawPageTurnPointer = null;
      _rawPageTurnStart = null;
      _rawPageTurnVelocity = null;
      _pageTapMoved = true;
      _clearRecentControlTap();
    }
    if (_interactivePageTurn) _restoreDragViewport();
    _turnGeneration++;
    _interactiveTurnGeneration++;
    _animatedPosition = null;
    _revealPage = null;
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
      if (mounted && generation == _turnGeneration) _animatedPosition = null;
    }
  }

  void _startPageReveal(int page) {
    if (_effectiveTurnEffect != ReaderTurnEffect.fade) return;
    _revealPage = page;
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

  Future<Uint8List> _bytesForPage(int page) => _pageCache.get(page);

  void _resetPageController() {
    _stopPageTurn(resumeReadAhead: false);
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

  ReaderLayoutEngine get _layoutEngine => ReaderLayoutEngine(
    direction: _direction == ComicReadingDirection.leftToRight
        ? ReadingDirection.ltr
        : ReadingDirection.rtl,
    mode: _usesSpreads ? ReaderPageMode.double : ReaderPageMode.single,
    coverAlone: _coverAlone,
    standalonePages: _standalonePages,
  );

  List<int> _pagesFor(int page) {
    return [
      for (final reference in _layoutEngine.pagesFor(
        _pageReferences,
        ReaderPosition(page),
      ))
        reference.pageIndex,
    ];
  }

  int get _displayCount =>
      _layoutEngine.displayCount(widget.document.pageCount);

  int _pageAtPosition(int position) => _layoutEngine.pageAtPosition(position);

  int _positionForPage(int page) => _layoutEngine.positionForPage(page);

  bool get _atFirstStep =>
      _positionForPage(_page) == 0 && (!_currentPageIsWide || _splitHalf == 0);

  bool get _atLastStep =>
      _positionForPage(_page) == _displayCount - 1 &&
      (!_currentPageIsWide || _splitHalf == 1);

  bool get _canTapForFocusMode =>
      !_annotationMode && _canCapture && !_leavingReader;

  bool get _canTapPageTurn =>
      _canTapForFocusMode &&
      _zoomScale <= 1.01 &&
      _layout != ReaderLayout.continuous &&
      !_usesSpreads;

  bool _isControlTapZone(Offset point, {bool includeEdges = true}) {
    if (includeEdges &&
        (point.dy <= _viewportSize.height * .14 ||
            point.dy >= _viewportSize.height * .86)) {
      return true;
    }
    if (_usesSpreads) {
      return Rect.fromCenter(
        center: _viewportSize.center(Offset.zero),
        width: 48,
        height: (_viewportSize.height / 3).clamp(0.0, 180.0),
      ).contains(point);
    }
    return point.dx >= _viewportSize.width / 3 &&
        point.dx <= _viewportSize.width * 2 / 3;
  }

  bool _isPageTurnZone(Offset point, {bool includeEdges = true}) =>
      !_isControlTapZone(point, includeEdges: includeEdges) &&
      point.dx >= 0 &&
      point.dx <= _viewportSize.width &&
      (includeEdges ||
          (point.dy >= _viewportSize.height * .14 &&
              point.dy <= _viewportSize.height * .86));

  void _toggleControlsFromTap() {
    if (!_focusMode || _tapRevealedControls) {
      _setFocusMode(true);
    } else {
      _revealControlsFromTap();
    }
  }

  void _revealControlsFromTap() {
    if (!_tapRevealedControls) setState(() => _tapRevealedControls = true);
    _cancelControlsHide();
    _scheduleControlsHide();
  }

  void _handleControlTap(Offset position, PointerDeviceKind kind) {
    final first = _recentControlTap;
    _clearRecentControlTap();
    if (first != null &&
        first.kind == kind &&
        (position - first.position).distance <= kDoubleTapSlop) {
      // The first click has already acted without a delay. A second nearby
      // click completes a zoom, leaving the toolbar as it was before the pair.
      _cancelControlsHide();
      setState(() {
        _focusMode = first.focusMode;
        _tapRevealedControls = first.revealed;
        _hoverControls = first.hovered;
      });
      _zoom(_zoomScale > 1.01 ? 1 : 2, anchor: position);
      _scheduleControlsHide();
      return;
    }
    final before = (
      position: position,
      kind: kind,
      focusMode: _focusMode,
      revealed: _tapRevealedControls,
      hovered: _hoverControls,
    );
    _toggleControlsFromTap();
    _recentControlTap = before;
    _doubleTapTimer = Timer(kDoubleTapTimeout, _clearRecentControlTap);
  }

  void _clearRecentControlTap() {
    _doubleTapTimer?.cancel();
    _doubleTapTimer = null;
    _recentControlTap = null;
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
      _clearRecentControlTap();
      return;
    }
    final includeEdges = event.kind == PointerDeviceKind.mouse;
    if (_isControlTapZone(started, includeEdges: includeEdges)) {
      _handleControlTap(started, event.kind);
      return;
    }
    _clearRecentControlTap();
    if (!_isPageTurnZone(started, includeEdges: includeEdges)) return;
    if (!_canTapPageTurn) {
      // Spreads, zoomed pages, and the continuous canvas have no side tap
      // turns. A click there can also recover hidden controls.
      if (_focusMode) _revealControlsFromTap();
      return;
    }
    final timestamp = event.timeStamp;
    if (_lastPageTapAt case final previous?
        when timestamp - previous < kDoubleTapTimeout &&
            _lastPageTapPosition != null &&
            (started - _lastPageTapPosition!).distance <= kDoubleTapSlop) {
      return;
    }
    final nextSide = _direction == ComicReadingDirection.rightToLeft;
    final tappedForNext = nextSide
        ? started.dx < _viewportSize.width / 3
        : started.dx > _viewportSize.width * 2 / 3;
    _lastPageTapAt = timestamp;
    _lastPageTapPosition = started;
    tappedForNext ? _nextReadingStep() : _previousReadingStep();
  }

  void _clearPageTap() {
    _pageTapPointer = null;
    _pageTapStart = null;
    _pageTapStartedAt = null;
    _pageTapMoved = false;
  }

  void _setFocusMode(bool active) {
    _clearRecentControlTap();
    if (active == _focusMode && !_tapRevealedControls) return;
    _cancelControlsHide();
    setState(() {
      _focusMode = active;
      _hoverControls = false;
      _tapRevealedControls = false;
      _hoveredControlRegions.clear();
      _scrubPage = null;
    });
    _focusNode.requestFocus();
  }

  bool get _controlsHideBlocked =>
      !_applicationActive ||
      _pointerAtEdge ||
      _hoveredControlRegions.isNotEmpty ||
      _pointersDown.isNotEmpty ||
      _annotationMode ||
      !_canCapture ||
      _sharingPage ||
      _editorialOpen ||
      _nativePanelDepth > 0 ||
      CNModalActivity.active.value ||
      ModalRoute.isCurrentOf(context) == false;

  void _cancelControlsHide() {
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
  }

  void _scheduleControlsHide() {
    if (!_hoverControls && !_tapRevealedControls) return;
    if (_controlsHideBlocked) {
      _cancelControlsHide();
      return;
    }
    if (_controlsHideTimer != null) return;
    final delay = _tapRevealedControls
        ? Duration(seconds: widget.controlsAutoHideSeconds)
        : const Duration(milliseconds: 350);
    _controlsHideTimer = Timer(delay, () {
      _controlsHideTimer = null;
      if (!mounted || _controlsHideBlocked) return;
      setState(() {
        _hoverControls = false;
        _tapRevealedControls = false;
        _scrubPage = null;
      });
    });
  }

  void _hoverAtReaderEdge(PointerEvent event, Size size) {
    if (event.kind != PointerDeviceKind.mouse) return;
    final y = event.localPosition.dy;
    _pointerAtEdge =
        event.buttons == 0 &&
        _canTapForFocusMode &&
        (y <= 24 || y >= size.height - 24);
    if (_focusMode && _pointerAtEdge) {
      // Mouse movement within an edge must not rebuild the reader per pixel.
      if (!_hoverControls) setState(() => _hoverControls = true);
    }
    _scheduleControlsHide();
  }

  Widget _hoverControlsSurface(Widget child, {required bool top}) =>
      MouseRegion(
        onEnter: (event) {
          if (event.kind != PointerDeviceKind.mouse) return;
          _hoveredControlRegions.add(top);
          _cancelControlsHide();
        },
        onExit: (event) {
          if (event.kind != PointerDeviceKind.mouse) return;
          _hoveredControlRegions.remove(top);
          _scheduleControlsHide();
        },
        child: child,
      );

  Widget _readerMouseRegion(Widget child) => KeyboardListener(
    focusNode: _focusNode,
    autofocus: true,
    onKeyEvent: _handleKey,
    child: LayoutBuilder(
      builder: (context, constraints) => MouseRegion(
        onEnter: (event) => _hoverAtReaderEdge(event, constraints.biggest),
        onHover: (event) => _hoverAtReaderEdge(event, constraints.biggest),
        onExit: (_) {
          _pointerAtEdge = false;
          _scheduleControlsHide();
        },
        child: Listener(
          onPointerDown: (event) {
            _cancelTrackpadHomeGesture();
            _pointersDown.add(event.pointer);
            _cancelControlsHide();
          },
          onPointerUp: (event) {
            _pointersDown.remove(event.pointer);
            _hoverAtReaderEdge(event, constraints.biggest);
            _scheduleControlsHide();
          },
          onPointerCancel: (event) {
            _pointersDown.remove(event.pointer);
            _scheduleControlsHide();
          },
          child: _trackpadHomeTransition(child),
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
        const CNNotice(title: '无法进入全屏，请重试。', kind: CNNoticeKind.error),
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
        const CNNotice(title: '无法退出全屏，请使用系统全屏按钮。', kind: CNNoticeKind.error),
      );
    }
  }

  bool get _textInputFocused {
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused?.widget is EditableText ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _handleKey(KeyEvent event) {
    if (_textInputFocused) return;
    if (event is! KeyDownEvent ||
        CNModalActivity.active.value ||
        ModalRoute.of(context)?.isCurrent == false)
      return;
    if (HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed)
      return;
    if (HardwareKeyboard.instance.isShiftPressed) {
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        _rotatePage(_ReaderRotation.left);
        return;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        _rotatePage(_ReaderRotation.right);
        return;
      }
    }
    if (_canCancelOpening) {
      if (event.logicalKey == LogicalKeyboardKey.escape)
        unawaited(_closeReader());
      return;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.keyG:
        if (!_volumeBusy) unawaited(_openNavigator());
        return;
      case LogicalKeyboardKey.keyF:
        if (!_volumeBusy) _setFocusMode(!_focusMode || _tapRevealedControls);
        return;
      case LogicalKeyboardKey.keyN:
        if (widget.createAnnotation != null) {
          _selectCaptureAction(_ReaderCapture.region);
        }
        return;
      case LogicalKeyboardKey.keyP:
        if (widget.createAnnotation != null) {
          _selectCaptureAction(_ReaderCapture.page);
        }
        return;
      case LogicalKeyboardKey.escape:
        if (_volumeBusy) {
          widget.onCancelVolume?.call();
          if (!_fullscreen._ownsFullscreen && !_fullscreen._opening) return;
        }
        _setFocusMode(false);
        if (_isNativeMacOS) unawaited(_exitFullscreen());
        if (_annotationMode) setState(() => _annotationMode = false);
        return;
      case LogicalKeyboardKey.equal:
      case LogicalKeyboardKey.numpadAdd:
        _zoom(_zoomScale * 1.25);
        return;
      case LogicalKeyboardKey.minus:
      case LogicalKeyboardKey.numpadSubtract:
        _zoom(_zoomScale / 1.25);
        return;
      case LogicalKeyboardKey.digit0:
        _zoom(1);
        return;
    }
    final key = event.logicalKey;
    final previousKey = _direction == ComicReadingDirection.leftToRight
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    final nextKey = _direction == ComicReadingDirection.leftToRight
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowLeft;
    if (key == previousKey || key == LogicalKeyboardKey.pageUp) {
      _previousReadingStep();
    } else if (key == nextKey ||
        key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.space) {
      _nextReadingStep();
    } else if (key == LogicalKeyboardKey.home) {
      _setPage(0);
    } else if (key == LogicalKeyboardKey.end) {
      _setPage(widget.document.pages.length - 1);
    }
  }

  @override
  void dispose() {
    CNModalActivity.active.removeListener(_modalActivityChanged);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_trackpadHomeSubscription?.cancel());
    if (_draft case final draft?) _releaseSpreadImage(draft);
    if (widget.fullscreenSession == null) _fullscreen.close();
    _sourceHighlightTimer?.cancel();
    _cancelControlsHide();
    _clearRecentControlTap();
    _leavingReader = true;
    if (_canCancelOpening) widget.onCancelOpening?.call();
    _releasePageTurn();
    _pageReveal.dispose();
    _trackpadHomePull.dispose();
    _transform.dispose();
    _focusNode.dispose();
    _pageController.dispose();
    _continuousController.dispose();
    _previewCache.dispose();
    _pageCache.dispose();
    _readerImages.dispose();
    // Source cleanup can fail synchronously or asynchronously. Keep it from
    // interrupting the widget tree's disposal, but retain the original error.
    unawaited(
      Future<void>.sync(widget.document.close).catchError((
        Object error,
        StackTrace stack,
      ) {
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
    super.dispose();
  }

  PreferredSizeWidget _readerToolbar(
    String title,
    bool compact, {
    required bool liveGlass,
  }) {
    final palette = CNPalette.of(context);
    final toolbarButton = compact
        ? CNCompactWindowToolbar.buttonStyle(
            context,
            foregroundColor: palette.textPrimary,
          )
        : null;
    final iconSize = compact ? 14.0 : null;
    final heading = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: palette.textPrimary,
      ),
    );
    final actions = [
      IconButton(
        tooltip: _navigatorTitle,
        onPressed: _volumeBusy ? null : _openNavigator,
        style: toolbarButton,
        icon: Icon(CupertinoIcons.list_bullet, size: iconSize),
      ),
      _readingLayoutMenu(toolbarButton),
      IconButton(
        tooltip: '亮度与色调',
        onPressed: _volumeBusy ? null : _openReadingBrightness,
        style: toolbarButton,
        icon: Icon(CupertinoIcons.sun_max, size: iconSize),
      ),
      _rotationMenu(toolbarButton),
      if (_isNativeMacOS)
        IconButton(
          tooltip: '全屏沉浸',
          onPressed: _volumeBusy ? null : _enterFullscreenFocus,
          style: toolbarButton,
          icon: Icon(
            CupertinoIcons.arrow_up_left_arrow_down_right,
            size: iconSize,
          ),
        ),
      _annotationMenu(toolbarButton),
      _shareMenu(toolbarButton),
      if (!compact) const SizedBox(width: 12),
    ];
    final PreferredSizeWidget toolbar;
    if (compact) {
      toolbar = CNCompactWindowToolbar(
        onBack: _closeReader,
        title: heading,
        actions: actions,
        foregroundColor: palette.textPrimary,
        // Paged reading reserves its live material for the scrubber.
        glassActionsEnabled: liveGlass,
        liveGlassActions: _layout == ReaderLayout.continuous,
      );
    } else {
      toolbar = CNGlassAppBar(
        key: _shareToolbar,
        leadingBackground: false,
        child: AppBar(
          leading: BackButton(onPressed: _closeReader),
          backgroundColor: Colors.transparent,
          foregroundColor: palette.textPrimary,
          titleSpacing: 20,
          centerTitle: true,
          title: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              heading,
              if (widget.subtitle case final String subtitle
                  when subtitle.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: palette.textSecondary),
                ),
              ],
            ],
          ),
          actions: actions,
        ),
      );
    }
    return PreferredSize(
      preferredSize: toolbar.preferredSize,
      child: _hoverControlsSurface(toolbar, top: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    _reportReadingPause();
    _scheduleControlsHide();
    final current = widget.document.pages[_page];
    final compactToolbar = CNCompactWindowToolbar.available;
    final background = _readerBackground;
    // The foreground menu or sheet can use the glass surface while it is open.
    final liveGlass =
        ModalRoute.isCurrentOf(context) != false && _nativePanelDepth == 0;
    // Continuous pages are built lazily; group regions by stable identity once
    // instead of matching every annotation against every page in the book.
    final pageRegions = <PageId, List<NormalizedRect>>{};
    for (final annotation in [..._annotations, if (_draft != null) _draft!]) {
      if (annotation.region case final region?) {
        if (annotation.spread case final spread?) {
          (pageRegions[spread.left.pageId] ??= []).add(spread.left.region);
          (pageRegions[spread.right.pageId] ??= []).add(spread.right.region);
        } else {
          (pageRegions[annotation.pageId] ??= []).add(region);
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
          backgroundColor: background,
          appBar: _controlsVisible
              ? _readerToolbar(
                  widget.title ?? current.name,
                  compactToolbar,
                  liveGlass: liveGlass,
                )
              : null,
          body: _withAnnotationEditor(
            Stack(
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
                                _pendingAnchor == null) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                _updateContinuousPage();
                              });
                            }
                            return false;
                          },
                          child: _continuousPages(pageRegions),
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
                                  key: ValueKey(_paging),
                                  controller: _pageController,
                                  // The viewport handles trackpad gestures once at their end.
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
                                          _zoomScale > 1.01 ||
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
                                        builder: (context) => _ViewportPageBytes(
                                          // Each viewport owns bytes for its own page(s).
                                          // A late remote response cannot be relabelled as
                                          // the current page by a shared outer snapshot.
                                          key: ValueKey(pages.join(',')),
                                          cache: _pageCache,
                                          pages: pages,
                                          builder: (context, pageSnapshot, retry) {
                                            if (pageSnapshot.hasError) {
                                              _settleOpening(
                                                pages,
                                                failed: true,
                                              );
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
                                                pageRegions,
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
                                child: _pageTurnPreview(frame, horizontal),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (_controlsVisible) ...[
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: compactToolbar ? 64 : 100,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: compactToolbar ? const [0, .42, 1] : null,
                            colors: [
                              background.withValues(alpha: .92),
                              if (compactToolbar)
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
                          _PageScrubber(
                            glass:
                                liveGlass && _layout != ReaderLayout.continuous,
                            previews: _previewCache,
                            rotationFor: (page) =>
                                _rotationFor(page).quarterTurns,
                            page: _scrubPage ?? _page,
                            pageLabel: _scrubPage == null
                                ? _pageLabel
                                : '${_scrubPage! + 1} / ${widget.document.pages.length}',
                            doublePage: _usesSpreads,
                            splitWidePages: _splitWidePages,
                            direction: _direction,
                            showVolumeControls:
                                widget.onPreviousVolume != null ||
                                widget.onNextVolume != null ||
                                widget.onChooseVolume != null,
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
                            pageCount: widget.document.pages.length,
                            onChanged: (page) =>
                                setState(() => _scrubPage = page),
                            onChangeEnd: (page) {
                              setState(() => _scrubPage = null);
                              _setPage(page);
                            },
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
                                    const Expanded(
                                      child: Text(
                                        '查阅模式 · 暂不更新阅读进度',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: _volumeBusy
                                          ? null
                                          : _continueReading,
                                      child: const Text('继续阅读'),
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
                                child: Text(
                                  _captureHint,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: CNPalette.of(context).textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          if (widget.volumeLoadingLabel case final label?)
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
    _showingVolumeEnd = true;
    try {
      final continueNext = await cnAlert<bool>(
        context,
        title: '本卷已读完',
        message: [
          widget.onNextVolume == null
              ? '当前书库没有后续卷册'
              : widget.nextVolumeTitle ?? '继续阅读同系列的下一本漫画。',
          if (widget.nextVolumeWarning case final warning?) warning,
        ].join('\n\n'),
        actions: [
          const CNAlertAction(label: '留在当前卷', isCancel: true),
          CNAlertAction(
            value: false,
            label: widget.onReturnHome == null ? '结束阅读' : '返回主页',
            isDefault: widget.onNextVolume == null,
          ),
          if (widget.onNextVolume != null)
            const CNAlertAction(value: true, label: '继续阅读下一本', isDefault: true),
        ],
      );
      if (!mounted) return;
      if (continueNext == true && _canChangeVolume) {
        widget.onNextVolume?.call();
      } else if (continueNext == false) {
        await _closeReader(
          onClose: widget.onReturnHome ?? widget.onReturnFromVolumeEnd,
        );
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
      (null, _) => '本卷已读完 · 继续下一卷',
      (final title?, null) => '继续阅读：$title',
      (final title?, _) => '下个已入库卷册：$title',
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
                  icon: const Icon(Icons.arrow_forward, size: 16),
                  label: const Text('继续阅读下一本'),
                )
              else if (choose != null)
                TextButton(
                  onPressed: _canChangeVolume ? choose : null,
                  child: const Text('选择卷册…'),
                )
              else
                const Text('当前书库没有后续卷册'),
              if (widget.showVolumeEnd || returnHome != null)
                TextButton(
                  onPressed: () =>
                      _closeReader(onClose: returnHome ?? returnToWork),
                  child: Text(
                    returnHome != null
                        ? '返回主页'
                        : returnToWork == null
                        ? '结束阅读'
                        : '返回作品详情',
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
            Text(label),
            if (widget.onCancelVolume case final cancel?)
              TextButton(onPressed: cancel, child: const Text('取消换卷')),
          ],
        ),
      ),
    ),
  );

  bool get _canOpenPageContextMenu =>
      mounted &&
      _isNativeMacOS &&
      _applicationActive &&
      !_readerInteractionBlocked &&
      !_openingPagePending &&
      !_fullscreen._opening &&
      !_interactivePageTurn &&
      _pageTurnFrame == null &&
      _animatedPosition == null &&
      _scrubPage == null &&
      _pageTapPointer == null &&
      !_trackpadHomeDirectionLocked &&
      !_trackpadHomeCompleting &&
      ModalRoute.isCurrentOf(context) != false;

  Future<void> _showClickedPageMenu(Offset point) async {
    if (!_canOpenPageContextMenu) return;
    final pages = _layout == ReaderLayout.continuous
        ? _continuousImages.keys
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
      semanticLabel: '第 ${page + 1} 页操作',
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
    final title = String.fromCharCodes(
      (widget.title ?? '')
          .replaceAll(RegExp(r'[/\\:\x00-\x1f\x7f]'), ' ')
          .trim()
          .runes
          .take(45),
    );
    final filename = '${title.isEmpty ? '漫画' : title} · 第 ${page + 1} 页.png';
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
      final saved = await _readerShare.invokeMethod<bool>('exportPageImage', {
        'png': png,
        'filename': filename,
      });
      if (saved == true) _shareMessage('已导出页面图片。', CNNoticeKind.success);
    } on PlatformException catch (error) {
      _shareMessage(error.message ?? '无法导出页面图片，请重试。', CNNoticeKind.error);
    } catch (_) {
      _shareMessage('无法导出页面图片，请重试。', CNNoticeKind.error);
    } finally {
      if (mounted) setState(() => _sharingPage = false);
    }
  }

  Widget _shareMenu(
    ButtonStyle? toolbarButton,
  ) => CNPopupMenuButton<_ReaderShareAction>(
    key: toolbarButton == null ? null : _shareToolbar,
    tooltip: '分享',
    enabled: !_volumeBusy && !_sharingPage,
    style: toolbarButton,
    padding: toolbarButton == null ? const EdgeInsets.all(8) : EdgeInsets.zero,
    icon: Icon(
      CupertinoIcons.square_arrow_up,
      size: toolbarButton == null ? null : 14,
    ),
    itemBuilder: (_) => [
      if (_isNativeMacOS) ...[
        _shareItem(_ReaderShareAction.image, CupertinoIcons.square_arrow_up),
        _shareItem(_ReaderShareAction.notes, CupertinoIcons.doc_text),
        const PopupMenuDivider(height: 8),
        _shareItem(
          _ReaderShareAction.photos,
          CupertinoIcons.photo_on_rectangle,
        ),
        _shareItem(_ReaderShareAction.copy, CupertinoIcons.doc_on_doc),
        const PopupMenuDivider(height: 8),
      ],
      _shareItem(_ReaderShareAction.preview, CupertinoIcons.viewfinder),
    ],
    onSelected: _performShareAction,
  );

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

  Future<void> _performShareAction(_ReaderShareAction action) async {
    if (_volumeBusy || _sharingPage) return;
    setState(() => _sharingPage = true);
    try {
      final page = _layout == ReaderLayout.continuous
          ? _capturePosition()?.page ?? _page
          : _page;
      final spread = _pagesFor(page);
      final pages = spread.length == 1
          ? spread
          : await _chooseSharePages(spread);
      if (!mounted || _leavingReader || pages == null) return;
      if (action == _ReaderShareAction.preview) {
        await _viewFullPage(pages);
        return;
      }
      final text = action == _ReaderShareAction.notes
          ? _shareNotes(pages)
          : null;
      if (text == '') {
        _shareMessage('所选页面没有可分享的文字笔记。', CNNoticeKind.info);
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
          final toolbar = _shareToolbar.currentContext?.findRenderObject();
          final anchor = toolbar is RenderBox && toolbar.hasSize
              ? toolbar.localToGlobal(
                  CNCompactWindowToolbar.available
                      ? toolbar.size.center(Offset.zero)
                      : Offset(
                          toolbar.size.width - 44,
                          toolbar.size.height / 2,
                        ),
                )
              : null;
          await _readerShare.invokeMethod<void>('shareImage', {
            'png': png,
            if (text != null) 'text': text,
            if (anchor != null) ...{'anchorX': anchor.dx, 'anchorY': anchor.dy},
          });
        case _ReaderShareAction.photos:
          await _readerShare.invokeMethod<void>('saveToPhotos', {'png': png});
          _shareMessage('已存入相册。', CNNoticeKind.success);
        case _ReaderShareAction.copy:
          await _imageClipboard.invokeMethod<void>('writeImage', {'png': png});
          _shareMessage('已复制漫画图片。', CNNoticeKind.success);
        case _ReaderShareAction.preview:
          break;
      }
    } on PlatformException catch (error) {
      _shareMessage(error.message ?? '无法完成此操作，请重试。', CNNoticeKind.error);
    } catch (_) {
      _shareMessage('无法处理漫画图片，请重试。', CNNoticeKind.error);
    } finally {
      if (mounted) setState(() => _sharingPage = false);
    }
  }

  Future<List<int>?> _chooseSharePages(List<int> pages) => cnAlert<List<int>>(
    context,
    title: '选择漫画页面',
    actions: [
      CNAlertAction(value: [pages.first], label: '左页（第 ${pages.first + 1} 页）'),
      CNAlertAction(value: [pages.last], label: '右页（第 ${pages.last + 1} 页）'),
      CNAlertAction(value: pages, label: '双页合并'),
      const CNAlertAction(label: '取消', isCancel: true),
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
        sections.add('第 ${page + 1} 页\n${notes.join('\n\n')}');
    }
    return sections.join('\n\n');
  }

  void _shareMessage(String message, CNNoticeKind kind) {
    if (!mounted || _leavingReader) return;
    cnShowNotice(context, CNNotice(title: message, kind: kind));
  }

  Future<void> _viewFullPage(List<int> pages) async {
    final bytes = Future.wait(pages.map(_bytesForPage));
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
            const Expanded(child: Text('整页预览')),
            IconButton(
              tooltip: '关闭整页预览',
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
                              image: _readerImages.image(
                                snapshot.data![index],
                                width: width,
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

  Future<void> _revealSourceRegion() async {
    if (_sourceRegionKey.currentContext case final target? when mounted) {
      await Scrollable.ensureVisible(
        target,
        alignment: .25,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  void _startSourceHighlightTimer() {
    if (!mounted || _sourceHighlightTimer != null || !_sourceHighlightStarted)
      return;
    _sourceHighlightTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _sourceHighlightVisible = false);
    });
  }

  Widget _sourceHighlight(int page, {bool split = false}) {
    final note = widget.sourceAnnotation;
    final primary = note != null && _annotationMatchesPage(note, page);
    final region = note?.kind != AnnotationKind.region
        ? null
        : note?.spread?.pageFor(_pageIdAt(page))?.region ??
              (primary ? note.region : null);
    final activeSplit =
        split &&
        _splitWidePages &&
        !_usesSpreads &&
        _layout != ReaderLayout.continuous;
    if (activeSplit && !_sourcePageWidthKnown) return const SizedBox.shrink();
    if (!_sourceHighlightVisible ||
        note == null ||
        region == null ||
        note.documentId != widget.document.id) {
      return const SizedBox.shrink();
    }
    final regions = _displayRegions(page, [region], split: activeSplit);
    if (regions.isEmpty) return const SizedBox.shrink();
    final visible = regions.first;
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (primary &&
                !_sourceHighlightStarted &&
                constraints.maxWidth > 0 &&
                constraints.maxHeight > 0) {
              _sourceHighlightStarted = true;
              _startSourceHighlightTimer();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                if (_layout == ReaderLayout.continuous) {
                  unawaited(_revealSourceRegion());
                }
              });
            }
            return Stack(
              children: [
                Positioned(
                  left: constraints.maxWidth * visible.left,
                  top: constraints.maxHeight * visible.top,
                  width: constraints.maxWidth * (visible.right - visible.left),
                  height:
                      constraints.maxHeight * (visible.bottom - visible.top),
                  child: Semantics(
                    key: ValueKey(
                      primary
                          ? 'source-region-highlight'
                          : 'source-region-highlight-companion',
                    ),
                    label: '笔记来源选区',
                    child: DecoratedBox(
                      key: primary ? _sourceRegionKey : null,
                      decoration: BoxDecoration(
                        color: const Color(0xffffc54b).withValues(alpha: .22),
                        border: Border.all(
                          color: const Color(0xffffc54b),
                          width: 3,
                        ),
                      ),
                    ),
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
    if (_splitWidePages && _currentPageIsWide && pages.length == 1) {
      return '${pages.first + 1}${_splitHalf == 0 ? 'a' : 'b'} / ${widget.document.pages.length}';
    }
    return pages.length == 1
        ? '${pages.first + 1} / ${widget.document.pages.length}'
        : '${first + 1}-${last + 1} / ${widget.document.pages.length}';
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
    _lastAnchor = _capturePosition();
    if (closestPage == _page) return;
    final backwards = closestPage < _page;
    _pageTiming = null;
    setState(() {
      _page = closestPage;
    });
    _pageCache.focus([closestPage], backwards: backwards);
    _reportPage(closestPage);
  }

  Widget _pageStrip(
    List<int> pages,
    List<Uint8List> bytes,
    Map<PageId, List<NormalizedRect>> pageRegions,
  ) {
    final spreadSelection = pages.length == 2 && _supportsSpreadCapture;
    final strip = Row(
      mainAxisSize: MainAxisSize.min,
      // The layout engine already supplies pages in physical left-to-right order.
      textDirection: TextDirection.ltr,
      children: [
        for (final (index, page) in pages.indexed)
          Flexible(
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                _pageVisual(bytes[index], pages.length, page),
                Positioned.fill(
                  child: AnnotationCanvas(
                    enabled:
                        !spreadSelection && _annotationMode && !_volumeBusy,
                    regions: _displayRegions(
                      page,
                      pageRegions[_pageIdAt(page)] ?? const [],
                    ),
                    onRegionCreated: (region) =>
                        _capture(page, _regionOnSourcePage(page, region)),
                  ),
                ),
                _sourceHighlight(page, split: true),
              ],
            ),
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

  List<NormalizedRect> _displayRegions(
    int page,
    List<NormalizedRect> regions, {
    bool split = true,
  }) {
    final rotation = _rotationFor(page);
    final displayed = rotation.quarterTurns == 0
        ? regions
        : regions.map(rotation.toDisplayRect).toList();
    if (!split || !_isSplitPage(page)) return displayed;
    final start = _splitSourceStart;
    final end = start + .5;
    return [
      for (final region in displayed)
        if (region.left < end && region.right > start)
          NormalizedRect(
            ((region.left > start ? region.left : start) - start) * 2,
            region.top,
            ((region.right < end ? region.right : end) - start) * 2,
            region.bottom,
          ),
    ];
  }

  NormalizedRect _regionOnSourcePage(int page, NormalizedRect region) {
    final display = _isSplitPage(page)
        ? NormalizedRect(
            _splitSourceStart + region.left / 2,
            region.top,
            _splitSourceStart + region.right / 2,
            region.bottom,
          )
        : region;
    return _rotationFor(page).toSourceRect(display);
  }

  double get _splitSourceStart {
    final firstIsLeft =
        (_direction == ComicReadingDirection.leftToRight) != _swapSplitHalves;
    final halfIsLeft = _splitHalf == 0 ? firstIsLeft : !firstIsLeft;
    return halfIsLeft ? 0 : .5;
  }

  int _halfFor(double originalX) {
    if ((originalX - .5).abs() < 1e-6) return _splitHalf;
    final firstIsLeft =
        (_direction == ComicReadingDirection.leftToRight) != _swapSplitHalves;
    return (originalX < .5) == firstIsLeft ? 0 : 1;
  }

  void _onPageAspectRatioDetected(int page, double ratio) {
    if (!mounted || !ratio.isFinite || ratio <= 0) return;
    final firstDetection = !_sourceAspectRatios.containsKey(page);
    final rotation = ReaderPageRotation(
      quarterTurns: _rotationFor(page).quarterTurns,
      sourceAspectRatio: ratio,
    );
    final changedSpread = _standalonePages.contains(page) != rotation.isWide;
    final currentPaged = page == _page && _layout != ReaderLayout.continuous;
    final split = _splitWidePages && !_usesSpreads && rotation.isWide;
    final source = widget.sourceAnnotation;
    final sourcePage = source != null && _annotationMatchesPage(source, page);
    final firstSourceDetection = sourcePage && !_sourcePageWidthKnown;
    _sourceAspectRatios[page] = ratio;
    if (!changedSpread &&
        !(page == _page && firstDetection) &&
        !(currentPaged && _currentPageIsWide != split) &&
        !firstSourceDetection)
      return;
    if (changedSpread && _usesSpreads) _preservePosition();
    setState(() {
      _updateStandalonePage(page, rotation.isWide);
      if (changedSpread && _usesSpreads) _resetPageController();
      if (currentPaged) _currentPageIsWide = split;
      if (sourcePage) _sourcePageWidthKnown = true;
      if (currentPaged && !split) _splitHalf = 0;
      if (source case final source?
          when currentPaged &&
              split &&
              firstSourceDetection &&
              source.region != null &&
              _pendingAnchor == null &&
              _heldAnchor == null) {
        _splitHalf = _halfForSourcePoint(
          page,
          Offset(
            (source.region!.left + source.region!.right) / 2,
            (source.region!.top + source.region!.bottom) / 2,
          ),
        );
      }
    });
    if (changedSpread && _usesSpreads) {
      _pageCache.focus(_pagesFor(_page));
      _updateReadAheadPause();
    }
  }

  Widget _pageVisual(Uint8List bytes, int pageCount, int pageIndex) {
    final cacheWidth = _cacheWidth(context) ~/ pageCount;
    final rotation = _rotationFor(pageIndex);
    if (_splitWidePages &&
        !_usesSpreads &&
        pageCount == 1 &&
        _layout != ReaderLayout.continuous) {
      return _tonePage(
        _SplitWidePageImage(
          imageKey: _pagedImages.putIfAbsent(pageIndex, GlobalKey.new),
          imageProvider: _readerImages.image(bytes, width: cacheWidth),
          rotation: rotation,
          fit: _fit.boxFit,
          direction: _direction,
          swapHalves: _swapSplitHalves,
          half: _interactivePageTurn && pageIndex == _interactivePreviewPage
              ? (_interactivePreviewHalf ?? _splitHalf)
              : _splitHalf,
          onAspectRatioChanged: (ratio) =>
              _onPageAspectRatioDetected(pageIndex, ratio),
          onPaintReady: () => _onPagePaintReady(pageIndex),
          onPaintFailed: () => _settleOpening([pageIndex], failed: true),
          showLoadingIndicator: !_openingPagePending,
        ),
      );
    }
    return _tonePage(
      RotatedBox(
        quarterTurns: rotation.quarterTurns,
        child: Image(
          image: _readerImages.image(bytes, width: cacheWidth),
          key: _pagedImages.putIfAbsent(pageIndex, GlobalKey.new),
          fit: _fitForRotation(_fit.boxFit, rotation.quarterTurns),
          excludeFromSemantics: true,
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_openingPagePending || _leavingReader) return;
      final visible = _layout == ReaderLayout.continuous
          ? [_page]
          : _pagesFor(_page);
      if (!failed) _openingPainted.addAll(pages);
      if (!visible.every(_openingPainted.contains) &&
          !(failed && pages.any(visible.contains))) {
        return;
      }
      if (!failed && _canCancelOpening) _reportInitialProgress();
      setState(() => _openingPagePending = false);
    });
  }

  Widget _pageImageFailure(int page, Object error) {
    _settleOpening([page], failed: true);
    return Center(child: Text(_pageError(error), textAlign: TextAlign.center));
  }

  void _onPagePaintReady(int page) {
    if (_openingPagePending) _settleOpening([page]);
    final turnGeneration = _turnGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_interactivePageTurn &&
          _pageTurnFrame != null &&
          turnGeneration == _turnGeneration &&
          _pageTurnAwaitingPages.remove(page) &&
          _pageTurnAwaitingPages.isEmpty) {
        _pageTurnWaitTimer?.cancel();
        _pageTurnWaitTimer = null;
        _pageReveal.forward(from: 0);
      }
      if (_revealPage == page && _page == page) {
        _revealPage = null;
        _pageReveal.forward(from: 0);
      }
      final box = _imageKeys[page]?.currentContext?.findRenderObject();
      if (box is RenderImage && box.image != null) {
        final image = box.image!;
        _onPageAspectRatioDetected(page, image.width / image.height);
      }
    });
    _scheduleRestore();
    final timing = _pageTiming;
    if (timing == null || timing.page != page || _page != page) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _leavingReader ||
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

  Widget _continuousPages(Map<PageId, List<NormalizedRect>> pageRegions) {
    final physics = _zoomScale > 1.01
        ? const NeverScrollableScrollPhysics()
        : null;
    if (!_sourceCentered && _continuousOrigin == 0) {
      return ListView.builder(
        key: const ValueKey(0),
        controller: _continuousController,
        padding: EdgeInsets.zero,
        physics: physics,
        itemCount: widget.document.pageCount,
        itemBuilder: (_, index) => _continuousItem(index, pageRegions),
      );
    }
    // Anchor source lookups at their stable page. Earlier pages grow upward,
    // so resolving a long page does not move the requested source out of view.
    final origin = _continuousOrigin;
    return CustomScrollView(
      key: ValueKey(origin),
      controller: _continuousController,
      physics: physics,
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      center: _sourceCenterKey,
      slivers: [
        if (origin > 0)
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (_, index) => _continuousItem(origin - index - 1, pageRegions),
              childCount: origin,
            ),
          ),
        SliverList(
          key: _sourceCenterKey,
          delegate: SliverChildBuilderDelegate(
            (_, index) => _continuousItem(origin + index, pageRegions),
            childCount: widget.document.pageCount - origin,
          ),
        ),
      ],
    );
  }

  Widget _continuousItem(
    int index,
    Map<PageId, List<NormalizedRect>> pageRegions,
  ) => _ViewportPageBytes(
    key: ValueKey(index),
    cache: _pageCache,
    pages: [index],
    builder: (context, snapshot, retry) {
      if (!snapshot.hasData) {
        if (snapshot.hasError) _settleOpening([index], failed: true);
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
      final page = _continuousPage(index, snapshot.data!.single, pageRegions);
      if (!_hasVolumeEnd || index != widget.document.pageCount - 1) return page;
      return Column(
        children: [
          page,
          if (_continuousLastImageReady) ...[
            _volumeEnd(),
            SizedBox(
              height:
                  _PageScrubber.overlayHeight +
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
    Map<PageId, List<NormalizedRect>> pageRegions,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final rotation = _rotationFor(page);
            return Stack(
              children: [
                _tonePage(
                  RotatedBox(
                    quarterTurns: rotation.quarterTurns,
                    child: Image(
                      image: _readerImages.image(
                        bytes,
                        width: _cacheWidth(context),
                      ),
                      key: _continuousImages.putIfAbsent(page, GlobalKey.new),
                      fit: _fitForRotation(
                        BoxFit.fitWidth,
                        rotation.quarterTurns,
                      ),
                      excludeFromSemantics: true,
                      width: rotation.quarterTurns.isEven
                          ? double.infinity
                          : null,
                      height: rotation.quarterTurns.isOdd
                          ? constraints.maxWidth
                          : null,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, error, _) =>
                          _pageImageFailure(page, error),
                      frameBuilder: (context, child, frame, synchronous) {
                        final ready = frame != null;
                        if (page == widget.document.pageCount - 1 &&
                            _hasVolumeEnd &&
                            ready != _continuousLastImageReady) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && ready != _continuousLastImageReady) {
                              setState(() => _continuousLastImageReady = ready);
                            }
                          });
                        }
                        if (ready) _onPagePaintReady(page);
                        return child;
                      },
                    ),
                  ),
                ),
                Positioned.fill(
                  child: AnnotationCanvas(
                    enabled: _annotationMode && !_volumeBusy,
                    regions: _displayRegions(
                      page,
                      pageRegions[_pageIdAt(page)] ?? const [],
                    ),
                    onRegionCreated: (region) =>
                        _capture(page, _regionOnSourcePage(page, region)),
                  ),
                ),
                _sourceHighlight(page),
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
          icon: const Icon(Icons.refresh),
          label: const Text('重试'),
        ),
      ],
    ),
  );

  static String _pageError(Object? error) {
    if (error is SourceException) {
      return switch (error.kind) {
        SourceErrorKind.cancelled => '来源已断开或请求已取消，请从书库重新打开。',
        SourceErrorKind.offline => '来源当前离线，请重新打开漫画重试。',
        SourceErrorKind.timeout => '页面加载超时，请重新打开漫画重试。',
        SourceErrorKind.unauthorized => '来源需要重新授权，请检查来源账户。',
        SourceErrorKind.forbidden => '无法访问该文件，书库数据已保留。',
        SourceErrorKind.originalUnavailable => '当前来源限制访问此文件的原件。',
        SourceErrorKind.notFound => '该文件已不可用，书库数据已保留。',
        SourceErrorKind.integrity => '文件内容已改变或校验失败，原阅读记录仍保留。',
        SourceErrorKind.rangeUnsupported => '此文件暂时无法在线读取。可从书库尝试下载整本后阅读。',
        _ => '来源不可用，请检查来源账户后重试。',
      };
    }
    if (error is AccountException) return '来源账户异常，请检查来源账户。';
    return '无法读取此页，图片或漫画文件可能已损坏。';
  }

  static int _cacheWidth(BuildContext context) =>
      readerPageDecodeWidth(MediaQuery.sizeOf(context).width);
}

/// The mounted viewport owns its completed load independently of the LRU.
/// Rebuilding toolbars, annotations or image geometry must not start another
/// source read, especially for pages too large to fit in the encoded cache.
/// This state goes away with its lazy page item; it does not retain the book.
class _ViewportPageBytes extends StatefulWidget {
  const _ViewportPageBytes({
    super.key,
    required this.cache,
    required this.pages,
    required this.builder,
  });

  final ReaderPageCache cache;
  final List<int> pages;
  final Widget Function(
    BuildContext context,
    AsyncSnapshot<List<Uint8List>> snapshot,
    VoidCallback retry,
  )
  builder;

  @override
  State<_ViewportPageBytes> createState() => _ViewportPageBytesState();
}

class _ViewportPageBytesState extends State<_ViewportPageBytes> {
  List<ReaderPageRequest> _requests = [];
  late Future<List<Uint8List>> _bytes = _load();

  Future<List<Uint8List>> _load() {
    final previous = _requests;
    // Acquire first so an overlapping spread can adopt the same queued or
    // in-flight page before the old viewport releases its last interest.
    _requests = widget.pages.map(widget.cache.request).toList();
    for (final request in previous) {
      request.dispose();
    }
    final result = Future.wait(_requests.map((request) => request.future));
    // A retry can fail before the next frame attaches its FutureBuilder, or
    // be replaced before it is built. Keep the error observable by the view
    // while also consuming it for detached or not-yet-built attempts.
    result.ignore();
    return result;
  }

  @override
  void didUpdateWidget(covariant _ViewportPageBytes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cache, widget.cache) ||
        !listEquals(oldWidget.pages, widget.pages)) {
      _bytes = _load();
    }
  }

  @override
  void dispose() {
    for (final request in _requests) {
      request.dispose();
    }
    super.dispose();
  }

  void _retry() {
    setState(() {
      _bytes = _load();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Uint8List>>(
    key: ObjectKey(_bytes),
    future: _bytes,
    builder: (context, snapshot) => widget.builder(context, snapshot, _retry),
  );
}

enum _ReaderPageAction {
  export('导出此页图片…'),
  note('整页笔记'),
  bookmark('页面书签');

  const _ReaderPageAction(this.label);
  final String label;
}

enum _ReaderShareAction {
  image('分享图片…'),
  notes('分享图片和笔记…'),
  photos('存入相册'),
  copy('复制漫画图片'),
  preview('仅放大查看');

  const _ReaderShareAction(this.label);
  final String label;
}

enum _ReaderRotation {
  left('向左旋转 90°', -1),
  right('向右旋转 90°', 1),
  upsideDown('旋转 180°', 2),
  reset('恢复原始方向', 0);

  const _ReaderRotation(this.label, this.turns);
  final String label;
  final int turns;
}

enum _ReaderCapture {
  quick('收藏画面'),
  region('画面笔记', shortcut: 'N'),
  page('整页笔记', shortcut: 'P'),
  spread('双页整页笔记'),
  bookmark('页面书签'),
  cancel('退出批注模式');

  const _ReaderCapture(this.label, {this.shortcut});
  final String label;
  final String? shortcut;
}

enum ReaderFit {
  page('适合整页'),
  height('适合高度'),
  width('适合宽度');

  const ReaderFit(this.label);
  final String label;

  BoxFit get boxFit => switch (this) {
    ReaderFit.page => BoxFit.contain,
    ReaderFit.height => BoxFit.fitHeight,
    ReaderFit.width => BoxFit.fitWidth,
  };
}

class _TrackpadHomeIndicator extends StatelessWidget {
  const _TrackpadHomeIndicator({
    required this.down,
    required this.distance,
    required this.progress,
  });

  final bool down;
  final double distance;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final ready = progress >= 1;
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
                    semanticsLabel: ready ? '松手返回主页' : '返回主页',
                  ),
                  ExcludeSemantics(
                    child: Icon(
                      ready ? Icons.check_rounded : Icons.home_outlined,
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
typedef _ReaderControlTap = ({
  Offset position,
  PointerDeviceKind kind,
  bool focusMode,
  bool revealed,
  bool hovered,
});
typedef _SpreadCrop = ({int page, NormalizedRect source, Rect destination});

class _ReaderImageGeometry {
  const _ReaderImageGeometry(
    this.box,
    this.source,
    this.destination, {
    this.rotation,
  });

  final RenderBox box;
  final Rect source;
  final Rect destination;
  final ReaderPageRotation? rotation;

  static _ReaderImageGeometry? from(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      return null;
    }
    final painter = box is RenderCustomPaint ? box.painter : null;
    if (painter is _SplitHalfPainter) {
      return _ReaderImageGeometry(
        box,
        Rect.fromLTWH(painter.half / 2, 0, .5, 1),
        Offset.zero & box.size,
        rotation: painter.rotation,
      );
    }
    if (box is! RenderImage || box.image == null) return null;
    final image = box.image!;
    final size = Size(image.width / box.scale, image.height / box.scale);
    final fitted = applyBoxFit(box.fit ?? BoxFit.scaleDown, size, box.size);
    final alignment = box.alignment.resolve(box.textDirection);
    final source = alignment.inscribe(fitted.source, Offset.zero & size);
    return _ReaderImageGeometry(
      box,
      Rect.fromLTWH(
        source.left / size.width,
        source.top / size.height,
        source.width / size.width,
        source.height / size.height,
      ),
      alignment.inscribe(fitted.destination, Offset.zero & box.size),
    );
  }

  Rect get globalBounds => Rect.fromPoints(
    box.localToGlobal(destination.topLeft),
    box.localToGlobal(destination.bottomRight),
  );

  bool containsGlobal(Offset point) =>
      destination.contains(box.globalToLocal(point));

  Rect get fullGlobalBounds {
    final width = destination.width / source.width;
    final height = destination.height / source.height;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Rect.fromLTWH(
        destination.left - source.left * width,
        destination.top - source.top * height,
        width,
        height,
      ),
    );
  }

  NormalizedRect? sourceRegionFor(Rect global) {
    final first = pointAt(global.topLeft);
    final last = pointAt(global.bottomRight);
    return NormalizedRect.between(
      NormalizedPoint(first.dx, first.dy),
      NormalizedPoint(last.dx, last.dy),
    );
  }

  Offset pointAt(Offset global) {
    final local = box.globalToLocal(global);
    final display = NormalizedPoint(
      source.left +
          source.width *
              ((local.dx - destination.left) / destination.width).clamp(
                0.0,
                1.0,
              ),
      source.top +
          source.height *
              ((local.dy - destination.top) / destination.height).clamp(
                0.0,
                1.0,
              ),
    );
    final sourcePoint = rotation?.toSourcePoint(display) ?? display;
    return Offset(sourcePoint.x, sourcePoint.y);
  }

  Offset globalAt(Offset point) {
    final sourcePoint = NormalizedPoint(point.dx, point.dy);
    final display = rotation?.toDisplayPoint(sourcePoint) ?? sourcePoint;
    return box.localToGlobal(
      Offset(
        destination.left +
            destination.width *
                ((display.x - source.left) / source.width).clamp(0.0, 1.0),
        destination.top +
            destination.height *
                ((display.y - source.top) / source.height).clamp(0.0, 1.0),
      ),
    );
  }
}

class _SplitWidePageImage extends StatefulWidget {
  const _SplitWidePageImage({
    required this.imageKey,
    required this.imageProvider,
    required this.rotation,
    required this.fit,
    required this.direction,
    required this.half,
    required this.swapHalves,
    required this.onAspectRatioChanged,
    required this.onPaintReady,
    required this.onPaintFailed,
    required this.showLoadingIndicator,
  });

  final GlobalKey imageKey;
  final ImageProvider imageProvider;
  final ReaderPageRotation rotation;
  final BoxFit fit;
  final ComicReadingDirection direction;
  final int half;
  final bool swapHalves;
  final ValueChanged<double> onAspectRatioChanged;
  final VoidCallback onPaintReady;
  final VoidCallback onPaintFailed;
  final bool showLoadingIndicator;

  @override
  State<_SplitWidePageImage> createState() => _SplitWidePageImageState();
}

class _SplitWidePageImageState extends State<_SplitWidePageImage> {
  ui.Image? _image;
  bool _failed = false;
  ImageStream? _stream;
  late final ImageStreamListener _listener = ImageStreamListener(
    (info, _) {
      final image = info.image.clone();
      info.dispose();
      final oldImage = _image;
      if (mounted) setState(() => _image = image);
      oldImage?.dispose();
      WidgetsBinding.instance.addPostFrameCallback((_) {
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
  void didUpdateWidget(covariant _SplitWidePageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageProvider != widget.imageProvider) {
      _listen();
    }
  }

  void _listen() {
    final stream = widget.imageProvider.resolve(const ImageConfiguration());
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _image?.dispose();
    _image = null;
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
        return const Center(child: Icon(Icons.broken_image_outlined));
      }
      if (!widget.showLoadingIndicator) return const SizedBox.shrink();
      return const Center(child: CircularProgressIndicator());
    }
    widget.onPaintReady();
    final turns = widget.rotation.quarterTurns;
    final width = (turns.isOdd ? image.height : image.width).toDouble();
    final height = (turns.isOdd ? image.width : image.height).toDouble();
    if (width <= height) {
      return RotatedBox(
        quarterTurns: turns,
        child: RawImage(
          key: widget.imageKey,
          image: image,
          fit: _ComicReaderScreenState._fitForRotation(widget.fit, turns),
        ),
      );
    }
    return FittedBox(
      fit: widget.fit,
      child: SizedBox(
        width: width / 2,
        height: height,
        child: CustomPaint(
          key: widget.imageKey,
          painter: _SplitHalfPainter(
            image: image,
            rotation: ReaderPageRotation(
              quarterTurns: turns,
              sourceAspectRatio: image.width / image.height,
            ),
            half:
                (widget.direction == ComicReadingDirection.leftToRight) !=
                    widget.swapHalves
                ? widget.half
                : 1 - widget.half,
          ),
        ),
      ),
    );
  }
}

class _SplitHalfPainter extends CustomPainter {
  const _SplitHalfPainter({
    required this.image,
    required this.half,
    required this.rotation,
    this.colorFilter,
  });

  final ColorFilter? colorFilter;

  final ui.Image image;
  final int half;
  final ReaderPageRotation rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final turns = rotation.quarterTurns;
    final width = (turns.isOdd ? image.height : image.width).toDouble();
    final height = (turns.isOdd ? image.width : image.height).toDouble();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / (width / 2), size.height / height);
    canvas.translate(-half * width / 2, 0);
    switch (turns) {
      case 1:
        canvas.translate(image.height.toDouble(), 0);
        canvas.rotate(math.pi / 2);
      case 2:
        canvas.translate(image.width.toDouble(), image.height.toDouble());
        canvas.rotate(math.pi);
      case 3:
        canvas.translate(0, image.width.toDouble());
        canvas.rotate(-math.pi / 2);
    }
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = colorFilter,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SplitHalfPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.half != half ||
      oldDelegate.colorFilter != colorFilter ||
      oldDelegate.rotation.quarterTurns != rotation.quarterTurns;
}

class _PageScrubber extends StatefulWidget {
  static const barHeight = 42.0;
  static const cornerRadius = 22.0;
  static const barPadding = EdgeInsets.fromLTRB(16, 10, 16, 16);
  static double get overlayHeight => barHeight + barPadding.vertical;

  const _PageScrubber({
    required this.glass,
    required this.previews,
    required this.rotationFor,
    required this.page,
    required this.pageCount,
    required this.onChanged,
    required this.onChangeEnd,
    required this.pageLabel,
    required this.doublePage,
    required this.splitWidePages,
    required this.direction,
    required this.onPrevious,
    required this.onNext,
    required this.showVolumeControls,
    this.onPreviousVolume,
    this.onNextVolume,
    this.onChooseVolume,
    this.previousVolumeTitle,
    this.nextVolumeTitle,
  });

  final bool glass;
  final ReaderPreviewCache previews;
  final int Function(int page) rotationFor;
  final String pageLabel;
  final bool doublePage, splitWidePages;
  final ComicReadingDirection direction;
  final VoidCallback? onPrevious, onNext;
  final bool showVolumeControls;
  final VoidCallback? onPreviousVolume, onNextVolume, onChooseVolume;
  final String? previousVolumeTitle, nextVolumeTitle;
  final int page;
  final int pageCount;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;

  @override
  State<_PageScrubber> createState() => _PageScrubberState();
}

// Keep the Material value indicator in the slider's semantics subtree while
// the Navigator animates the reader route (flutter/flutter#190357).
Widget _readerSliderOverlay(Slider slider) => Overlay.wrap(
  alwaysSizeToContent: true,
  clipBehavior: Clip.none,
  child: slider,
);

class _PageScrubberState extends State<_PageScrubber> {
  final _barStack = GlobalKey();
  final _slider = GlobalKey();
  Timer? _debounce;
  int? _previewPage;
  ui.Image? _previewImage;
  ReaderPreviewRequest? _request;
  bool _previewFailed = false;
  bool _dragging = false;
  double? _dragValue;
  (String, TextStyle, TextScaler, TextDirection)? _pageLabelMeasurement;
  double _pageLabelWidth = 0;

  bool get _rightToLeft =>
      widget.direction == ComicReadingDirection.rightToLeft;

  bool get _usesMacSlider =>
      !kIsWeb &&
      CNNativeGlass.available &&
      Theme.of(context).platform == TargetPlatform.macOS;

  double _trackInset(double width) => _usesMacSlider
      ? _MacPageTrackShape.insetFor(width)
      : math.min(width / 2, 24);

  void _setDragging(bool dragging) {
    if (_dragging != dragging) setState(() => _dragging = dragging);
  }

  BoxDecoration _barBackground(BuildContext context) {
    final palette = CNPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return BoxDecoration(
      color: palette.surfaceElevated,
      borderRadius: BorderRadius.circular(_PageScrubber.cornerRadius),
      border: Border.all(
        color: palette.separator,
        width: highContrast ? 1 : .7,
      ),
      boxShadow: highContrast
          ? const []
          : [
              BoxShadow(
                color: Colors.black.withValues(alpha: palette.dark ? .14 : .06),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
    );
  }

  double _trackFraction(double fraction) =>
      _rightToLeft ? 1 - fraction : fraction;

  void _preview(double? value) {
    final page = value?.round().clamp(0, widget.pageCount - 1);
    if (_previewPage == page) return;
    _debounce?.cancel();
    _releasePreview();
    setState(() {
      _previewPage = page;
      _previewFailed = false;
      _previewImage = page == null ? null : widget.previews.cached(page);
    });
    if (page != null && _previewImage == null) {
      _debounce = Timer(const Duration(milliseconds: 40), _loadPreview);
    }
  }

  void _releasePreview() {
    _request?.dispose();
    _request = null;
    _previewImage?.dispose();
    _previewImage = null;
  }

  Future<void> _loadPreview() async {
    final page = _previewPage;
    if (page == null || !mounted) return;
    final request = _request = widget.previews.request(page);
    try {
      final image = await request.future;
      if (mounted && identical(_request, request) && _previewPage == page) {
        setState(() => _previewImage = image);
      } else {
        image.dispose();
      }
    } catch (_) {
      if (mounted && identical(_request, request) && _previewPage == page) {
        setState(() => _previewFailed = true);
      }
    } finally {
      request.dispose();
      if (identical(_request, request)) _request = null;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _releasePreview();
    super.dispose();
  }

  Widget _buildPreview(BuildContext context) {
    final box = _slider.currentContext?.findRenderObject() as RenderBox?;
    final bar = _barStack.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || bar == null || !bar.hasSize) {
      return const SizedBox.shrink();
    }
    final origin = box.localToGlobal(Offset.zero);
    final barOrigin = bar.localToGlobal(Offset.zero);
    final width = MediaQuery.sizeOf(context).width;
    final fraction = widget.pageCount > 1
        ? (_previewPage ?? 0) / (widget.pageCount - 1)
        : 0.0;
    final trackInset = _trackInset(box.size.width);
    final left =
        (origin.dx +
                trackInset +
                _trackFraction(fraction) * (box.size.width - 2 * trackInset) -
                70)
            .clamp(8.0, (width - 148).clamp(8.0, double.infinity));
    return Positioned(
      left: left - barOrigin.dx,
      top: (origin.dy - 214).clamp(8.0, double.infinity) - barOrigin.dy,
      child: IgnorePointer(
        child: Material(
          elevation: 10,
          borderRadius: BorderRadius.circular(12),
          color: Theme.of(context).colorScheme.surface,
          child: SizedBox(
            width: 140,
            height: 202,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: _previewImage != null
                          ? RotatedBox(
                              quarterTurns: widget.rotationFor(
                                _previewPage ?? widget.page,
                              ),
                              child: RawImage(
                                image: _previewImage,
                                key: ValueKey('reader-preview-$_previewPage'),
                                fit: BoxFit.contain,
                              ),
                            )
                          : Center(
                              child: _previewFailed
                                  ? const Text(
                                      '预览不可用',
                                      style: TextStyle(fontSize: 11),
                                    )
                                  : const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '第 ${(_previewPage ?? 0) + 1} / ${widget.pageCount} 页',
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _volumeButton(
    String tooltip,
    IconData icon,
    VoidCallback? onPressed, {
    String? title,
  }) => Semantics(
    hint: title,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 34, height: 38),
    ),
  );

  Widget _buildSlider(BuildContext context) {
    final slider = Directionality(
      textDirection: _rightToLeft ? TextDirection.rtl : TextDirection.ltr,
      child: _readerSliderOverlay(
        CNPreviewSlider(
          key: _slider,
          onPreview: _preview,
          min: 0,
          max: (widget.pageCount - 1).toDouble(),
          divisions: widget.pageCount > 1 && (!_usesMacSlider || !_dragging)
              ? widget.pageCount - 1
              : null,
          value: (_dragValue ?? widget.page.toDouble()).clamp(
            0,
            (widget.pageCount - 1).toDouble(),
          ),
          label: '${widget.page + 1} / ${widget.pageCount}',
          onChangeStart: _usesMacSlider ? (_) => _setDragging(true) : null,
          onChanged: (value) {
            if (_usesMacSlider) {
              setState(() {
                _dragValue = value;
                _dragging = true;
              });
            } else {
              _dragging = true;
            }
            _preview(value);
            widget.onChanged(value.round());
          },
          onChangeEnd: (value) {
            setState(() {
              _dragging = false;
              _dragValue = null;
            });
            _preview(null);
            widget.onChangeEnd(value.round());
          },
        ),
      ),
    );
    if (!_usesMacSlider) return slider;

    final palette = CNPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final glass = widget.glass && CNLiquidGlassScope.isEnabled(context);
    final track = highContrast
        ? palette.textSecondary
        : Colors.black.withValues(alpha: palette.dark ? .58 : .24);
    return ValueListenableBuilder<bool>(
      valueListenable: CNNativeGlass.systemAllowsGlass,
      child: SizedBox(height: _PageScrubber.barHeight, child: slider),
      builder: (context, allowed, child) => TweenAnimationBuilder<double>(
        tween: Tween<double>(
          begin: 0,
          end: glass && allowed && _dragging ? 1 : 0,
        ),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 130),
        curve: Curves.easeOutCubic,
        child: child,
        builder: (context, press, child) => SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: highContrast ? 5 : 4,
            trackShape: const _MacPageTrackShape(),
            activeTrackColor: palette.accent,
            inactiveTrackColor: track,
            disabledActiveTrackColor: track,
            disabledInactiveTrackColor: track,
            thumbColor: palette.dark ? const Color(0xFFE6E7EB) : Colors.white,
            disabledThumbColor: palette.dark
                ? const Color(0xFF929299)
                : const Color(0xFFBCBDC3),
            thumbShape: _MacPageThumbShape(
              press: glass && allowed ? press : 0,
              highContrast: highContrast,
            ),
            overlayShape: SliderComponentShape.noOverlay,
            overlayColor: WidgetStateColor.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? palette.accent
                  : Colors.transparent,
            ),
            tickMarkShape: SliderTickMarkShape.noTickMark,
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: child!,
        ),
      ),
    );
  }

  Widget _pageCountLabel(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium!.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      color: CNPalette.of(context).textSecondary,
    );
    final lastPage = widget.pageCount.toString();
    final widest = widget.doublePage
        ? '$lastPage-$lastPage / $lastPage'
        : widget.splitWidePages
        ? '${lastPage}b / $lastPage'
        : '$lastPage / $lastPage';
    // Reserve label width so a spread, split page or extra digit cannot move
    // the track under the pointer. Only remeasure when the label style changes.
    final measurement = (
      widest,
      style,
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    if (measurement != _pageLabelMeasurement) {
      _pageLabelMeasurement = measurement;
      final label = TextPainter(
        text: TextSpan(text: widest, style: style),
        textDirection: measurement.$4,
        textScaler: measurement.$3,
        maxLines: 1,
      )..layout();
      _pageLabelWidth = label.width.ceilToDouble();
      label.dispose();
    }
    return SizedBox(
      width: _pageLabelWidth,
      child: Text(
        widget.pageLabel,
        style: style,
        textAlign: TextAlign.center,
        maxLines: 1,
      ),
    );
  }

  // The hover preview can paint above the bar without joining the route overlay.
  @override
  Widget build(BuildContext context) => Stack(
    key: _barStack,
    clipBehavior: Clip.none,
    children: [
      MouseRegion(
        onExit: (_) {
          if (!_dragging) _preview(null);
        },
        onHover: (event) {
          if (_dragging) return;
          final box = _slider.currentContext?.findRenderObject() as RenderBox?;
          if (box == null) return;
          final local = box.globalToLocal(event.position);
          if (!box.size.contains(local)) {
            _preview(null);
            return;
          }
          final inset = _trackInset(box.size.width);
          final fraction =
              ((local.dx - inset) / math.max(1.0, box.size.width - 2 * inset))
                  .clamp(0.0, 1.0);
          _preview(_trackFraction(fraction) * (widget.pageCount - 1));
        },
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: widget.showVolumeControls ? 560 : 480,
              ),
              child: Padding(
                padding: _PageScrubber.barPadding,
                child: CNLiquidGlass(
                  enabled: widget.glass,
                  radius: _PageScrubber.cornerRadius,
                  fallbackDecoration: _barBackground(context),
                  child: SizedBox(
                    height: _PageScrubber.barHeight,
                    child: Row(
                      children: [
                        if (widget.showVolumeControls) ...[
                          _volumeButton(
                            '选择卷册',
                            CupertinoIcons.collections,
                            widget.onChooseVolume,
                          ),
                          _volumeButton(
                            '上一卷',
                            Icons.skip_previous_rounded,
                            widget.onPreviousVolume,
                            title: widget.previousVolumeTitle,
                          ),
                          const VerticalDivider(
                            width: 6,
                            indent: 9,
                            endIndent: 9,
                          ),
                        ],
                        IconButton(
                          tooltip: '上一页',
                          onPressed: widget.onPrevious,
                          icon: Icon(
                            widget.direction ==
                                    ComicReadingDirection.leftToRight
                                ? CupertinoIcons.chevron_left
                                : CupertinoIcons.chevron_right,
                          ),
                        ),
                        Expanded(child: _buildSlider(context)),
                        _pageCountLabel(context),
                        IconButton(
                          tooltip: '下一页',
                          onPressed: widget.onNext,
                          icon: Icon(
                            widget.direction ==
                                    ComicReadingDirection.leftToRight
                                ? CupertinoIcons.chevron_right
                                : CupertinoIcons.chevron_left,
                          ),
                        ),
                        if (widget.showVolumeControls) ...[
                          const VerticalDivider(
                            width: 6,
                            indent: 9,
                            endIndent: 9,
                          ),
                          _volumeButton(
                            '下一卷',
                            Icons.skip_next_rounded,
                            widget.onNextVolume,
                            title: widget.nextVolumeTitle,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      if (_previewPage != null) _buildPreview(context),
    ],
  );
}

class _MacPageTrackShape extends SliderTrackShape {
  const _MacPageTrackShape();

  static double insetFor(double width) =>
      math.min(18, math.max(0.0, (width - 1) / 2));

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final width = parentBox.size.width;
    return Rect.fromCenter(
      center: offset + Offset(width / 2, parentBox.size.height / 2),
      width: width - 2 * insetFor(width),
      height: sliderTheme.trackHeight!,
    );
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
    );
    final radius = Radius.circular(track.height / 2);
    final paint = Paint()
      ..color = Color.lerp(
        sliderTheme.disabledInactiveTrackColor,
        sliderTheme.inactiveTrackColor,
        enableAnimation.value,
      )!;
    context.canvas.drawRRect(RRect.fromRectAndRadius(track, radius), paint);
    final fill = textDirection == TextDirection.ltr
        ? Rect.fromLTRB(track.left, track.top, thumbCenter.dx, track.bottom)
        : Rect.fromLTRB(thumbCenter.dx, track.top, track.right, track.bottom);
    paint.color = Color.lerp(
      sliderTheme.disabledActiveTrackColor,
      sliderTheme.activeTrackColor,
      enableAnimation.value,
    )!;
    context.canvas.drawRRect(RRect.fromRectAndRadius(fill, radius), paint);
  }
}

class _MacPageThumbShape extends SliderComponentShape {
  const _MacPageThumbShape({required this.press, required this.highContrast});

  final double press;
  final bool highContrast;

  static const _rest = Size(18, 12);
  static const _pressed = Size(32, 17);

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => _pressed;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final size = Size.lerp(_rest, _pressed, press)!;
    final rect = Rect.fromCenter(
      center: center,
      width: size.width,
      height: size.height,
    );
    final radius = Radius.circular(size.height / 2);
    final thumb = RRect.fromRectAndRadius(rect, radius);
    final canvas = context.canvas;
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = highContrast ? 1.25 : .65
      ..color = highContrast ? Colors.black : const Color(0x34000000);
    final fill = Paint()
      ..color = Color.lerp(
        sliderTheme.disabledThumbColor,
        sliderTheme.thumbColor,
        enableAnimation.value,
      )!;
    if (press > 0) {
      fill.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(fill.color, Colors.white, press * .8)!,
          fill.color.withValues(alpha: 1 - .29 * press),
        ],
      ).createShader(rect);
    }
    canvas.drawRRect(thumb, fill);
    canvas.drawRRect(thumb.deflate(border.strokeWidth / 2), border);
    if (sliderTheme.overlayColor case final focus? when focus.a > 0) {
      canvas.drawRRect(
        thumb.inflate(2),
        Paint()
          ..color = focus
          ..style = PaintingStyle.stroke
          ..strokeWidth = highContrast ? 2 : 1.5,
      );
    }
  }
}

class _InteractivePageFramePreview extends StatelessWidget {
  const _InteractivePageFramePreview({
    super.key,
    required this.frame,
    required this.progress,
    required this.axis,
    required this.reverse,
    required this.fade,
  });

  final ReaderCurlFrame frame;
  final Animation<double> progress;
  final Axis axis;
  final bool reverse;
  final bool fade;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _InteractivePageFramePainter(
        frame,
        progress,
        axis,
        reverse,
        fade,
      ),
    ),
  );
}

class _InteractivePageFramePainter extends CustomPainter {
  _InteractivePageFramePainter(
    this.frame,
    this.progress,
    this.axis,
    this.reverse,
    this.fade,
  ) : super(repaint: progress);

  final ReaderCurlFrame frame;
  final Animation<double> progress;
  final Axis axis;
  final bool reverse;
  final bool fade;

  @override
  void paint(Canvas canvas, Size size) {
    if (frame.isDisposed || frame.size.isEmpty) return;
    final t = progress.value.clamp(0.0, 1.0);
    if (t >= 1) return;
    if (fade) {
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..color = Colors.white.withValues(alpha: 1 - t),
      );
      canvas.drawPicture(frame.picture);
      canvas.restore();
      return;
    }
    final direction = reverse ? -1.0 : 1.0;
    final offset = axis == Axis.horizontal
        ? Offset(-direction * size.width * t, 0)
        : Offset(0, -direction * size.height * t);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.drawPicture(frame.picture);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InteractivePageFramePainter oldDelegate) =>
      frame != oldDelegate.frame ||
      progress != oldDelegate.progress ||
      axis != oldDelegate.axis ||
      reverse != oldDelegate.reverse ||
      fade != oldDelegate.fade;
}
