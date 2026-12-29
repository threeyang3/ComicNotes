import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart'
    show ReaderPhoneToolbar;
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:crypto/crypto.dart';

import 'epub_reader_state.dart';
import '../light_novel/light_novel_store.dart';
import '../light_novel/light_novel_note_editor.dart';
import '../light_novel/light_novel_notes_list.dart';
import '../translation/reading_study_dialog.dart';
import '../translation/translation_settings.dart';
import '../search/content_search_store.dart';
import '../search/content_search_target.dart';

part 'epub_reader_panels.dart';
part 'epub_reader_notes.dart';
part 'epub_reader_study.dart';

/// A text reading route. The document lease belongs to this screen until the
/// WebView is disposed and all resource reads have settled.
class EpubReaderScreen extends StatefulWidget {
  const EpubReaderScreen({
    super.key,
    required this.document,
    required this.title,
    this.stateStore,
    this.contentSearch,
    this.initialContentTarget,
    this.lightNovels,
    this.translationSettings,
    this.vocabulary,
    this.onOpenVocabulary,
    this.isCurrent,
    this.seriesId,
    this.publicationId,
    this.initialTextAnchor,
    this.initialSpineIndex = 0,
    this.initialProgressUpdatedAt,
    this.resumeSavedLocation = true,
    this.lookupOnly = false,
    this.onProgress,
    this.onReady,
    this.onContinueReading,
    this.onPaused,
    this.onPreviousVolume,
    this.onNextVolume,
    this.onChooseVolume,
    this.previousVolumeTitle,
    this.nextVolumeTitle,
    this.volumeLoadingLabel,
    this.onCancelVolume,
    this.onReturnHome,
    this.surfaceBuilder,
  });

  final ComicDocument document;
  final String title;
  final EpubReaderStateStore? stateStore;
  final ContentSearchStore? contentSearch;
  final ContentSearchHit? initialContentTarget;
  final LightNovelStore? lightNovels;
  final TranslationSettingsStore? translationSettings;
  final SqliteVocabularyStore? vocabulary;
  final Future<void> Function()? onOpenVocabulary;

  /// The host may replace the active volume while a study dialog is open.
  /// A modal above this reader does not itself make the document stale.
  final bool Function()? isCurrent;
  final SeriesId? seriesId;
  final PublicationId? publicationId;
  final LightNovelTextAnchor? initialTextAnchor;
  final int initialSpineIndex;
  final DateTime? initialProgressUpdatedAt;
  final bool resumeSavedLocation, lookupOnly;
  final ValueChanged<EpubReaderLocation>? onProgress;
  final VoidCallback? onReady, onContinueReading;
  final ValueChanged<bool>? onPaused;
  final VoidCallback? onPreviousVolume, onNextVolume, onChooseVolume;
  final String? previousVolumeTitle, nextVolumeTitle, volumeLoadingLabel;
  final VoidCallback? onCancelVolume, onReturnHome;

  /// Allows host-independent widget tests; production always uses WebKit.
  final Widget Function(NativeEpubView view)? surfaceBuilder;

  @override
  State<EpubReaderScreen> createState() => _EpubReaderScreenState();
}

enum _EpubPanel {
  contents('目录', CupertinoIcons.list_number, 'list.number'),
  bookmarks('书签', CupertinoIcons.bookmark, 'bookmark'),
  notes('文字笔记', CupertinoIcons.pencil_ellipsis_rectangle, 'note.text'),
  settings('文字与排版', CupertinoIcons.textformat_size, 'textformat.size');

  const _EpubPanel(this._label, this.icon, this.symbol);
  final String _label, symbol;
  final IconData icon;
  String get label => tr(_label);
}

class _EpubReaderScreenState extends State<EpubReaderScreen>
    with WidgetsBindingObserver {
  late final EpubPublication _publication = widget.document.epubPublication!;
  late final EpubReaderStateStore _store =
      widget.stateStore ?? EpubReaderStateStore();
  late EpubReaderSettings _settings = _store.settings;
  late EpubReaderSettings _appliedSettings = _settings;
  final _surfaceMountKey = GlobalKey();
  late NativeEpubController _controller = NativeEpubController();
  late Map<String, Object?> _initialLocation;
  late bool _lookupOnly = widget.lookupOnly;
  EpubReaderLocation? _location;
  int _locationRevision = 0;
  _EpubPanel? _panel;
  Timer? _positionTimer, _settingsTimer;
  final _reads = <Future<NativeEpubResource>>{};
  bool _ready = false, _closing = false, _leaving = false, _allowPop = false;
  bool _turning = false, _settingsDirty = false;
  bool _warnedPersistence = false;
  int _surfaceVersion = 0;
  String? _error;
  LightNovelTextAnchor? _selection;
  final _highlightedNotes = <String, String>{};
  bool _syncingHighlights = false, _highlightsDirty = false;
  bool _studyEnabled = false, _studyUiOpen = false;
  int _studyRevision = 0;

  void _refresh() => setState(() {});

  static String _href(String path) =>
      path.split('/').map(Uri.encodeComponent).join('/');

  String get _documentId => widget.document.id.value;
  String get _fingerprint => widget.document.fingerprint;
  bool get _busy => _closing || _leaving || widget.volumeLoadingLabel != null;
  bool get _pausedForUi => _panel != null || _error != null || _studyUiOpen;
  String get _bookTitle =>
      widget.title.trim().isEmpty ? _publication.title : widget.title;
  int get _spineIndex => (_location?.spineIndex ?? widget.initialSpineIndex)
      .clamp(0, _publication.spine.length - 1);
  String get _chapterTitle => _publication.spine[_spineIndex].title;

  Color get _pageColor => switch (_settings.theme) {
    'dark' => const Color(0xFF1D2025),
    'light' => Colors.white,
    _ => const Color(0xFFF8F3E8),
  };

  @override
  void initState() {
    super.initState();
    widget.lightNovels?.addListener(_novelNotesChanged);
    final target = widget.initialTextAnchor;
    final validTarget =
        target != null && target.matches(widget.document.id, _fingerprint);
    final updatedAt = widget.initialProgressUpdatedAt;
    final saved = widget.resumeSavedLocation && target == null
        ? _store.locationFor(
            _documentId,
            _fingerprint,
            catalogPosition: updatedAt == null
                ? null
                : (spineIndex: widget.initialSpineIndex, updatedAt: updatedAt),
          )
        : null;
    _location = saved;
    _initialLocation = validTarget
        ? {'href': target.href, if (target.cfi != null) 'cfi': target.cfi}
        : saved?.toJson() ??
              {
                'href': _href(_publication.spine[_spineIndex].path),
                'spineIndex': _spineIndex,
              };
    WidgetsBinding.instance.addObserver(this);
    if (target != null && !validTarget) {
      _error = tr('文字笔记与当前文件版本不一致，未跳到其他版本。');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && !_closing) {
      _flushPosition();
      unawaited(_capturePosition());
    }
  }

  Future<NativeEpubResource> _readResource(String path) async {
    if (_closing) throw StateError('EPUB reader is closed');
    final operation = widget.document.readEpubResource(path).then((resource) {
      if (_closing) throw StateError('EPUB reader is closed');
      final target = widget.initialContentTarget;
      if (target != null &&
          target.unitKey == path &&
          (target.documentId != _documentId ||
              target.fingerprint != _fingerprint ||
              sha256.convert(resource.bytes).toString() !=
                  target.contentDigest)) {
        try {
          widget.contentSearch?.forget(target.id);
        } catch (_) {}
        throw ContentSearchTargetUnavailable();
      }
      final index = widget.contentSearch;
      if (index?.enabled == true) {
        final item = _publication.spine
            .where((item) => item.path == path)
            .firstOrNull;
        if (item != null) {
          try {
            unawaited(
              index!.captureEpub(
                documentId: _documentId,
                fingerprint: _fingerprint,
                spineIndex: item.index,
                href: item.path,
                title: item.title,
                bytes: resource.bytes,
              ),
            );
          } catch (_) {
            // Search is a disposable observation of this already-read chapter.
            // Its storage must never prevent the native reader receiving bytes.
          }
        }
      }
      return NativeEpubResource(
        bytes: resource.bytes,
        mimeType: resource.mediaType,
      );
    });
    _reads.add(operation);
    try {
      return await operation;
    } finally {
      _reads.remove(operation);
    }
  }

  void _receiveLocation(Map<String, Object?> value) {
    if (!mounted || _closing) return;
    final location = EpubReaderLocation.tryFromJson(value);
    if (location == null || location.spineIndex >= _publication.spine.length) {
      return;
    }
    setState(() {
      _location = location;
      _locationRevision++;
    });
    _positionTimer?.cancel();
    _positionTimer = Timer(const Duration(milliseconds: 350), _flushPosition);
  }

  void _markReady() {
    if (!mounted || _closing || _ready) return;
    setState(() {
      _ready = true;
      _error = null;
    });
    widget.onReady?.call();
    widget.onPaused?.call(_pausedForUi);
    unawaited(_syncNoteHighlights());
  }

  void _showError(String error) {
    if (!mounted || _closing) return;
    setState(() => _error = error);
    widget.onPaused?.call(true);
  }

  void _warnStorage() {
    if (_warnedPersistence || !mounted || _closing) return;
    _warnedPersistence = true;
    cnShowNotice(
      context,
      CNNotice(title: tr('阅读位置或设置未能保存，请检查本机存储权限。'), kind: CNNoticeKind.warning),
      replaceCurrent: true,
    );
  }

  void _flushPosition() {
    _positionTimer?.cancel();
    final location = _location;
    if (location == null || !_ready || _lookupOnly) return;
    try {
      _store.saveLocation(_documentId, _fingerprint, location);
    } catch (_) {
      _warnStorage();
    }
    // Catalog progress and reading activity have independent storage. A failed
    // preferences write must not hide ongoing native WebKit interactions.
    try {
      widget.onProgress?.call(location);
    } catch (_) {
      _warnStorage();
    }
  }

  Future<void> _capturePosition() async {
    if (!_ready || _closing) return;
    final controller = _controller;
    final revision = _locationRevision;
    try {
      final value = await controller.location().timeout(
        const Duration(seconds: 2),
      );
      // A notification received while awaiting the native reply is newer.
      if (value != null &&
          mounted &&
          !_closing &&
          identical(controller, _controller) &&
          revision == _locationRevision) {
        _receiveLocation(value);
      }
    } catch (_) {
      // The latest delivered semantic position is still usable when WebKit is
      // suspended or its process exited. Do not prevent closing the reader.
    }
    _flushPosition();
  }

  void _changeSettings(EpubReaderSettings value) {
    setState(() {
      _settings = value;
      _settingsDirty = true;
    });
    _settingsTimer?.cancel();
    _settingsTimer = Timer(const Duration(milliseconds: 160), () {
      _persistSettings();
      if (mounted && !_closing) {
        setState(() => _appliedSettings = _settings);
      }
    });
  }

  void _persistSettings() {
    if (!_settingsDirty) return;
    try {
      _store.saveSettings(_settings);
      _settingsDirty = false;
    } catch (_) {
      _warnStorage();
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    try {
      await action();
    } catch (_) {
      if (mounted && !_closing) {
        cnShowNotice(
          context,
          CNNotice(title: tr('阅读操作未完成，请重试。'), kind: CNNoticeKind.error),
          replaceCurrent: true,
        );
      }
    }
  }

  Future<void> _turn(bool forward) async {
    if (!_ready || _turning || _busy) return;
    _turning = true;
    try {
      await _run(forward ? _controller.next : _controller.previous);
    } finally {
      _turning = false;
    }
  }

  void _togglePanel(_EpubPanel panel) {
    setState(() => _panel = _panel == panel ? null : panel);
    widget.onPaused?.call(_pausedForUi);
  }

  Future<void> _display(String target) async {
    await _run(() => _controller.display(target));
    if (!mounted || _closing) return;
    setState(() => _panel = null);
    widget.onPaused?.call(_pausedForUi);
  }

  Future<void> _addBookmark() async {
    await _capturePosition();
    if (!mounted || _closing || _location == null) return;
    try {
      _store.addBookmark(
        _documentId,
        _fingerprint,
        location: _location!,
        title: _chapterTitle,
      );
      setState(() => _panel = _EpubPanel.bookmarks);
      widget.onPaused?.call(true);
    } catch (_) {
      _warnStorage();
    }
  }

  Future<void> _retry() async {
    if (_busy) return;
    await _controller.dispose();
    if (!mounted || _closing) return;
    setState(() {
      _controller = NativeEpubController();
      _appliedSettings = _settings;
      _initialLocation = _location?.toJson() ?? _initialLocation;
      _surfaceVersion++;
      _studyRevision++;
      _ready = false;
      _error = null;
      _highlightedNotes.clear();
      _selection = null;
    });
    widget.onPaused?.call(_pausedForUi);
  }

  Future<void> _leave() async {
    if (_leaving || _closing) return;
    _leaving = true;
    await _capturePosition();
    _persistSettings();
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final onReturn = widget.onReturnHome;
      if (onReturn != null) {
        onReturn();
      } else {
        Navigator.of(context).pop();
      }
    });
  }

  void _handleEscape() {
    if (_panel != null) {
      _togglePanel(_panel!);
    } else {
      unawaited(_leave());
    }
  }

  Future<void> _switchVolume(VoidCallback? action) async {
    if (action == null || _busy) return;
    await _capturePosition();
    if (mounted && !_busy) action();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.lightNovels?.removeListener(_novelNotesChanged);
    _positionTimer?.cancel();
    _settingsTimer?.cancel();
    // Persist the last event, but never look up a Scaffold ancestor while this
    // element is being detached if the write fails.
    _closing = true;
    _flushPosition();
    _persistSettings();
    unawaited(_releaseDocument());
    super.dispose();
  }

  Future<void> _releaseDocument() async {
    final document = widget.document;
    try {
      try {
        // The controller drains its loader, whose active requests can still
        // be waiting for the archive's shared ZIP budget.
        document.stopPendingReads();
      } finally {
        try {
          await _controller.dispose();
        } catch (_) {
          // A terminated WebKit process must not hold the source lease forever.
        }
        await Future.wait([
          for (final read in _reads.toList())
            read.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        ]);
        await document.close();
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'comicnotes_epub_reader',
          context: ErrorDescription('while releasing an EPUB document'),
        ),
      );
    }
  }

  Widget _panelButton(_EpubPanel panel, {bool phone = false}) => CNIconToggle(
    symbol: panel.symbol,
    fallback: panel.icon,
    tooltip: panel.label,
    selected: _panel == panel,
    onPressed: _busy ? null : () => _togglePanel(panel),
    size: phone ? 22 : 19,
    compact: !phone && CNCompactWindowToolbar.usesCompactLayout(context),
  );

  Widget _phoneMenu() => CNPopupMenuButton<VoidCallback>(
    tooltip: tr('更多阅读操作'),
    icon: const CNSystemSymbol(
      'ellipsis',
      fallback: CupertinoIcons.ellipsis,
      size: 20,
    ),
    padding: EdgeInsets.zero,
    enabled: !_busy,
    onSelected: (action) {
      if (!_busy) action();
    },
    itemBuilder: (_) => [
      for (final panel in [
        _EpubPanel.bookmarks,
        if (_notesEnabled) _EpubPanel.notes,
      ])
        PopupMenuItem(
          value: () => _togglePanel(panel),
          child: Text(panel.label),
        ),
      if (widget.onChooseVolume != null ||
          widget.onPreviousVolume != null ||
          widget.onNextVolume != null)
        const PopupMenuDivider(height: 8),
      if (widget.onChooseVolume case final choose?)
        PopupMenuItem(
          value: () => _switchVolume(choose),
          child: Text(tr('选择卷册…')),
        ),
      if (widget.onPreviousVolume case final previous?)
        PopupMenuItem(
          value: () => _switchVolume(previous),
          child: Text(tr('上一卷')),
        ),
      if (widget.onNextVolume case final next?)
        PopupMenuItem(value: () => _switchVolume(next), child: Text(tr('下一卷'))),
    ],
  );

  PreferredSizeWidget _toolbar({required bool phone}) {
    if (phone) {
      final panel = _panel;
      final palette = CNPalette.of(context);
      return ReaderPhoneToolbar(
        height: (MediaQuery.textScalerOf(context).scale(20) + 8).clamp(
          52.0,
          double.infinity,
        ),
        backgroundColor: palette.surfaceElevated,
        glass: ModalRoute.isCurrentOf(context) != false,
        title: Text(
          panel?.label ?? _bookTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        onBack: _handleEscape,
        actions: panel != null
            ? const []
            : [
                _panelButton(_EpubPanel.contents, phone: true),
                _panelButton(_EpubPanel.settings, phone: true),
                _phoneMenu(),
              ],
      );
    }
    final compact = CNCompactWindowToolbar.usesCompactLayout(context);
    final palette = CNPalette.of(context);
    final style = compact ? CNCompactWindowToolbar.buttonStyle(context) : null;
    final actions = [
      _panelButton(_EpubPanel.contents),
      _panelButton(_EpubPanel.bookmarks),
      if (_notesEnabled) _panelButton(_EpubPanel.notes),
      Container(
        width: .5,
        height: 16,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        color: palette.separator.withValues(alpha: .7),
      ),
      _panelButton(_EpubPanel.settings),
      if (widget.onChooseVolume != null)
        IconButton(
          tooltip: tr('选择卷册'),
          style: style,
          onPressed: _busy ? null : () => _switchVolume(widget.onChooseVolume),
          icon: const CNSystemSymbol(
            'square.stack',
            fallback: CupertinoIcons.square_stack,
            size: 19,
          ),
        ),
    ];
    final title = Text(
      _bookTitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    );
    if (compact) {
      return CNCompactWindowToolbar(
        onBack: _leave,
        title: title,
        actions: actions,
      );
    }
    return AppBar(
      leading: BackButton(onPressed: _leave),
      title: title,
      centerTitle: true,
      toolbarHeight: 52,
      actions: [...actions, const SizedBox(width: 8)],
    );
  }

  Widget _surface({required bool visible}) {
    final native = NativeEpubView(
      key: ValueKey('epub-native-$_surfaceVersion'),
      controller: _controller,
      packagePath: _publication.packagePath,
      readResource: _readResource,
      settings: _appliedSettings.toJson(),
      initialLocation: _initialLocation,
      onLocation: _receiveLocation,
      onSelection: _receiveSelection,
      onError: _showError,
      onReady: _markReady,
      desktopVisible: visible && !_studyUiOpen && _error == null && !_busy,
      onEscapePressed: _handleEscape,
    );
    return ColoredBox(
      // Keep the platform view mounted when a split window changes layout.
      key: _surfaceMountKey,
      color: _pageColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.surfaceBuilder?.call(native) ?? native,
          if (!_ready && _error == null)
            ColoredBox(
              color: _pageColor,
              child: Center(
                child: Builder(
                  builder: (context) {
                    final loadingInk = _pageColor.computeLuminance() > 0.5
                        ? const Color(0xFF202024)
                        : const Color(0xFFF2F2F7);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(
                          strokeWidth: 2,
                          color: loadingInk,
                        ),
                        const SizedBox(height: 18),
                        Text(tr('正在排版…'), style: TextStyle(color: loadingInk)),
                      ],
                    );
                  },
                ),
              ),
            ),
          if (_error case final error?)
            ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(CupertinoIcons.book, size: 36),
                        const SizedBox(height: 16),
                        Text(tr('本章暂时无法显示')),
                        const SizedBox(height: 10),
                        Text(error, textAlign: TextAlign.center),
                        const SizedBox(height: 20),
                        FilledButton.tonal(
                          onPressed: _retry,
                          child: Text(tr('重试')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pageArrow({required bool pointsRight}) {
    final glyph = pointsRight
        ? CupertinoIcons.chevron_right
        : CupertinoIcons.chevron_left;
    return CNSystemSymbol(
      pointsRight ? 'chevron.right' : 'chevron.left',
      fallback: glyph,
      size: 20,
    );
  }

  Widget _footer({required bool phone}) {
    final palette = CNPalette.of(context);
    final chapters = _publication.spine.where((item) => item.linear).toList();
    final chapter = chapters.indexOf(_publication.spine[_spineIndex]);
    final position = chapter < 0
        ? tr('附属内容')
        : '${chapter + 1}/${chapters.length}';
    final semanticPosition = chapter < 0
        ? tr('附属内容')
        : trf('章节 {current} / {total}', {
            'current': chapter + 1,
            'total': chapters.length,
          });
    final location = _location;
    final page = location == null
        ? ''
        : ' · ${location.page}/${location.pageCount}';
    final semanticPage = location == null
        ? ''
        : trf(' · 本章 {page} / {pageCount}', {
            'page': location.page,
            'pageCount': location.pageCount,
          });
    final rightToLeft = _publication.rightToLeft;
    final style = phone
        ? IconButton.styleFrom(
            fixedSize: const Size.square(44),
            visualDensity: VisualDensity.standard,
            padding: EdgeInsets.zero,
            shape: const CircleBorder(),
          )
        : null;
    final previous = IconButton(
      tooltip: tr('上一页'),
      onPressed: !_ready || _busy || location?.atStart == true
          ? null
          : () => _turn(false),
      style: style,
      icon: _pageArrow(pointsRight: rightToLeft),
    );
    final next = location?.atEnd == true && widget.onNextVolume != null
        ? TextButton(
            onPressed: _busy ? null : () => _switchVolume(widget.onNextVolume),
            child: Text(tr('下一卷')),
          )
        : IconButton(
            tooltip: tr('下一页'),
            onPressed: !_ready || _busy || location?.atEnd == true
                ? null
                : () => _turn(true),
            style: style,
            icon: _pageArrow(pointsRight: !rightToLeft),
          );
    final controls = Row(
      children: [
        rightToLeft ? next : previous,
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _chapterTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 2),
              Semantics(
                label: '$semanticPosition$semanticPage',
                excludeSemantics: true,
                child: Text(
                  '$position$page',
                  maxLines: phone ? 1 : null,
                  overflow: phone ? TextOverflow.ellipsis : null,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: palette.textSecondary),
                ),
              ),
            ],
          ),
        ),
        rightToLeft ? previous : next,
      ],
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: phone ? 16 : 12,
          vertical: phone ? 4 : 7,
        ),
        child: phone
            ? CNGlassCapsule(
                enabled:
                    _panel == null && ModalRoute.isCurrentOf(context) != false,
                child: controls,
              )
            : controls,
      ),
    );
  }

  Widget _readingBody({required bool phone}) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    return Column(
      children: [
        if ((_notesEnabled || _studyActive) && _selection != null)
          _selectionActions(),
        if (_lookupOnly)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Center(
              child: CNSurfaceCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                borderRadius: CNRadius.pill,
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    Text(
                      tr('正在查阅，未更新阅读进度'),
                      style: CNTypography.bodySecondary.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size(0, touch ? 44 : 28),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        setState(() => _lookupOnly = false);
                        widget.onContinueReading?.call();
                        _flushPosition();
                      },
                      child: Text(tr('继续阅读')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (widget.volumeLoadingLabel case final label?)
          ListTile(
            dense: true,
            leading: const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            title: Text(label),
            trailing: TextButton(
              onPressed: widget.onCancelVolume,
              child: Text(tr('取消')),
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, bounds) {
              if (phone) return _surface(visible: _panel == null);
              final narrow = bounds.maxWidth < 740;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    // Keep the native view alive while a narrow reader
                    // shows a panel, avoiding a second chapter download.
                    child: IndexedStack(
                      index: narrow && _panel != null ? 1 : 0,
                      sizing: StackFit.expand,
                      children: [
                        _surface(visible: !narrow || _panel == null),
                        if (narrow && _panel != null) _sidePanel(),
                      ],
                    ),
                  ),
                  if (!narrow && _panel != null) ...[
                    VerticalDivider(
                      width: 1,
                      thickness: .5,
                      color: palette.separator.withValues(alpha: .65),
                    ),
                    SizedBox(
                      width: 300,
                      child: ColoredBox(
                        color: palette.sidebar.withValues(alpha: .42),
                        child: _sidePanel(),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        if (!phone)
          Divider(
            height: 1,
            thickness: .5,
            color: palette.separator.withValues(alpha: .6),
          ),
        _footer(phone: phone),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = ReaderPhoneToolbar.usesCompactLayout(context);
    final reader = _readingBody(phone: phone);
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (phone) {
          _handleEscape();
        } else {
          unawaited(_leave());
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _turn(!_publication.rightToLeft),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _turn(_publication.rightToLeft),
          const SingleActivator(LogicalKeyboardKey.space): () => _turn(true),
          const SingleActivator(LogicalKeyboardKey.pageDown): () => _turn(true),
          const SingleActivator(LogicalKeyboardKey.pageUp): () => _turn(false),
          const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: _toolbar(phone: phone),
            body: phone
                ? SafeArea(
                    top: false,
                    bottom: false,
                    child: IndexedStack(
                      index: _panel == null ? 0 : 1,
                      sizing: StackFit.expand,
                      children: [
                        reader,
                        if (_panel != null)
                          SafeArea(
                            top: false,
                            child: _sidePanel(showHeading: false),
                          ),
                      ],
                    ),
                  )
                : reader,
          ),
        ),
      ),
    );
  }
}
