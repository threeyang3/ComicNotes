import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicPresentationAccess;
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import '../settings/app_shortcuts.dart';
import 'web_comic_document.dart';
import 'web_comic_download.dart';
import 'web_comic_download_dialog.dart';
import 'web_comic_store.dart';
import 'web_source_catalog.dart';

Future<T?> openWebComicReader<T extends Object>(
  BuildContext context, {
  required WebComicDocument document,
  required String source,
  required String title,
  required String label,
  required WebComicStore store,
  required ReaderPreferencesStore preferences,
  required AppPreferences appPreferences,
  T? previous,
  T? next,
  String? previousTitle,
  String? nextTitle,
  required ReaderFullscreenSession fullscreen,
  ({int count, int selected, T Function(int) at, String Function(int) title})?
  chapters,
  Uri? chapterUrl,
  VoidCallback? onOpened,
  OpenDownloadChapter? openCompleteChapter,
  bool keepWebsiteLayout = false,
}) async {
  final series = 'web:$source:${document.comic}';
  final initial = store.position(
    source,
    document.comic,
    document.episode,
    document.fingerprint,
  );
  final automatic = ReaderPreferencesStore.automaticComicLayout(
    MediaQuery.sizeOf(context),
    phone: preferences.defaultSplitWide,
    manga:
        document.prefersRightToLeft ||
        BuiltInWebSource.forId(source)?.rightToLeft == true ||
        RegExp(r'[ぁ-ゖァ-ヺ]').hasMatch(title),
  );
  ReaderPreferences layout() =>
      preferences.forSeries(series, automatic: automatic);
  WebReadingPosition? savedPosition;
  Widget buildReader(BuildContext _) => StatefulBuilder(
    builder: (context, update) => ComicReaderScreen(
      document: document,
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
                  label: '选择章节',
                  count: chapters.count,
                  selected: chapters.selected,
                  title: chapters.title,
                ),
              );
              if (index != null &&
                  index != chapters.selected &&
                  context.mounted &&
                  ModalRoute.of(context)?.isCurrent == true) {
                Navigator.pop(context, chapters.at(index));
              }
            },
      onPreviousVolume: previous == null
          ? null
          : () => Navigator.pop(context, previous),
      previousVolumeTitle: previousTitle,
      onNextVolume: next == null ? null : () => Navigator.pop(context, next),
      nextVolumeTitle: nextTitle,
      showVolumeEnd: true,
      onReturnFromVolumeEnd: () => Navigator.pop(context),
      showOpeningIndicator: true,
      onCancelOpening: document.close,
      preferences: layout(),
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
      onReadingPositionChanged: (page, _, half) {
        final position = (page: page, half: half);
        if (savedPosition == position) return;
        store.remember(
          source,
          document.comic,
          document.episode,
          title,
          label,
          document.fingerprint,
          page,
          half: half,
          chapterUrl: chapterUrl,
        );
        savedPosition = position;
        onOpened?.call();
        onOpened = null;
      },
    ),
  );
  // Incremental websites need a laid-out viewport until the last URL is known.
  final PageRoute<T> route = keepWebsiteLayout
      ? PageRouteBuilder<T>(
          opaque: false,
          pageBuilder: (context, _, _) => buildReader(context),
          transitionDuration: const Duration(milliseconds: 150),
          reverseTransitionDuration: const Duration(milliseconds: 150),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        )
      : MaterialPageRoute<T>(builder: buildReader);
  try {
    final target = await Navigator.push(context, route);
    await route.completed;
    return target;
  } finally {
    document.close();
  }
}
