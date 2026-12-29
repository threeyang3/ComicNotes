import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import '../reader/reader_volume_preparation.dart';
import '../settings/app_preferences.dart';
import '../settings/app_shortcuts.dart';
import 'web_comic_document.dart';
import 'web_comic_download.dart';
import 'web_comic_download_dialog.dart';
import 'web_comic_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class WebReaderChapter<T extends Object> {
  WebReaderChapter({
    required this.document,
    required this.title,
    required this.label,
    this.previous,
    this.next,
    this.previousTitle,
    this.nextTitle,
    this.chapters,
    this.chapterUrl,
    this.onOpened,
    this.openCompleteChapter,
    this.release,
  });
  final WebComicDocument document;
  final String title, label;
  final T? previous, next;
  final String? previousTitle, nextTitle;
  final ({
    int count,
    int selected,
    T Function(int) at,
    String Function(int) title,
  })?
  chapters;
  final Uri? chapterUrl;
  final VoidCallback? onOpened;
  final OpenDownloadChapter? openCompleteChapter;
  VoidCallback? release;

  void _close() {
    try {
      document.close();
    } finally {
      release?.call();
    }
  }
}

class _WebReaderObserver with WidgetsBindingObserver {
  _WebReaderObserver(this.discard);
  final VoidCallback discard;

  @override
  void didHaveMemoryPressure() => discard();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      discard();
    }
  }
}

typedef _WarmChapter<T extends Object> = ({
  WebReaderChapter<T> chapter,
  Map<int, Uint8List> pages,
});

// One owner at a time: the tail of the current chapter, then either the
// foreground transition or discard(). A late website result still gets closed.
class _ChapterWarmup<T extends Object> {
  _ChapterWarmup(
    this.target,
    this.earliestPage,
    Future<_WarmChapter<T>> Function(CancellationToken, Future<void>) start,
  ) {
    ready = start(operation.token, foreground.future);
    ready.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {
        failed = true;
      },
    );
  }

  final T target;
  final int earliestPage;
  final operation = CancellationController();
  final foreground = Completer<void>();
  late final Future<_WarmChapter<T>> ready;
  bool failed = false;

  void discard() {
    operation.cancel();
    ready.then((result) => result.chapter._close()).ignore();
  }
}

Future<void> openWebComicReader<T extends Object>(
  BuildContext context, {
  required WebReaderChapter<T> first,
  required Future<WebReaderChapter<T>> Function(T, CancellationToken) load,
  required String source,
  required WebComicStore store,
  required ReaderPreferencesStore preferences,
  required AppPreferences appPreferences,
  required ReaderFullscreenSession fullscreen,
}) async {
  var current = first;
  PreparedVolumeDocument? display;
  WebReadingPosition position(WebReaderChapter<T> c) => store.position(
    source,
    c.document.comic,
    c.document.episode,
    c.document.fingerprint,
  );
  var initial = position(first);
  WebReadingPosition? savedPosition;
  CancellationController? pending;
  _ChapterWarmup<T>? warmup;
  ({int page, Duration at})? lastFrame;
  var previousTurnWasQuick = false;
  String? loading;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? retry;
  String seriesFor(WebReaderChapter<T> c) => 'web:$source:${c.document.comic}';
  ReaderPreferences settings(BuildContext context, WebReaderChapter<T> c) =>
      preferences.forSeries(
        seriesFor(c),
        automatic: ReaderPreferencesStore.automaticComicLayout(
          MediaQuery.sizeOf(context),
          phone: preferences.defaultSplitWide,
          manga: c.document.rightToLeft,
        ),
      );
  void discardWarmup() {
    warmup?.discard();
    warmup = null;
  }

  // A website or script can ignore cancellation until its response arrives.
  // Release the controls immediately, but keep ownership of any late result.
  Future<WebReaderChapter<T>> loadOwned(
    T target,
    CancellationToken token,
  ) async {
    token.throwIfCancelled();
    final pending = load(target, token);
    try {
      return await token.wait(pending);
    } catch (_) {
      if (token.isCancelled) {
        pending.then((chapter) => chapter._close()).ignore();
      }
      rethrow;
    }
  }

  Future<Map<int, Uint8List>> firstScreen(
    BuildContext location,
    WebReaderChapter<T> chapter,
    int page,
    CancellationToken token, {
    Map<int, Uint8List> available = const {},
    Future<void>? foreground,
  }) => prepareVolumeFirstScreen(
    chapter.document,
    page: page.clamp(0, chapter.document.pageCount - 1),
    preferences: settings(location, chapter),
    viewport: MediaQuery.sizeOf(location),
    devicePixelRatio: MediaQuery.devicePixelRatioOf(location),
    pageRotations: preferences.rotationsForDocument(chapter.document.id.value),
    cancellation: token,
    availablePages: available,
    foreground: foreground,
  );

  void onChapterFrame(
    BuildContext location,
    T next,
    int page,
    int? fromPage,
    Duration frameLatency,
    int maxStep,
  ) {
    final now = WidgetsBinding.instance.currentSystemFrameTimeStamp;
    final last = lastFrame;
    final quick =
        last != null &&
        fromPage == last.page &&
        page > last.page &&
        page - last.page <= maxStep &&
        now - last.at - frameLatency <= const Duration(seconds: 1);
    // Two consecutive forward turns distinguish skimming from a jump or a
    // single tap after opening. Only the timing changes, never the page budget.
    final lead = quick && previousTurnWasQuick ? 12 : 4;
    previousTurnWasQuick = quick;
    lastFrame = (page: page, at: now);
    if (warmup != null ||
        pending != null ||
        current.document.pageCount - page > lead ||
        ModalRoute.of(location)?.isCurrent != true) {
      return;
    }
    final tailStart = current.document.pageCount - 4;
    final earliestPage = (page < tailStart ? page : tailStart) - 2;
    warmup = _ChapterWarmup(next, earliestPage, (token, foreground) async {
      final chapter = await loadOwned(next, token);
      try {
        token.throwIfCancelled();
        if (!location.mounted) throw StateError('Reader closed');
        final pages = await firstScreen(
          location,
          chapter,
          0,
          token,
          foreground: foreground,
        );
        return (chapter: chapter, pages: pages);
      } catch (_) {
        chapter._close();
        rethrow;
      }
    });
  }

  Future<void> change(
    BuildContext location,
    StateSetter refresh,
    T target,
    String? name, {
    bool fromStart = false,
  }) async {
    if (pending != null || ModalRoute.of(location)?.isCurrent != true) return;
    if (retry != null) {
      // A download notice may still be ahead of this retry. close() on a
      // queued controller would dismiss the wrong message (assert in debug).
      // The messenger belongs only to this reader route.
      ScaffoldMessenger.of(location).clearSnackBars();
      retry = null;
    }
    final warm = warmup;
    final reuse = warm != null && warm.target == target && !warm.failed;
    if (reuse) {
      warmup = null;
      warm.foreground.complete();
    } else {
      discardWarmup();
    }
    final operation = pending = reuse
        ? warm.operation
        : CancellationController();
    refresh(() => loading = trf('正在打开 {name}…', {'name': name ?? tr('章节')}));
    WebReaderChapter<T>? candidate;
    try {
      final prepared = reuse ? await warm.ready : null;
      candidate = prepared?.chapter ?? await loadOwned(target, operation.token);
      operation.token.throwIfCancelled();
      if (!location.mounted || ModalRoute.of(location)?.isCurrent != true) {
        return;
      }
      final WebReadingPosition start = fromStart
          ? (page: 0, half: null)
          : position(candidate);
      final doc = candidate.document;
      // Use the current window and layout, even if they changed while reading.
      final bytes = await firstScreen(
        location,
        candidate,
        start.page,
        operation.token,
        available: prepared?.pages ?? const {},
      );
      operation.token.throwIfCancelled();
      if (!location.mounted || ModalRoute.of(location)?.isCurrent != true) {
        return;
      }
      final previous = display!;
      final release = current.release;
      current = candidate;
      candidate = null;
      display = PreparedVolumeDocument(doc, bytes);
      initial = start;
      savedPosition = null;
      lastFrame = null;
      previousTurnWasQuick = false;
      // The old viewport owns its subscriptions until Flutter swaps the keyed reader.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(
          Future<void>.sync(previous.close).whenComplete(() => release?.call()),
        );
      });
    } catch (e) {
      if (!operation.token.isCancelled &&
          location.mounted &&
          ModalRoute.of(location)?.isCurrent == true) {
        final origin = current;
        final notice = ScaffoldMessenger.of(location).showSnackBar(
          SnackBar(
            content: CNNotice(
              kind: CNNoticeKind.warning,
              title: tr('未能打开章节，可以重试。'),
            ),
            action: SnackBarAction(
              label: tr('重试'),
              onPressed: () {
                retry = null;
                if (location.mounted && identical(origin, current)) {
                  unawaited(
                    change(
                      location,
                      refresh,
                      target,
                      name,
                      fromStart: fromStart,
                    ),
                  );
                }
              },
            ),
          ),
        );
        retry = notice;
        unawaited(
          notice.closed.then((_) {
            if (identical(retry, notice)) retry = null;
          }),
        );
      }
    } finally {
      candidate?._close();
      pending = null;
      if (location.mounted) refresh(() => loading = null);
    }
  }

  Widget buildReader(BuildContext _) => StatefulBuilder(
    builder: (context, update) {
      final chapter = current;
      final document = chapter.document;
      final series = seriesFor(chapter);
      ReaderPreferences layout() => settings(context, chapter);
      final viewPreferences = layout();
      final title = chapter.title, label = chapter.label;
      final chapters = chapter.chapters,
          previous = chapter.previous,
          next = chapter.next;
      final openCompleteChapter = chapter.openCompleteChapter;
      final prepared = display!;
      return ComicReaderScreen(
        key: ObjectKey(document),
        document: prepared,
        takeInitialPages: prepared.takeInitialPages,
        volumeLoadingLabel: loading,
        onCancelVolume: pending?.cancel,
        title: title,
        subtitle: label,
        conserveNetwork: true,
        onDownloadChapter: store.importDownload == null
            ? null
            : () => showWebDownload(
                context,
                series: title,
                title: label.isEmpty ? title : label,
                chapters: [
                  WebDownloadChapter(
                    document.episode,
                    label.isEmpty ? title : label,
                  ),
                ],
                open: openCompleteChapter ?? (_, _) async => document,
                importFile: store.importDownload!,
                closeDocuments: openCompleteChapter != null,
              ),
        fullscreenSession: fullscreen,
        initialPage: initial.page,
        initialSplitHalfFromLeft: initial.half,
        onChooseVolume: chapters == null
            ? () => Navigator.pop(context)
            : chapters.count < 2
            ? null
            : () async {
                final index = await showDialog<int>(
                  context: context,
                  builder: (_) => WebChapterChoices(
                    label: tr('选择章节'),
                    count: chapters.count,
                    selected: chapters.selected,
                    title: chapters.title,
                  ),
                );
                if (index != null &&
                    index != chapters.selected &&
                    context.mounted &&
                    ModalRoute.of(context)?.isCurrent == true) {
                  await change(
                    context,
                    update,
                    chapters.at(index),
                    chapters.title(index),
                  );
                }
              },
        onPreviousVolume: previous == null
            ? null
            : () => change(context, update, previous, chapter.previousTitle),
        previousVolumeTitle: chapter.previousTitle,
        onNextVolume: next == null
            ? null
            : () => change(
                context,
                update,
                next,
                chapter.nextTitle,
                fromStart: true,
              ),
        nextVolumeTitle: chapter.nextTitle,
        showVolumeEnd: true,
        continueOnEndTurn: true,
        onReturnFromVolumeEnd: () => Navigator.pop(context),
        showOpeningIndicator: identical(chapter, first),
        onCancelOpening: prepared.stopPendingReads,
        preferences: viewPreferences,
        pageRotations: preferences.rotationsForDocument(document.id.value),
        onPageRotationChanged: (page, rotation) => update(
          () => preferences.savePageRotation(document.id.value, page, rotation),
        ),
        gutterMarks: preferences.gutterMarksForDocument(document.id.value),
        onGutterMarkChanged: (spread, bounds) => update(
          () => preferences.saveGutterMark(document.id.value, spread, bounds),
        ),
        onPreferencesChanged: (value) =>
            update(() => preferences.save(series, value)),
        onSetDefaults: (value) => update(() => preferences.setDefaults(value)),
        onResetPreferences: () {
          update(() => preferences.reset(series));
          return layout();
        },
        keyboardShortcuts: AppShortcut.readerBindings(appPreferences.shortcuts),
        controlsAutoHideSeconds: appPreferences.readerControlsAutoHideSeconds,
        onPageFrameReady: next == null
            ? null
            : (frame) {
                if (identical(current, chapter)) {
                  onChapterFrame(
                    context,
                    next,
                    frame.page,
                    frame.fromPage,
                    frame.elapsed,
                    viewPreferences.doublePage &&
                            viewPreferences.layout != 'continuous'
                        ? 2
                        : 1,
                  );
                }
              },
        onReadingPositionChanged: (page, _, half) {
          final position = (page: page, half: half);
          if (!identical(current, chapter) || savedPosition == position) return;
          if (warmup case final active? when page < active.earliestPage) {
            discardWarmup();
          }
          final opened = savedPosition == null;
          store.remember(
            source,
            document.comic,
            document.episode,
            title,
            label,
            document.fingerprint,
            page,
            half: half,
            chapterUrl: chapter.chapterUrl,
          );
          savedPosition = position;
          if (opened) chapter.onOpened?.call();
        },
      );
    },
  );
  final route = MaterialPageRoute<void>(
    builder: (context) => ScaffoldMessenger(child: buildReader(context)),
  );
  final lifecycle = _WebReaderObserver(discardWarmup);
  WidgetsBinding.instance.addObserver(lifecycle);
  try {
    // Start the saved spread while the reader route is being constructed.
    // The viewport consumes these same reads, including an in-flight error.
    display = PreparedVolumeDocument.warming(
      first.document,
      page: initial.page.clamp(0, first.document.pageCount - 1),
      preferences: settings(context, first),
    );
    final closed = Navigator.of(context).push(route);
    fullscreen.beginReading();
    await closed;
    discardWarmup();
    pending?.cancel();
    await route.completed;
  } finally {
    WidgetsBinding.instance.removeObserver(lifecycle);
    discardWarmup();
    pending?.cancel();
    if (display case final prepared?) {
      await prepared.close();
    } else {
      first.document.close();
    }
    current.release?.call();
  }
}
