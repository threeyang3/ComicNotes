import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderCustomPaint, RenderImage, ScrollCacheExtent;
import 'package:flutter/services.dart';

import 'annotation_canvas.dart';
import 'reader_core.dart';
import 'reader_preferences.dart';
import 'reader_navigator.dart';
import 'reader_page_cache.dart';

class ComicReaderScreen extends StatefulWidget {
  const ComicReaderScreen({
    super.key,
    required this.document,
    this.initialPage = 0,
    this.sourceAnnotation,
    this.lookupOnly = false,
    this.onContinueReading,
    this.title,
    this.subtitle,
    this.onPageChanged,
    this.onProgressChanged,
    this.annotations = const [],
    this.onRegionCreated,
    this.createAnnotation,
    this.onSaveAnnotation,
    this.annotationEditorBuilder,
    this.confirmDiscardAnnotation,
    this.preferences = const ReaderPreferences(),
    this.onPreferencesChanged,
    this.onSetDefaults,
    this.onResetPreferences,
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
  });

  final ReaderPreferences preferences;
  final ValueChanged<ReaderPreferences>? onPreferencesChanged, onSetDefaults;
  final ReaderPreferences Function()? onResetPreferences;
  final VoidCallback? onPreviousVolume, onNextVolume, onChooseVolume;
  final String? previousVolumeTitle, nextVolumeTitle, nextVolumeWarning;
  final bool showVolumeEnd;
  final String? volumeLoadingLabel;
  final VoidCallback? onCancelVolume, onReturnFromVolumeEnd;
  final ComicDocument document;
  final String? title;
  final String? subtitle;
  final int initialPage;
  final Annotation? sourceAnnotation;
  final bool lookupOnly;
  final ValueChanged<int>? onContinueReading;
  final ValueChanged<int>? onPageChanged;

  /// Reports the current page anchor and whether its visible group contains
  /// the last page, including the first frame of normal reading.
  final void Function(int pageIndex, bool completed)? onProgressChanged;
  final List<Annotation> annotations;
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
  final Future<void> Function(Annotation)? onSaveAnnotation;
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

class _ComicReaderScreenState extends State<ComicReaderScreen> {
  late int _page = widget.initialPage.clamp(
    0,
    widget.document.pages.length - 1,
  );
  late final ReaderPageCache _pageCache = ReaderPageCache(
    readPage: widget.document.readPage,
    pageCount: widget.document.pageCount,
  );

  @override
  void initState() {
    super.initState();
    _applyPreferences(widget.preferences);
    if (_volumeBusy) _pageCache.setReadAheadPaused(true);
    _pageCache.focus(_pagesFor(_page));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lookupOnly) return;
      widget.onProgressChanged?.call(
        _page,
        _pagesFor(_page).contains(widget.document.pageCount - 1),
      );
    });
  }

  @override
  void didUpdateWidget(covariant ComicReaderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.volumeLoadingLabel != null) != _volumeBusy) {
      _pageCache.setReadAheadPaused(_leavingReader || _volumeBusy);
      if (_volumeBusy) _focusNode.requestFocus();
    }
  }

  late PageController _pageController = PageController(
    initialPage: _positionForPage(_page),
  );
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
  bool get _hasVolumeEnd => widget.showVolumeEnd || widget.onNextVolume != null;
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
    if (_lookupOnly) return;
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
    final draft = create(pageIndex, _pageIdAt(pageIndex), region, kind);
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
      if (!mounted) return;
      _savedAnnotation(draft);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(kind == AnnotationKind.bookmark ? '已添加页面书签' : '已收藏画面'),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingCapture = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未能保存，已保留选区。请在侧栏重试。')));
    }
  }

  void _savedAnnotation(Annotation note) {
    if (!_savingCapture) _preservePosition();
    setState(() {
      _annotations.removeWhere((value) => value.id == note.id);
      _annotations.add(note);
      _draft = null;
      _savingCapture = false;
    });
    _focusNode.requestFocus();
  }

  Future<void> _closeReader({VoidCallback? onClose}) async {
    if (_savingCapture) return;
    if (_volumeBusy) widget.onCancelVolume?.call();
    if (_draft != null &&
        !(await widget.confirmDiscardAnnotation?.call() ?? false)) {
      return;
    }
    if (!mounted) return;
    _pauseReadAheadForExit();
    setState(() => _allowClose = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (onClose != null) {
        onClose();
      } else {
        Navigator.of(context).pop();
      }
    });
  }

  void _pauseReadAheadForExit() {
    _leavingReader = true;
    _pageCache.setReadAheadPaused(true);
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
              child: editor,
            ),
          ],
        );
      },
    );
  }

  ReaderFit _fit = ReaderFit.page;
  ReaderLayout _layout = ReaderLayout.horizontal;
  late ComicReadingDirection _direction = widget.document.prefersRightToLeft
      ? ComicReadingDirection.rightToLeft
      : ComicReadingDirection.leftToRight;
  bool _coverAlone = true;
  bool _doublePage = false;
  bool _splitWidePages = false;
  bool _swapSplitHalves = false;
  bool _currentPageIsWide = false;
  int _splitHalf = 0;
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
  bool _focusMode = false;
  bool _ownsFullscreen = false;
  bool _openingFullscreen = false;
  static const _readerWindow = MethodChannel('comicnotes/reader-window');
  Offset _doubleTapPosition = Offset.zero;

  ReaderPreferences get _preferences => ReaderPreferences(
    fit: _fit.name,
    layout: _layout.name,
    direction: _direction.name,
    doublePage: _doublePage,
    splitWide: _splitWidePages,
    swapSplitHalves: _swapSplitHalves,
    coverAlone: _coverAlone,
    brightness: _brightness,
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
  }

  void _savePreferences() => widget.onPreferencesChanged?.call(_preferences);
  int _spreadStart(int page) =>
      _layoutEngine.pageAtPosition(_layoutEngine.positionForPage(page));

  void _zoom(double scale, {Offset? anchor}) {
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

  Future<void> _openNavigator() async {
    final target = CNNativeForms.available
        ? await _nativeNavigator()
        : await showDialog<int>(
            context: context,
            builder: (_) => ReaderNavigator(
              document: widget.document,
              page: _page,
              annotations: _annotations,
            ),
          );
    if (target != null && mounted) {
      _setPage(target);
      _focusNode.requestFocus();
    }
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
    _preservePosition();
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
        if (anchor != null) _splitHalf = _halfFor(anchor.point.dx);
        _currentPageIsWide =
            _splitWidePages && !_usesSpreads && _currentPageIsWide;
        if (_paging != oldPaging) _resetPageController();
      }
      _scrubPage = null;
    });
    if (savePreferences) _savePreferences();
    _pageCache.focus(_pagesFor(_page));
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
          _splitHalf != _halfFor(anchor.point.dx)) {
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
    if (_canTapForFocusMode && _isViewportCenter(event.localPosition)) return;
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
      if (_usesSpreads && page != _page) setState(() => _page = page);
      return;
    }
  }

  Future<int?> _nativeNavigator() async {
    late CNNativePanel panel;
    panel = CNNativePanel(
      title: '页面与笔记',
      items: [
        {
          'type': 'choice',
          'id': 'page',
          'label': '跳转页面',
          'value': '$_page',
          'options': [
            for (var i = 0; i < widget.document.pageCount; i++)
              {'value': '$i', 'label': '第 ${i + 1} 页'},
          ],
        },
        {
          'type': 'choice',
          'id': 'note',
          'label': '笔记',
          'value': '',
          'options': [
            {'value': '', 'label': '选择笔记…'},
            for (final note in _annotations)
              for (var i = 0; i < widget.document.pageCount; i++)
                if (widget.document.pageAt(i).id == note.pageId)
                  {
                    'value': '$i',
                    'label': '第 ${i + 1} 页 · ${_noteTitle(note)}',
                  },
          ],
        },
        {'label': '选择页面或笔记后直接跳转。'},
      ],
      onAction: (_, value) async {
        if (value is String && value.isNotEmpty) await panel.close(value);
      },
    );
    final result = await panel.show();
    return result == null ? null : int.tryParse(result);
  }

  Future<void> _nativeTools() async {
    late CNNativePanel panel;
    List<Map<String, Object?>> items() => [
      {
        'type': 'choice',
        'id': 'preset',
        'label': '阅读预设',
        'value':
            ReaderPreset.values
                .where((p) => p.matches(_preferences))
                .firstOrNull
                ?.name ??
            '',
        'options': [
          {'value': '', 'label': '自定义'},
          for (final preset in ReaderPreset.values)
            {'value': preset.name, 'label': preset.label},
        ],
      },
      {
        'type': 'choice',
        'id': 'direction',
        'label': '阅读方向',
        'value': _direction.name,
        'options': [
          {'value': 'rightToLeft', 'label': '从右往左'},
          {'value': 'leftToRight', 'label': '从左往右'},
        ],
      },
      {
        'type': 'choice',
        'id': 'layout',
        'label': '翻页方式',
        'value': _layout.name,
        'options': [
          {'value': 'horizontal', 'label': '横向翻页'},
          {'value': 'vertical', 'label': '纵向翻页'},
          {'value': 'continuous', 'label': '连续滚动'},
        ],
      },
      {
        'type': 'choice',
        'id': 'fit',
        'label': '适应画面',
        'value': _fit.name,
        'options': [
          {'value': 'page', 'label': '整页'},
          {'value': 'width', 'label': '宽度'},
          {'value': 'height', 'label': '高度'},
        ],
      },
      {
        'type': 'toggle',
        'id': 'doublePage',
        'label': '双页显示（独立于预设）',
        'value': _doublePage,
      },
      {
        'type': 'toggle',
        'id': 'coverAlone',
        'label': '封面单独显示',
        'value': _coverAlone,
      },
      {
        'type': 'toggle',
        'id': 'splitWide',
        'label': '裁剪宽幅双页图',
        'value': _splitWidePages,
      },
      {
        'type': 'toggle',
        'id': 'swapSplitHalves',
        'label': '裁剪后左右调换',
        'value': _swapSplitHalves,
      },
      {'label': '宽幅裁剪在单页翻页模式生效。连续滚动按单页显示，保留双页设置。'},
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
      {'label': '仅调整阅读画面，不改变系统亮度。'},
      {'type': 'button', 'id': 'focus', 'label': _focusMode ? '显示工具栏' : '沉浸阅读'},
      if (widget.onSetDefaults != null)
        {'type': 'button', 'id': 'defaults', 'label': '将当前设置设为全局默认'},
      if (widget.onResetPreferences != null)
        {'type': 'button', 'id': 'reset', 'label': '本系列恢复全局默认'},
      {'label': 'G 页面与笔记 · ＋ / － 缩放 · 0 重置 · F 沉浸阅读'},
    ];
    panel = CNNativePanel(
      title: '阅读工具',
      items: items(),
      onAction: (id, value) async {
        if (!mounted) {
          await panel.close();
          return;
        }
        if (id == 'preset') {
          if (value != '')
            _selectPreset(ReaderPreset.values.byName(value as String));
        } else if (id == 'zoom' || id == 'resetZoom') {
          _zoom(id == 'resetZoom' ? 1 : (value as num).toDouble());
        } else if (id == 'defaults') {
          widget.onSetDefaults?.call(_preferences);
        } else if (id == 'focus') {
          _setFocusMode(!_focusMode);
          await panel.close();
          return;
        } else {
          final preferences = id == 'reset'
              ? widget.onResetPreferences!()
              : ReaderPreferences.fromJson({
                  ..._preferences.toJson(),
                  id: value,
                });
          if (id == 'brightness') {
            setState(() => _brightness = preferences.brightness);
            _savePreferences();
          } else {
            _changeDisplay(
              () => _applyPreferences(preferences),
              savePreferences: id != 'reset',
            );
          }
        }
        await panel.update(items());
      },
    );
    await panel.show();
    if (mounted) _focusNode.requestFocus();
  }

  Future<void> _openTools() => CNNativeForms.available
      ? _nativeTools()
      : showDialog<void>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, refresh) => CNDialog(
              title: const Text(
                '阅读工具',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              content: SizedBox(
                width: 400,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('阅读预设', style: TextStyle(fontSize: 13)),
                      DropdownButton<ReaderPreset>(
                        isExpanded: true,
                        underline: const SizedBox.shrink(),
                        borderRadius: BorderRadius.circular(10),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        value: ReaderPreset.values
                            .where((p) => p.matches(_preferences))
                            .firstOrNull,
                        hint: const Text('自定义设置'),
                        items: [
                          for (final preset in ReaderPreset.values)
                            DropdownMenuItem(
                              value: preset,
                              child: Text(preset.label),
                            ),
                        ],
                        onChanged: (preset) {
                          if (preset == null) return;
                          _selectPreset(preset);
                          refresh(() {});
                        },
                      ),
                      Text(
                        ReaderPreset.values
                                .where((p) => p.matches(_preferences))
                                .firstOrNull
                                ?.description ??
                            '已微调，可从阅读布局继续调整',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '自动记住到本系列；亮度保持不变。',
                        style: TextStyle(fontSize: 11),
                      ),
                      const Divider(height: 24),
                      const Text('页面显示（独立于预设）', style: TextStyle(fontSize: 13)),
                      const SizedBox(height: 10),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('单页')),
                          ButtonSegment(value: true, label: Text('双页')),
                        ],
                        selected: {_doublePage},
                        onSelectionChanged: (value) {
                          _changeDisplay(() => _doublePage = value.single);
                          refresh(() {});
                        },
                      ),
                      if (_layout == ReaderLayout.continuous)
                        const Text(
                          '连续滚动暂按单页显示；双页选择会保留。',
                          style: TextStyle(fontSize: 11),
                        ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '裁剪宽幅双页图',
                          style: TextStyle(fontSize: 13),
                        ),
                        subtitle: const Text(
                          '沿中线分成左右两半，单页翻页模式生效',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: _splitWidePages,
                        onChanged: (value) {
                          _changeDisplay(() => _splitWidePages = value);
                          refresh(() {});
                        },
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '裁剪后左右调换',
                          style: TextStyle(fontSize: 13),
                        ),
                        subtitle: const Text(
                          '交换两半的阅读先后，不镜像图片',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: _swapSplitHalves,
                        onChanged: (value) {
                          _changeDisplay(() => _swapSplitHalves = value);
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
                      Slider(
                        value: _brightness,
                        min: .2,
                        max: 1,
                        divisions: 16,
                        label: '${(_brightness * 100).round()}%',
                        onChanged: (value) {
                          setState(() => _brightness = value);
                          _savePreferences();
                          refresh(() {});
                        },
                      ),
                      const Text(
                        '只调整阅读画面，不改变系统亮度。',
                        style: TextStyle(fontSize: 11),
                      ),
                      const SizedBox(height: 16),
                      TextButton.icon(
                        onPressed: () {
                          _setFocusMode(!_focusMode);
                          Navigator.pop(context);
                        },
                        icon: const Icon(CupertinoIcons.eye, size: 16),
                        label: Text(_focusMode ? '显示工具栏' : '沉浸阅读'),
                      ),
                      if (widget.onSetDefaults != null)
                        TextButton(
                          onPressed: () {
                            widget.onSetDefaults!(_preferences);
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(content: Text('已设为全局默认')),
                            );
                          },
                          child: const Text('将当前设置设为全局默认'),
                        ),
                      if (widget.onResetPreferences != null)
                        TextButton(
                          onPressed: () {
                            final defaults = widget.onResetPreferences!();
                            _changeDisplay(
                              () => _applyPreferences(defaults),
                              savePreferences: false,
                            );
                            refresh(() {});
                          },
                          child: const Text('本系列恢复全局默认'),
                        ),
                      const Divider(),
                      const Text('''G  页面与笔记
＋ / －  缩放    0  重置
F  沉浸阅读    Esc  恢复工具栏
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

  Offset _trackpadPan = Offset.zero;
  bool _trackpadCanTurn = false;

  void _trackpadStart(PointerPanZoomStartEvent event) {
    _trackpadPan = Offset.zero;
    _trackpadCanTurn =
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
    final next = _direction == ComicReadingDirection.rightToLeft
        ? distance > 0
        : distance < 0;
    if (next) {
      _nextReadingStep();
    } else {
      _previousReadingStep();
    }
  }

  Widget _viewport(Widget child) => LayoutBuilder(
    key: _viewportKey,
    builder: (context, constraints) {
      if (_viewportSize != constraints.biggest) {
        _pendingAnchor ??= _heldAnchor ?? _lastAnchor;
      }
      _viewportSize = constraints.biggest;
      _scheduleRestore();
      return Listener(
        key: const ValueKey('reader-trackpad'),
        onPointerDown: _focusImage,
        onPointerSignal: (_) {
          if (_layout == ReaderLayout.continuous) _forgetAnchor();
        },
        onPointerPanZoomStart: _trackpadStart,
        onPointerPanZoomUpdate: _trackpadUpdate,
        onPointerPanZoomEnd: _trackpadEnd,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: _canTapForFocusMode
              ? (details) {
                  if (_isViewportCenter(details.localPosition)) {
                    _setFocusMode(!_focusMode);
                  }
                }
              : null,
          onDoubleTapDown: _annotationMode
              ? null
              : (details) => _doubleTapPosition = details.localPosition,
          onDoubleTap: _annotationMode
              ? null
              : () => _zoom(
                  _zoomScale > 1.01 ? 1 : 2,
                  anchor: _doubleTapPosition,
                ),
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
    },
  );

  void _setPage(
    int page, {
    int initialSplitHalf = 0,
    bool recordProgress = true,
  }) {
    if (page < 0 || page >= widget.document.pages.length || page == _page)
      return;
    final previousPage = _page;
    final returningToOrigin =
        _layout == ReaderLayout.continuous && page == _continuousOrigin;
    _forgetAnchor();
    setState(() {
      _page = page;
      _transform.value = Matrix4.identity();
      _zoomScale = 1;
      _splitHalf = initialSplitHalf;
      _currentPageIsWide = false;
      if (_layout == ReaderLayout.continuous) _continuousOrigin = page;
    });
    if (_pageController.hasClients) {
      _pageController.jumpToPage(_positionForPage(page));
    }
    if (returningToOrigin && _continuousController.hasClients) {
      _jumpContinuous(0);
    }
    _pageCache.focus(_pagesFor(page), backwards: page < previousPage);
    if (recordProgress) {
      _reportPage(page);
    } else if (!_lookupOnly) {
      widget.onPageChanged?.call(page);
    }
  }

  void _moveSpread(int delta) {
    final next = _positionForPage(_page) + delta;
    if (next < 0 || next >= _displayCount) return;
    _setPage(_pageAtPosition(next));
  }

  void _nextReadingStep() {
    if (_splitWidePages && _currentPageIsWide && _splitHalf == 0) {
      _forgetAnchor();
      setState(() => _splitHalf = 1);
      return;
    }
    _splitHalf = 0;
    _currentPageIsWide = false;
    _moveSpread(1);
  }

  void _previousReadingStep() {
    if (_splitWidePages && _currentPageIsWide && _splitHalf == 1) {
      _forgetAnchor();
      setState(() => _splitHalf = 0);
      return;
    }
    _currentPageIsWide = false;
    final previous = _positionForPage(_page) - 1;
    if (previous < 0) return;
    _setPage(_pageAtPosition(previous), initialSplitHalf: 1);
  }

  Future<List<Uint8List>> _loadSpreadBytes(int page) =>
      Future.wait(_pagesFor(page).map(_bytesForPage));

  Future<Uint8List> _bytesForPage(int page) => _pageCache.get(page);

  void _resetPageController() {
    final oldController = _pageController;
    _pageController = PageController(initialPage: _positionForPage(_page));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => oldController.dispose(),
    );
  }

  (ReaderLayout, ComicReadingDirection, bool, bool) get _paging =>
      (_layout, _direction, _usesSpreads, _usesSpreads && _coverAlone);

  bool get _usesSpreads => _doublePage && _layout != ReaderLayout.continuous;

  ReaderLayoutEngine get _layoutEngine => ReaderLayoutEngine(
    direction: _direction == ComicReadingDirection.leftToRight
        ? ReadingDirection.ltr
        : ReadingDirection.rtl,
    mode: _usesSpreads ? ReaderPageMode.double : ReaderPageMode.single,
    coverAlone: _coverAlone,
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

  bool _isViewportCenter(Offset point) => Rect.fromCenter(
    center: _viewportSize.center(Offset.zero),
    width: (_viewportSize.width / 3).clamp(0.0, _usesSpreads ? 48.0 : 144.0),
    height: (_viewportSize.height / 3).clamp(0.0, 180.0),
  ).contains(point);

  void _setFocusMode(bool active) {
    if (active == _focusMode) return;
    _preservePosition();
    setState(() {
      _focusMode = active;
      _scrubPage = null;
    });
    _focusNode.requestFocus();
    if (!active && _ownsFullscreen) unawaited(_exitFullscreen());
  }

  Future<void> _enterFullscreenFocus() async {
    if (_openingFullscreen || _volumeBusy) return;
    _openingFullscreen = true;
    _setFocusMode(true);
    try {
      final entered = await _readerWindow.invokeMethod<bool>('enterFullscreen');
      if (entered == true) {
        if (mounted && !_leavingReader && _focusMode) {
          _ownsFullscreen = true;
        } else {
          await _exitFullscreen();
        }
      }
    } catch (_) {
      if (!mounted || !_focusMode) return;
      _setFocusMode(false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法进入全屏，请重试。')));
    } finally {
      _openingFullscreen = false;
    }
  }

  Future<void> _exitFullscreen() async {
    _ownsFullscreen = false;
    try {
      await _readerWindow.invokeMethod<bool>('exitFullscreen');
    } catch (_) {
      if (!mounted || _leavingReader) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法退出全屏，请使用系统全屏按钮。')));
    }
  }

  void _handleKey(KeyEvent event) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused?.widget is EditableText ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return;
    }
    if (event is! KeyDownEvent || ModalRoute.of(context)?.isCurrent == false)
      return;
    if (HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed)
      return;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.keyG:
        if (!_volumeBusy) unawaited(_openNavigator());
        return;
      case LogicalKeyboardKey.keyF:
        if (!_volumeBusy) _setFocusMode(!_focusMode);
        return;
      case LogicalKeyboardKey.escape:
        if (_volumeBusy) {
          widget.onCancelVolume?.call();
          return;
        }
        _setFocusMode(false);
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
    if (_ownsFullscreen) unawaited(_exitFullscreen());
    _sourceHighlightTimer?.cancel();
    _transform.dispose();
    _focusNode.dispose();
    _pageController.dispose();
    _continuousController.dispose();
    _pageCache.dispose();
    widget.document.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.document.pages[_page];
    final visiblePageIndexes = _layout == ReaderLayout.continuous
        ? Iterable<int>.generate(widget.document.pages.length)
        : _pagesFor(_page);
    final pageRegions = {
      for (final page in visiblePageIndexes)
        page: [..._annotations, if (_draft != null) _draft!]
            .where(
              (annotation) =>
                  _annotationMatchesPage(annotation, page) &&
                  annotation.region != null,
            )
            .map((annotation) => annotation.region!)
            .toList(),
    };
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
      child: KeyboardListener(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Scaffold(
          backgroundColor: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xff191919)
              : const Color(0xffe9e9e7),
          appBar: _focusMode
              ? null
              : CNGlassAppBar(
                  leadingBackground: false,
                  child: AppBar(
                    leading: BackButton(onPressed: _closeReader),
                    backgroundColor: Colors.transparent,
                    foregroundColor: CNPalette.of(context).textPrimary,
                    titleSpacing: 20,
                    centerTitle: true,
                    title: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title ?? current.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: CNPalette.of(context).textPrimary,
                          ),
                        ),
                        if (widget.subtitle?.isNotEmpty ?? false) ...[
                          const SizedBox(height: 3),
                          Text(
                            widget.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: CNPalette.of(context).textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                    actions: [
                      if (widget.onPreviousVolume != null ||
                          widget.onNextVolume != null ||
                          widget.onChooseVolume != null)
                        PopupMenuButton<String>(
                          tooltip: '切换卷册',
                          icon: const Icon(CupertinoIcons.collections),
                          enabled: _canChangeVolume,
                          onSelected: (value) {
                            if (!_canChangeVolume) return;
                            switch (value) {
                              case 'previous':
                                widget.onPreviousVolume?.call();
                              case 'next':
                                widget.onNextVolume?.call();
                              case 'choose':
                                widget.onChooseVolume?.call();
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'previous',
                              enabled: widget.onPreviousVolume != null,
                              child: Text(
                                widget.previousVolumeTitle == null
                                    ? '上一卷'
                                    : '上一卷：${widget.previousVolumeTitle}',
                              ),
                            ),
                            PopupMenuItem(
                              value: 'next',
                              enabled: widget.onNextVolume != null,
                              child: Text(
                                widget.nextVolumeTitle == null
                                    ? '下一卷'
                                    : '下一卷：${widget.nextVolumeTitle}',
                              ),
                            ),
                            if (widget.onChooseVolume != null)
                              const PopupMenuItem(
                                value: 'choose',
                                child: Text('选择卷册…'),
                              ),
                          ],
                        ),
                      IconButton(
                        tooltip: '页面与笔记',
                        onPressed: _volumeBusy ? null : _openNavigator,
                        icon: const Icon(CupertinoIcons.list_bullet),
                      ),
                      IconButton(
                        tooltip: '阅读工具',
                        onPressed: _volumeBusy ? null : _openTools,
                        icon: const Icon(CupertinoIcons.slider_horizontal_3),
                      ),
                      IconButton(
                        tooltip: '查看整页',
                        onPressed: _volumeBusy ? null : _viewFullPage,
                        icon: const Icon(CupertinoIcons.viewfinder),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '阅读布局',
                        enabled: !_volumeBusy,
                        icon: const Icon(CupertinoIcons.book),
                        onSelected: (value) => _changeDisplay(() {
                          switch (value) {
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
                        }),
                        itemBuilder: (context) => [
                          CNCheckedMenuItem(
                            value: 'horizontal',
                            checked: _layout == ReaderLayout.horizontal,
                            child: const Text('水平翻页'),
                          ),
                          CNCheckedMenuItem(
                            value: 'vertical',
                            checked: _layout == ReaderLayout.vertical,
                            child: const Text('垂直翻页'),
                          ),
                          CNCheckedMenuItem(
                            value: 'continuous',
                            checked: _layout == ReaderLayout.continuous,
                            child: const Text('连续滚动'),
                          ),
                          const PopupMenuDivider(height: 8),
                          CNCheckedMenuItem(
                            value: 'ltr',
                            checked:
                                _direction == ComicReadingDirection.leftToRight,
                            child: const Text('从左向右'),
                          ),
                          CNCheckedMenuItem(
                            value: 'rtl',
                            checked:
                                _direction == ComicReadingDirection.rightToLeft,
                            child: const Text('从右向左'),
                          ),
                          const PopupMenuDivider(height: 8),
                          CNCheckedMenuItem(
                            value: 'single',
                            checked: !_doublePage,
                            child: const Text('单页'),
                          ),
                          CNCheckedMenuItem(
                            value: 'double',
                            checked: _doublePage,
                            child: const Text('双页'),
                          ),
                          PopupMenuItem(
                            value: 'pairPrevious',
                            enabled: _usesSpreads && _spreadStart(_page) > 0,
                            child: const Text('双页配对前移一页'),
                          ),
                          PopupMenuItem(
                            value: 'pairNext',
                            enabled:
                                _usesSpreads &&
                                _spreadStart(_page) + 1 <
                                    widget.document.pageCount,
                            child: const Text('双页配对后移一页'),
                          ),
                          CNCheckedMenuItem(
                            value: 'cover',
                            checked: _coverAlone,
                            child: const Text('双页时封面独立（关闭以错位配对）'),
                          ),
                          CNCheckedMenuItem(
                            value: 'split',
                            checked: _splitWidePages,
                            child: const Text('宽页分半阅读'),
                          ),
                        ],
                      ),
                      PopupMenuButton<ReaderFit>(
                        tooltip: '页面适配',
                        enabled: !_volumeBusy,
                        initialValue: _fit,
                        onSelected: (fit) => _changeDisplay(() => _fit = fit),
                        itemBuilder: (context) => [
                          for (final entry in const {
                            ReaderFit.page: '适合整页',
                            ReaderFit.height: '适合高度',
                            ReaderFit.width: '适合宽度',
                          }.entries)
                            CNCheckedMenuItem(
                              value: entry.key,
                              checked: _fit == entry.key,
                              child: Text(entry.value),
                            ),
                        ],
                        icon: const Icon(
                          CupertinoIcons.arrow_up_left_arrow_down_right,
                        ),
                      ),
                      if (!kIsWeb &&
                          defaultTargetPlatform == TargetPlatform.macOS)
                        PopupMenuButton<bool>(
                          tooltip: '沉浸阅读',
                          enabled: !_volumeBusy,
                          icon: const Icon(CupertinoIcons.eye),
                          onSelected: (fullscreen) {
                            if (_volumeBusy) return;
                            if (fullscreen) {
                              unawaited(_enterFullscreenFocus());
                            } else {
                              _setFocusMode(true);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: false, child: Text('窗口沉浸')),
                            PopupMenuItem(value: true, child: Text('全屏沉浸')),
                          ],
                        )
                      else
                        IconButton(
                          tooltip: '沉浸阅读',
                          onPressed: _volumeBusy
                              ? null
                              : () => _setFocusMode(true),
                          icon: const Icon(CupertinoIcons.eye),
                        ),
                      if (widget.createAnnotation != null) ...[
                        IconButton(
                          tooltip: '收藏画面',
                          onPressed: !_canCapture
                              ? null
                              : () => setState(() {
                                  final active =
                                      _annotationMode && _quickCapture;
                                  _quickCapture = true;
                                  _annotationMode = !active;
                                }),
                          color: _annotationMode && _quickCapture
                              ? CNPalette.of(context).accent
                              : null,
                          icon: const Icon(CupertinoIcons.photo_on_rectangle),
                        ),
                        IconButton(
                          tooltip: '整页笔记',
                          onPressed: !_canCapture
                              ? null
                              : () => _capture(
                                  _page,
                                  null,
                                  kind: AnnotationKind.pageNote,
                                ),
                          icon: const Icon(CupertinoIcons.doc_text),
                        ),
                        IconButton(
                          tooltip: '页面书签',
                          onPressed: !_canCapture
                              ? null
                              : () => _capture(
                                  _page,
                                  null,
                                  kind: AnnotationKind.bookmark,
                                ),
                          icon: const Icon(CupertinoIcons.bookmark),
                        ),
                      ],
                      IconButton(
                        tooltip: _annotationMode
                            ? '退出批注模式'
                            : widget.createAnnotation == null
                            ? '选择区域添加批注'
                            : '画面笔记',
                        onPressed: !_canCapture
                            ? null
                            : () => setState(() {
                                final active =
                                    _annotationMode && !_quickCapture;
                                _quickCapture = false;
                                _annotationMode = !active;
                              }),
                        color: _annotationMode
                            ? CNPalette.of(context).accent
                            : null,
                        style: IconButton.styleFrom(
                          backgroundColor: _annotationMode
                              ? CNPalette.of(context).selected
                              : null,
                        ),
                        icon: const Icon(CupertinoIcons.pencil),
                      ),
                      const SizedBox(width: 12),
                    ],
                  ),
                ),
          body: _withAnnotationEditor(
            Stack(
              children: [
                Column(
                  children: [
                    if (_lookupOnly)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                '查阅笔记出处 · 暂不更新阅读进度',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            TextButton(
                              onPressed: _volumeBusy ? null : _continueReading,
                              child: const Text('继续阅读'),
                            ),
                          ],
                        ),
                      ),
                    if (_annotationMode)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          _quickCapture
                              ? '拖动框选画面后直接收藏 · 点击收藏按钮退出'
                              : '拖动框选画面，在侧栏记录笔记 · 点击铅笔退出',
                          style: TextStyle(
                            fontSize: 12,
                            color: CNPalette.of(context).textSecondary,
                          ),
                        ),
                      ),
                    Expanded(
                      child: _viewport(
                        Builder(
                          builder: (context) {
                            if (_layout == ReaderLayout.continuous) {
                              return NotificationListener<ScrollNotification>(
                                onNotification: (notification) {
                                  if (notification is ScrollStartNotification &&
                                      notification.dragDetails != null) {
                                    _forgetAnchor();
                                  }
                                  if (notification
                                          is ScrollUpdateNotification &&
                                      !_restoringScroll &&
                                      _pendingAnchor == null) {
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                          _updateContinuousPage();
                                        });
                                  }
                                  return false;
                                },
                                child: _continuousPages(pageRegions),
                              );
                            }
                            return PageView.builder(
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
                                  _direction ==
                                  ComicReadingDirection.rightToLeft,
                              physics:
                                  _annotationMode ||
                                      _zoomScale > 1.01 ||
                                      (_splitWidePages && _currentPageIsWide)
                                  ? const NeverScrollableScrollPhysics()
                                  : null,
                              onPageChanged: (position) {
                                if (position != _positionForPage(_page)) {
                                  _setPage(_pageAtPosition(position));
                                }
                              },
                              itemBuilder: (context, position) {
                                final pages = _pagesFor(
                                  _pageAtPosition(position),
                                );
                                return Center(
                                  child: Builder(
                                    builder: (context) => FutureBuilder<List<Uint8List>>(
                                      // Each viewport owns bytes for its own page(s).
                                      // A late remote response cannot be relabelled as
                                      // the current page by a shared outer snapshot.
                                      key: ValueKey(pages.join(',')),
                                      future: _loadSpreadBytes(
                                        _pageAtPosition(position),
                                      ),
                                      builder: (context, pageSnapshot) {
                                        if (pageSnapshot.hasError) {
                                          return Center(
                                            child: Text(
                                              _pageError(pageSnapshot.error),
                                            ),
                                          );
                                        }
                                        if (!pageSnapshot.hasData) {
                                          return const Center(
                                            child: CircularProgressIndicator(),
                                          );
                                        }
                                        return _pageStrip(
                                          pages,
                                          pageSnapshot.data!,
                                          pageRegions,
                                        );
                                      },
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ),
                    if (_layout != ReaderLayout.continuous &&
                        _atLastStep &&
                        _hasVolumeEnd)
                      _volumeEnd(),
                    if (!_focusMode)
                      _PageScrubber(
                        loadPreview: _bytesForPage,
                        page: _scrubPage ?? _page,
                        pageLabel: _scrubPage == null
                            ? _pageLabel
                            : '${_scrubPage! + 1} / ${widget.document.pages.length}',
                        direction: _direction,
                        onPrevious: _atFirstStep ? null : _previousReadingStep,
                        onNext: _atLastStep ? null : _nextReadingStep,
                        pageCount: widget.document.pages.length,
                        onChanged: (page) => setState(() => _scrubPage = page),
                        onChangeEnd: (page) {
                          setState(() => _scrubPage = null);
                          _setPage(page);
                        },
                      ),
                  ],
                ),
                if (_focusMode)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: IconButton.filledTonal(
                      tooltip: '显示工具栏',
                      onPressed: () => _setFocusMode(false),
                      icon: const Icon(CupertinoIcons.eye_slash, size: 17),
                    ),
                  ),
                if (widget.volumeLoadingLabel case final label?)
                  Positioned(
                    top: _focusMode ? 58 : 12,
                    left: 12,
                    right: 12,
                    child: Align(child: _volumeLoading(label)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _noteTitle(Annotation note) => note.title.trim().isNotEmpty
      ? note.title
      : note.body.isNotEmpty
      ? note.body
      : switch (note.kind) {
          AnnotationKind.region => '画面收藏',
          AnnotationKind.pageNote => '整页笔记',
          AnnotationKind.bookmark => '页面书签',
        };

  Widget _volumeEnd() {
    final nextTitle = widget.nextVolumeTitle;
    final nextWarning = widget.nextVolumeWarning;
    final next = widget.onNextVolume;
    final choose = widget.onChooseVolume;
    final returnToWork = widget.onReturnFromVolumeEnd;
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
                  label: Text(label),
                )
              else if (choose != null)
                TextButton(
                  onPressed: _canChangeVolume ? choose : null,
                  child: const Text('选择卷册…'),
                )
              else
                const Text('当前书库没有后续卷册'),
              if (widget.showVolumeEnd)
                TextButton(
                  onPressed: () => _closeReader(onClose: returnToWork),
                  child: Text(returnToWork == null ? '结束阅读' : '返回作品详情'),
                ),
            ],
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

  Future<void> _viewFullPage() async {
    final page = _layout == ReaderLayout.continuous
        ? _capturePosition()?.page ?? _page
        : _page;
    final bytes = _bytesForPage(page);
    final width = _cacheWidth(context) ~/ _pagesFor(page).length;
    await showDialog<void>(
      context: context,
      // Keep the original viewport and its draft mounted behind the preview.
      builder: (context) => Dialog(
        key: const ValueKey('reader-full-page-preview'),
        insetPadding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: '关闭整页预览',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            Expanded(
              child: Center(
                child: FutureBuilder<Uint8List>(
                  future: bytes,
                  builder: (_, snapshot) {
                    if (snapshot.hasError) {
                      return Text(_pageError(snapshot.error));
                    }
                    if (!snapshot.hasData) {
                      return const CircularProgressIndicator();
                    }
                    return Image.memory(
                      snapshot.data!,
                      cacheWidth: width,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.medium,
                    );
                  },
                ),
              ),
            ),
          ],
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
    final region = note?.region;
    final activeSplit =
        split &&
        _splitWidePages &&
        !_usesSpreads &&
        _layout != ReaderLayout.continuous;
    if (activeSplit && !_sourcePageWidthKnown) return const SizedBox.shrink();
    if (!_sourceHighlightVisible ||
        note == null ||
        region == null ||
        note.documentId != widget.document.id ||
        !_annotationMatchesPage(note, page)) {
      return const SizedBox.shrink();
    }
    final regions = activeSplit ? _displayRegions([region]) : [region];
    if (regions.isEmpty) return const SizedBox.shrink();
    final visible = regions.first;
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (!_sourceHighlightStarted &&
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
                    key: const ValueKey('source-region-highlight'),
                    label: '笔记来源选区',
                    child: DecoratedBox(
                      key: _sourceRegionKey,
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
    setState(() {
      _page = closestPage;
    });
    _pageCache.focus([closestPage], backwards: backwards);
    _reportPage(closestPage);
  }

  Widget _pageStrip(
    List<int> pages,
    List<Uint8List> bytes,
    Map<int, List<NormalizedRect>> pageRegions,
  ) => Row(
    mainAxisSize: MainAxisSize.min,
    textDirection: _direction == ComicReadingDirection.leftToRight
        ? TextDirection.ltr
        : TextDirection.rtl,
    children: [
      for (var index = 0; index < pages.length; index++)
        Flexible(
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              _pageVisual(bytes[index], pages.length, pages[index]),
              Positioned.fill(
                child: AnnotationCanvas(
                  enabled: _annotationMode && !_volumeBusy,
                  regions: _displayRegions(
                    pageRegions[pages[index]] ?? const [],
                  ),
                  onRegionCreated: (region) =>
                      _capture(pages[index], _regionOnSourcePage(region)),
                ),
              ),
              _sourceHighlight(pages[index], split: true),
            ],
          ),
        ),
    ],
  );

  List<NormalizedRect> _displayRegions(List<NormalizedRect> regions) {
    if (!_splitWidePages || !_currentPageIsWide) return regions;
    final start = _splitSourceStart;
    final end = start + .5;
    return [
      for (final region in regions)
        if (region.left < end && region.right > start)
          NormalizedRect(
            ((region.left > start ? region.left : start) - start) * 2,
            region.top,
            ((region.right < end ? region.right : end) - start) * 2,
            region.bottom,
          ),
    ];
  }

  NormalizedRect _regionOnSourcePage(NormalizedRect region) {
    if (!_splitWidePages || !_currentPageIsWide) return region;
    final start = _splitSourceStart;
    return NormalizedRect(
      start + region.left / 2,
      region.top,
      start + region.right / 2,
      region.bottom,
    );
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

  void _onPageWidthDetected(int page, bool isWide) {
    if (!mounted || page != _page || _layout == ReaderLayout.continuous) return;
    final source = widget.sourceAnnotation;
    final sourcePage = source != null && _annotationMatchesPage(source, page);
    final firstSourceDetection = sourcePage && !_sourcePageWidthKnown;
    if (_currentPageIsWide == isWide && !firstSourceDetection) return;
    setState(() {
      _currentPageIsWide = isWide;
      if (sourcePage) _sourcePageWidthKnown = true;
      if (!isWide) _splitHalf = 0;
      if (source case final source?
          when isWide &&
              firstSourceDetection &&
              source.region != null &&
              _pendingAnchor == null &&
              _heldAnchor == null) {
        _splitHalf = _halfFor((source.region!.left + source.region!.right) / 2);
      }
    });
  }

  Widget _pageVisual(Uint8List bytes, int pageCount, int pageIndex) {
    final cacheWidth = _cacheWidth(context) ~/ pageCount;
    if (_splitWidePages &&
        !_usesSpreads &&
        pageCount == 1 &&
        _layout != ReaderLayout.continuous) {
      return _SplitWidePageImage(
        imageKey: _pagedImages.putIfAbsent(pageIndex, GlobalKey.new),
        bytes: bytes,
        cacheWidth: cacheWidth,
        fit: _fit.boxFit,
        direction: _direction,
        swapHalves: _swapSplitHalves,
        half: _splitHalf,
        onWideChanged: (isWide) => _onPageWidthDetected(pageIndex, isWide),
        onPaintReady: _scheduleRestore,
      );
    }
    return Image.memory(
      bytes,
      key: _pagedImages.putIfAbsent(pageIndex, GlobalKey.new),
      fit: _fit.boxFit,
      excludeFromSemantics: true,
      cacheWidth: cacheWidth,
      filterQuality: FilterQuality.medium,
      frameBuilder: _onImageFrame,
    );
  }

  Widget _onImageFrame(BuildContext _, Widget child, int? frame, bool __) {
    if (frame != null) _scheduleRestore();
    return child;
  }

  Widget _continuousPages(Map<int, List<NormalizedRect>> pageRegions) {
    final physics = _zoomScale > 1.01
        ? const NeverScrollableScrollPhysics()
        : null;
    if (!_sourceCentered && _continuousOrigin == 0) {
      return ListView.builder(
        key: const ValueKey(0),
        controller: _continuousController,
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
    Map<int, List<NormalizedRect>> pageRegions,
  ) => FutureBuilder<Uint8List>(
    future: _bytesForPage(index),
    builder: (context, snapshot) {
      if (!snapshot.hasData)
        return SizedBox(
          height: 240,
          child: Center(
            child: snapshot.hasError
                ? Text(_pageError(snapshot.error))
                : const CircularProgressIndicator(),
          ),
        );
      final page = _continuousPage(index, snapshot.data!, pageRegions);
      if (!_hasVolumeEnd || index != widget.document.pageCount - 1) return page;
      return Column(
        children: [page, if (_continuousLastImageReady) _volumeEnd()],
      );
    },
  );

  Widget _continuousPage(
    int page,
    Uint8List bytes,
    Map<int, List<NormalizedRect>> pageRegions,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Stack(
          children: [
            Image.memory(
              bytes,
              key: _continuousImages.putIfAbsent(page, GlobalKey.new),
              fit: BoxFit.fitWidth,
              excludeFromSemantics: true,
              width: double.infinity,
              cacheWidth: _cacheWidth(context),
              filterQuality: FilterQuality.medium,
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
                return _onImageFrame(context, child, frame, synchronous);
              },
            ),
            Positioned.fill(
              child: AnnotationCanvas(
                enabled: _annotationMode && !_volumeBusy,
                regions: pageRegions[page] ?? const [],
                onRegionCreated: (region) => _capture(page, region),
              ),
            ),
            _sourceHighlight(page),
          ],
        ),
      ),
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
        SourceErrorKind.notFound => '该文件已不可用，书库数据已保留。',
        _ => '来源不可用，请检查来源账户后重试。',
      };
    }
    if (error is AccountException) return '来源账户异常，请检查来源账户。';
    return '无法读取此页，图片或漫画文件可能已损坏。';
  }

  static int _cacheWidth(BuildContext context) =>
      readerPageDecodeWidth(MediaQuery.sizeOf(context).width);
}

enum ReaderFit {
  page,
  height,
  width;

  BoxFit get boxFit => switch (this) {
    ReaderFit.page => BoxFit.contain,
    ReaderFit.height => BoxFit.fitHeight,
    ReaderFit.width => BoxFit.fitWidth,
  };
}

enum ReaderLayout { horizontal, vertical, continuous }

enum ComicReadingDirection { leftToRight, rightToLeft }

typedef _ReaderAnchor = ({int page, PageId id, Offset point});

class _ReaderImageGeometry {
  const _ReaderImageGeometry(this.box, this.source, this.destination);

  final RenderBox box;
  final Rect source;
  final Rect destination;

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

  Offset pointAt(Offset global) {
    final local = box.globalToLocal(global);
    return Offset(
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
  }

  Offset globalAt(Offset point) => box.localToGlobal(
    Offset(
      destination.left +
          destination.width *
              ((point.dx - source.left) / source.width).clamp(0.0, 1.0),
      destination.top +
          destination.height *
              ((point.dy - source.top) / source.height).clamp(0.0, 1.0),
    ),
  );
}

class _SplitWidePageImage extends StatefulWidget {
  const _SplitWidePageImage({
    required this.imageKey,
    required this.bytes,
    required this.cacheWidth,
    required this.fit,
    required this.direction,
    required this.half,
    required this.swapHalves,
    required this.onWideChanged,
    required this.onPaintReady,
  });

  final GlobalKey imageKey;
  final Uint8List bytes;
  final int cacheWidth;
  final BoxFit fit;
  final ComicReadingDirection direction;
  final int half;
  final bool swapHalves;
  final ValueChanged<bool> onWideChanged;
  final VoidCallback onPaintReady;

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
        if (mounted) widget.onWideChanged(image.width > image.height);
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
    if (oldWidget.bytes != widget.bytes ||
        oldWidget.cacheWidth != widget.cacheWidth) {
      _listen();
    }
  }

  void _listen() {
    final provider = ResizeImage(
      MemoryImage(widget.bytes),
      width: widget.cacheWidth,
    );
    final stream = provider.resolve(const ImageConfiguration());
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
        return const Center(child: Icon(Icons.broken_image_outlined));
      }
      return const Center(child: CircularProgressIndicator());
    }
    widget.onPaintReady();
    if (image.width <= image.height) {
      return RawImage(key: widget.imageKey, image: image, fit: widget.fit);
    }
    return FittedBox(
      fit: widget.fit,
      child: SizedBox(
        width: image.width / 2,
        height: image.height.toDouble(),
        child: CustomPaint(
          key: widget.imageKey,
          painter: _SplitHalfPainter(
            image: image,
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
  const _SplitHalfPainter({required this.image, required this.half});

  final ui.Image image;
  final int half;

  @override
  void paint(Canvas canvas, Size size) {
    final source = Rect.fromLTWH(
      half * image.width / 2,
      0,
      image.width / 2,
      image.height.toDouble(),
    );
    canvas.drawImageRect(image, source, Offset.zero & size, Paint());
  }

  @override
  bool shouldRepaint(_SplitHalfPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.half != half;
}

class _PageScrubber extends StatefulWidget {
  const _PageScrubber({
    required this.loadPreview,
    required this.page,
    required this.pageCount,
    required this.onChanged,
    required this.onChangeEnd,
    required this.pageLabel,
    required this.direction,
    required this.onPrevious,
    required this.onNext,
  });

  final Future<Uint8List> Function(int) loadPreview;
  final String pageLabel;
  final ComicReadingDirection direction;
  final VoidCallback? onPrevious, onNext;
  final int page;
  final int pageCount;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;

  @override
  State<_PageScrubber> createState() => _PageScrubberState();
}

class _PageScrubberState extends State<_PageScrubber> {
  final _portal = OverlayPortalController();
  final _anchor = GlobalKey();
  final _slider = GlobalKey();
  Timer? _debounce;
  int? _previewPage;
  Uint8List? _previewBytes;
  bool _previewFailed = false;
  bool _loading = false;
  bool _dragging = false;

  void _preview(double? value) {
    final page = value?.round().clamp(0, widget.pageCount - 1);
    if (_previewPage == page) return;
    _debounce?.cancel();
    setState(() {
      _previewPage = page;
      _previewBytes = null;
      _previewFailed = false;
    });
    if (page == null) {
      _portal.hide();
      return;
    }
    _portal.show();
    _debounce = Timer(const Duration(milliseconds: 100), _loadPreview);
  }

  Future<void> _loadPreview() async {
    final page = _previewPage;
    if (_loading || page == null || !mounted) return;
    _loading = true;
    try {
      final bytes = await widget.loadPreview(page);
      if (mounted && _previewPage == page)
        setState(() => _previewBytes = bytes);
    } catch (_) {
      if (mounted && _previewPage == page)
        setState(() => _previewFailed = true);
    } finally {
      _loading = false;
      if (mounted && _previewPage != null && _previewPage != page) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 100), _loadPreview);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Widget _previewOverlay(BuildContext context) {
    final box = _anchor.currentContext!.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero);
    final width = MediaQuery.sizeOf(context).width;
    final fraction = widget.pageCount > 1
        ? (_previewPage ?? 0) / (widget.pageCount - 1)
        : 0.0;
    final left = (origin.dx + 48 + fraction * (box.size.width - 160) - 70)
        .clamp(8.0, (width - 148).clamp(8.0, double.infinity));
    return Positioned(
      left: left,
      top: (origin.dy - 214).clamp(8.0, double.infinity),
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
                      child: _previewBytes != null
                          ? Image.memory(
                              _previewBytes!,
                              key: ValueKey(_previewPage),
                              cacheWidth: 280,
                              frameBuilder: (_, child, frame, sync) =>
                                  frame != null || sync
                                  ? child
                                  : const Center(
                                      child: SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    ),
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) =>
                                  const Icon(CupertinoIcons.photo),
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

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _previewOverlay,
    child: MouseRegion(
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
        _preview(
          ((local.dx - 24) / (box.size.width - 48).clamp(1, double.infinity))
                  .clamp(0, 1) *
              (widget.pageCount - 1),
        );
      },
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 16),
              child: CNGlass(
                key: _anchor,
                useNative: false,
                child: SizedBox(
                  height: 38,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '上一页',
                        onPressed: widget.onPrevious,
                        icon: Icon(
                          widget.direction == ComicReadingDirection.leftToRight
                              ? CupertinoIcons.chevron_left
                              : CupertinoIcons.chevron_right,
                        ),
                      ),
                      Expanded(
                        child: CNPreviewSlider(
                          key: _slider,
                          onPreview: _preview,
                          min: 0,
                          max: (widget.pageCount - 1).toDouble(),
                          divisions: widget.pageCount > 1
                              ? widget.pageCount - 1
                              : null,
                          value: widget.page.toDouble().clamp(
                            0,
                            (widget.pageCount - 1).toDouble(),
                          ),
                          label: '${widget.page + 1} / ${widget.pageCount}',
                          onChanged: (value) {
                            _dragging = true;
                            _preview(value);
                            widget.onChanged(value.round());
                          },
                          onChangeEnd: (value) {
                            _dragging = false;
                            _preview(null);
                            widget.onChangeEnd(value.round());
                          },
                        ),
                      ),
                      Text(
                        widget.pageLabel,
                        style: Theme.of(context).textTheme.labelMedium!
                            .copyWith(
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: CNPalette.of(context).textSecondary,
                            ),
                      ),
                      IconButton(
                        tooltip: '下一页',
                        onPressed: widget.onNext,
                        icon: Icon(
                          widget.direction == ComicReadingDirection.leftToRight
                              ? CupertinoIcons.chevron_right
                              : CupertinoIcons.chevron_left,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
