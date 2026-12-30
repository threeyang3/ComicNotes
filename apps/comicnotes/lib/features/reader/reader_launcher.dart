import '../notes/note_attachments.dart';

import '../translation/translation_dialog.dart';
import '../translation/translation_session.dart';
import '../translation/translation_settings.dart';
import '../translation/translation_settings_scope.dart';
import '../translation/vocabulary_dialog.dart';
import '../translation/vocabulary_source.dart';
import '../editorial/editorial_dialog.dart';
import '../editorial/editorial_entry.dart';
import '../editorial/editorial_session.dart';

import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';

import '../notes/note_export_service.dart';
import '../notes/note_capture_prompt.dart';
import '../notes/note_sources.dart';
import '../notes/note_workspace_sources.dart';
import '../privacy/privacy_space_controller.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';

import '../notes/note_editor.dart';

import 'package:flutter/material.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:path/path.dart' as p;

import '../accounts/cloud_accounts.dart' show quarkExperimentEnabled;
import '../catalogs/online_catalog_service.dart';
import '../documents/local_document_factory.dart';
import '../documents/quark_reader_preview.dart';
import '../../platform/ipad_original_files.dart';
import '../sources/source_errors.dart';
import 'reader_mark_chapter.dart';
import 'reader_preferences_store.dart';
import 'epub_reader_screen.dart';
import '../light_novel/light_novel_store.dart';
import '../light_novel/light_novel_volumes.dart';
import '../light_novel/light_novel_edition_editor.dart';
import 'reader_volume_picker.dart';
import 'reader_volume_sequence.dart';
import 'reader_volume_preparation.dart';
import '../notes/note_previews.dart' show notePageIndex, readNoteSourceImage;
import '../library/library_file_locations.dart';
import '../library/edition_tags.dart' show editionLabelsForEntry;
import '../library/publication_section.dart';
import '../reading_stats/reading_activity_scope.dart';
import '../reading_stats/reading_statistics_store.dart';
import '../settings/app_preferences.dart';
import '../settings/app_shortcuts.dart';
import '../search/content_search_store.dart';
import '../search/content_search_target.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class ReaderLauncher {
  const ReaderLauncher({
    required this.catalog,
    required this.annotationStore,
    required this.openDocument,
    this.openVolumeDocument,
    this.openMobiByPage,
    this.preferences,
    this.appPreferences,
    this.attachments,
    this.readingStatistics,
    this.lightNovels,
    this.contentSearch,
    this.privacy,
    this.editorialSuggestionsForSeries,
    this.iPhone = false,
  }) : _isTemporary = false;

  ReaderLauncher._temporary({
    required LibraryEntry entry,
    required this.openDocument,
    required this.preferences,
    required this.appPreferences,
    required this.iPhone,
  }) : catalog = MemoryLibraryCatalog([entry]),
       annotationStore = MemoryAnnotationStore(),
       openVolumeDocument = null,
       openMobiByPage = null,
       attachments = null,
       readingStatistics = null,
       lightNovels = null,
       contentSearch = null,
       privacy = null,
       editorialSuggestionsForSeries = null,
       _isTemporary = true;

  final bool _isTemporary;
  final bool iPhone;
  final ReaderPreferencesStore? preferences;
  final AppPreferencesStore? appPreferences;
  final NoteAttachments? attachments;
  final ReadingStatisticsStore? readingStatistics;
  final LightNovelStore? lightNovels;
  final ContentSearchStore? contentSearch;
  final PrivacySpaceController? privacy;
  final List<MetadataSuggestion> Function(SeriesId)?
  editorialSuggestionsForSeries;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final Future<ComicDocument> Function(DocumentId, CancellationToken)?
  openVolumeDocument;
  final Future<ComicDocument> Function(
    DocumentId, {
    CancellationToken? cancellation,
  })?
  openMobiByPage;

  bool _usesNovelEditions(LibraryEntry entry) =>
      lightNovels?.enabled == true &&
      entry.document.format == DocumentFormat.epub &&
      (entry.document.isReflowableEpub ||
          lightNovels!.isLightNovelSeries(entry.series.id));

  String _volumeTitle(LibraryEntry entry) => _usesNovelEditions(entry)
      ? '${readerVolumeTitle(entry, includeEdition: false)} · ${lightNovelEditionLabel(lightNovels!.editionFor(entry.document.id))}'
      : readerVolumeTitle(entry);

  LibraryEntry? _preferredVolume(
    ReaderVolumeTarget target,
    LibraryEntry current, {
    DocumentId? remembered,
  }) {
    if (_usesNovelEditions(current)) {
      return preferredLightNovelVolume(
        lightNovels!,
        target,
        current,
        remembered: remembered,
      );
    }
    final settings = appPreferences?.value;
    final seriesId = current.series.id.value;
    final media = PublicationSection.artbook.includes(current) ? '画集' : null;
    return target.preferred(
      current,
      remembered: remembered,
      selectedEdition: settings?.readingEditionFor((
        seriesId: seriesId,
        media: media,
      )),
    );
  }

  /// Open a saved text selection as a separate lookup route. Back returns to
  /// the caller's exact reading position and any existing draft stays mounted.
  Future<void> openVocabularySource(
    BuildContext context,
    VocabularyEntry vocabulary,
  ) async {
    if (!context.mounted) return;
    try {
      final target = resolveVocabularyTextSource(catalog, vocabulary);
      await open(
        context,
        target.entry.document.id,
        targetTextAnchor: target.anchor,
        lookupOnly: true,
      );
    } on VocabularySourceUnavailable catch (error) {
      if (context.mounted) _message(context, error.message);
    }
  }

  /// Reads a local file with transient reader state for the life of the route.
  /// The caller can release its file access when the returned future completes.
  Future<void> openTemporaryLocal(
    BuildContext context,
    String path, {
    Future<RandomAccessDataSource> Function()? openSource,
    bool Function()? isCurrent,
    ValueChanged<bool>? onLoading,
    CancellationController? openingCancellation,
    VoidCallback? onReaderShown,
    ValueChanged<Future<bool> Function()>? onSourceCloseAvailable,
  }) async {
    final format = LocalDocumentFactory.formatForPath(path);
    final id = DocumentId(generateUuidV4());
    final seriesId = SeriesId(id.value);
    final filename = p.basename(path);
    final title = p.basenameWithoutExtension(path);
    final entry = LibraryEntry(
      series: Series(id: seriesId, title: title),
      publication: Publication(
        id: PublicationId(id.value),
        seriesId: seriesId,
        title: title,
      ),
      document: Document(
        id: id,
        format: format,
        title: title,
        originalFilename: filename,
        pageCount: 0,
      ),
      originLocations: [path],
    );
    await openTemporary(
      context,
      entry,
      load: () async {
        try {
          final source =
              await (openSource?.call() ?? LocalFileDataSource.open(path));
          return await const LocalDocumentFactory().inspect(
            id: id,
            format: format,
            source: source,
          );
        } on FileSystemException {
          throw ReaderSourceUnavailable(tr('无法读取所选漫画，请检查文件位置和访问权限。'));
        }
      },
      isCurrent: isCurrent,
      onLoading: onLoading,
      openingCancellation: openingCancellation,
      onReaderShown: onReaderShown,
      onSourceCloseAvailable: onSourceCloseAvailable,
    );
  }

  Future<void> openTemporary(
    BuildContext context,
    LibraryEntry entry, {
    required Future<ComicDocument> Function() load,
    bool Function()? isCurrent,
    ValueChanged<bool>? onLoading,
    CancellationController? openingCancellation,
    VoidCallback? onReaderShown,
    ValueChanged<Future<bool> Function()>? onSourceCloseAvailable,
  }) async {
    LeasedDocument? opened;
    try {
      await ReaderLauncher._temporary(
        entry: entry,
        preferences: preferences,
        appPreferences: appPreferences,
        iPhone: iPhone,
        openDocument: (_) async {
          final document = await load();
          return opened = document is LeasedDocument
              ? document
              : LeasedDocument(document, () {});
        },
      ).open(
        context,
        entry.document.id,
        isCurrent: isCurrent,
        onLoading: onLoading,
        openingCancellation: openingCancellation,
        onReaderShown: onReaderShown,
        onSourceCloseAvailable: onSourceCloseAvailable,
      );
    } finally {
      // The widget also closes its document. The lease makes close idempotent
      // and lets the caller wait for pending reads before releasing file access.
      if (opened case final document?) await _closeDocument(document);
    }
  }

  Future<void> open(
    BuildContext context,
    DocumentId id, {
    bool Function()? isCurrent,
    ValueChanged<bool>? onLoading,
    CancellationController? openingCancellation,
    Annotation? targetAnnotation,
    PageId? targetPageId,
    int? targetPageIndex,
    LightNovelTextAnchor? targetTextAnchor,
    ContentSearchHit? targetContent,
    bool lookupOnly = false,
    bool fromStart = false,
    Future<void> Function(LibraryEntry)? onUnavailableFile,
    // Null keeps the existing error UI. True retries the same document once.
    Future<bool?> Function(BuildContext, LibraryEntry, Object)? onOpenFailure,
    ValueChanged<Future<bool> Function()>? onSourceCloseAvailable,
    VoidCallback? onReaderShown,
    VoidCallback? onSourceLocationChanged,
    VoidCallback? onReturnHome,
  }) async {
    if (targetContent != null) {
      if (targetAnnotation != null ||
          targetPageId != null ||
          targetPageIndex != null ||
          targetTextAnchor != null ||
          fromStart) {
        throw ArgumentError('Content lookup must keep one original target');
      }
      lookupOnly = true;
      if (targetContent.kind == ContentSearchKind.ocr) {
        targetPageId = PageId(targetContent.pageId!);
      } else {
        targetPageIndex = targetContent.pageIndex;
      }
    }
    assert(!fromStart || (targetAnnotation == null && targetPageId == null));
    assert(
      targetPageIndex == null ||
          (!fromStart && targetAnnotation == null && targetPageId == null),
    );
    final entry = _entry(id);
    bool active() =>
        context.mounted &&
        !(openingCancellation?.token.isCancelled ?? false) &&
        (isCurrent?.call() ?? true) &&
        (entry == null || privacy?.canOpen(entry.series.id) != false);
    if (entry == null) {
      if (active() && targetTextAnchor != null) {
        _message(context, tr('原书已不在当前资料库中，收藏的文字和笔记仍然保留。'));
      } else if (active() &&
          (targetPageId != null || targetAnnotation != null)) {
        _message(context, tr('这则摘录对应的漫画不在当前资料库中。已保存的摘录仍可在 Eagle 查看。'));
      } else if (active() && targetPageIndex != null) {
        _message(context, tr('这章所属的卷册已不在当前书库。'));
      } else if (active() && fromStart) {
        _message(context, tr('当前漫笺资料库中找不到链接指定的单本文件。'));
      }
      return;
    }
    _ReaderVolume? volume;
    final fullscreen = ReaderFullscreenSession();
    CancellationController? pending;
    var switching = false;
    String? loadingLabel;
    final remembered = <PublicationId, DocumentId>{};
    final failed = <PublicationId>{};
    var loading = false;
    void beginLoading() {
      loading = true;
      onLoading?.call(true);
    }

    void finishLoading() {
      if (!loading) return;
      loading = false;
      onLoading?.call(false);
    }

    bool onReader(BuildContext readerContext) =>
        readerContext.mounted &&
        active() &&
        ModalRoute.of(readerContext)?.isCurrent == true;

    Future<_ReaderVolume?> prepareWithRecovery(
      BuildContext location,
      LibraryEntry entry,
      Future<_ReaderVolume> Function(LibraryEntry) prepare, {
      required bool Function() isActive,
      VoidCallback? beforeRecovery,
      VoidCallback? beforeRetry,
    }) async {
      try {
        return await prepare(entry);
      } catch (error) {
        if (error is ContentSearchTargetUnavailable) rethrow;
        final latest = _entry(entry.document.id);
        if (latest == null ||
            onOpenFailure == null ||
            !isActive() ||
            !location.mounted) {
          rethrow;
        }
        beforeRecovery?.call();
        final recovered = await onOpenFailure(location, latest, error);
        if (recovered == null) rethrow;
        final refreshed = recovered && isActive()
            ? _entry(entry.document.id)
            : null;
        if (refreshed == null) return null;
        beforeRetry?.call();
        return prepare(refreshed);
      }
    }

    Future<void> switchVolume(
      BuildContext readerContext,
      StateSetter refresh, {
      required _ReaderVolume current,
      ReaderVolumeTarget? target,
      LibraryEntry? automaticTarget,
      ({LibraryEntry entry, Annotation annotation})? annotationTarget,
      List<ReaderVolumeTarget> volumes = const [],
      String? pickerTitle,
    }) async {
      if (switching ||
          !identical(volume, current) ||
          !onReader(readerContext)) {
        return;
      }
      switching = true;
      _ReaderVolume? prepared;
      var committed = false;
      try {
        final PublicationId publication;
        LibraryEntry? candidate;
        var explicitlySelected = false;
        if (annotationTarget != null) {
          candidate = annotationTarget.entry;
          publication = candidate.publication.id;
        } else if (automaticTarget != null) {
          candidate = automaticTarget;
          publication = target!.publication.id;
        } else {
          final selection = target == null
              ? await (_usesNovelEditions(current.entry)
                    ? showLightNovelVolumePicker(
                        readerContext,
                        lightNovels!,
                        volumes,
                        current.entry,
                      )
                    : showReaderVolumePicker(
                        readerContext,
                        volumes,
                        current.entry,
                      ))
              : null;
          final selectedTarget = target ?? selection?.target;
          if (selectedTarget == null ||
              !readerContext.mounted ||
              !onReader(readerContext)) {
            return;
          }
          publication = selectedTarget.publication.id;
          candidate = selection?.entry;
          if (candidate == null &&
              !(failed.contains(publication) &&
                  selectedTarget.candidates.length > 1)) {
            candidate = _preferredVolume(
              selectedTarget,
              current.entry,
              remembered: remembered[publication],
            );
          }
          explicitlySelected = selection != null || candidate == null;
          candidate ??= await _chooseVersion(
            readerContext,
            selectedTarget,
            pickerTitle ?? tr('选择下一卷版本'),
            current: current.entry,
          );
        }
        if (candidate == null ||
            !readerContext.mounted ||
            !onReader(readerContext)) {
          return;
        }
        final latest = _entry(candidate.document.id);
        if (latest == null) {
          _message(readerContext, tr('该文件已不在当前书库，可重新选择卷册。'));
          return;
        }
        if (latest.document.id == current.entry.document.id) return;
        final start = switch ((
          latest.isRead,
          annotationTarget,
          automaticTarget,
        )) {
          (true, null, null) => await _restartChoice(
            readerContext,
            _volumeTitle(latest),
          ),
          (true, null, _) => true,
          _ => false,
        };
        if (start == null ||
            !readerContext.mounted ||
            !onReader(readerContext)) {
          return;
        }
        final editor = current.editorKey.currentState;
        if (editor != null) {
          if (editor.isSaving) return;
          final choice = await _draftChoice(readerContext);
          if (choice == null ||
              !readerContext.mounted ||
              !onReader(readerContext)) {
            return;
          }
          if (choice == _SwitchDraft.save && !await editor.save()) return;
          if (!readerContext.mounted || !onReader(readerContext)) return;
        }
        final operation = pending = CancellationController();
        final title = _volumeTitle(latest);
        final viewport = MediaQuery.sizeOf(readerContext);
        final devicePixelRatio = MediaQuery.devicePixelRatioOf(readerContext);
        refresh(() => loadingLabel = trf('正在打开 {title}…', {'title': title}));
        try {
          prepared = await prepareWithRecovery(
            readerContext,
            latest,
            (entry) => _prepareVolume(
              entry,
              active: () =>
                  onReader(readerContext) && !operation.token.isCancelled,
              recordProgress: current.recordProgress,
              targetAnnotation: annotationTarget?.annotation,
              allowAliasedAnnotation: annotationTarget != null,
              restart: start,
              cancellation: operation.token,
              viewport: viewport,
              devicePixelRatio: devicePixelRatio,
            ),
            isActive: () =>
                onReader(readerContext) && !operation.token.isCancelled,
            beforeRecovery: () => refresh(() => loadingLabel = null),
            beforeRetry: () => refresh(
              () => loadingLabel = trf('正在打开 {title}…', {'title': title}),
            ),
          );
        } catch (error) {
          if (readerContext.mounted &&
              onReader(readerContext) &&
              !operation.token.isCancelled) {
            if (annotationTarget == null) failed.add(publication);
            _message(readerContext, _readerMessage(error));
          }
          return;
        }
        if (prepared == null ||
            operation.token.isCancelled ||
            !readerContext.mounted ||
            !onReader(readerContext)) {
          return;
        }
        if (explicitlySelected) remembered[publication] = latest.document.id;
        failed.remove(publication);
        refresh(() {
          volume = prepared;
          committed = true;
          loadingLabel = null;
          pending = null;
        });
        onSourceLocationChanged?.call();
        if (automaticTarget != null && readerContext.mounted) {
          cnShowNotice(
            readerContext,
            CNNotice(
              title: trf('已进入 {title}', {'title': title}),
              kind: CNNoticeKind.success,
            ),
            fallbackDuration: const Duration(seconds: 2),
          );
        }
      } finally {
        if (!committed) await prepared?.closeIfUnhanded();
        switching = false;
        pending = null;
        if (readerContext.mounted &&
            loadingLabel != null &&
            ModalRoute.of(readerContext)?.isActive == true) {
          refresh(() => loadingLabel = null);
        }
      }
    }

    Future<ReaderAnnotationDestination?> navigateToAnnotation(
      BuildContext readerContext,
      StateSetter refresh,
      _ReaderVolume current,
      Annotation selection,
    ) async {
      bool activeVolume() =>
          identical(volume, current) && onReader(readerContext);
      if (!activeVolume() || switching) return null;
      Annotation? currentAnnotation() => annotationStore
          .query(AnnotationQuery(annotationIds: [selection.id], limit: 1))
          .firstOrNull;
      final annotation = currentAnnotation();
      if (annotation == null ||
          annotation.documentId != selection.documentId ||
          annotation.pageId != selection.pageId) {
        _message(readerContext, tr('这则笔记或书签已更改，请重新打开阅读导航。'));
        return null;
      }
      final entry =
          _entry(annotation.documentId) ??
          switch (catalog.resolveDocumentAlias(annotation.documentId)) {
            final alias? => _entry(alias),
            null => null,
          };
      if (entry == null || entry.series.id != current.entry.series.id) {
        _message(readerContext, tr('这则笔记或书签对应的卷册已不在当前系列。'));
        return null;
      }
      if (entry.document.id != current.entry.document.id) {
        await switchVolume(
          readerContext,
          refresh,
          current: current,
          annotationTarget: (entry: entry, annotation: annotation),
        );
        return null;
      }
      try {
        final page = await _annotationPage(
          annotation,
          current.document,
          entry.document,
          alias: annotation.documentId != entry.document.id,
          requireVerifiedLegacy: true,
          checkActive: () {
            if (!activeVolume() || switching) {
              throw ReaderSourceUnavailable(tr('当前卷册已变更，请重新打开阅读导航。'));
            }
          },
        );
        if (!readerContext.mounted || !activeVolume() || switching) return null;
        final latest = currentAnnotation();
        final localPage = current.document.pageAt(page);
        if (latest == null ||
            latest.documentId != annotation.documentId ||
            (latest.pageId != annotation.pageId &&
                latest.pageId != localPage.id) ||
            latest.kind != annotation.kind ||
            latest.source?.fingerprint != annotation.source?.fingerprint ||
            latest.region != annotation.region ||
            latest.spread != annotation.spread ||
            latest.point != annotation.point) {
          _message(readerContext, tr('这则笔记或书签已更改，请重新打开阅读导航。'));
          return null;
        }
        return (
          page: page,
          annotation: _highlightLocalAnnotation(
            latest,
            current.document,
            entry.document.id,
            page,
          ),
        );
      } catch (error) {
        if (readerContext.mounted && activeVolume() && !switching) {
          _message(readerContext, _readerMessage(error));
        }
        return null;
      }
    }

    ReaderVolumeSequence sequenceFor(LibraryEntry current) =>
        ReaderVolumeSequence(
          _seriesEntries(current.series.id).where(
            (entry) =>
                !_usesNovelEditions(current) ||
                entry.document.format == DocumentFormat.epub,
          ),
          current,
        );

    try {
      beginLoading();
      final viewport = MediaQuery.sizeOf(context);
      final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
      volume = await prepareWithRecovery(
        context,
        entry,
        (entry) => _prepareVolume(
          entry,
          active: active,
          recordProgress:
              !_isTemporary &&
              !lookupOnly &&
              !fromStart &&
              targetTextAnchor == null,
          targetAnnotation: targetAnnotation,
          targetPageId: targetPageId,
          targetPageIndex: targetPageIndex,
          targetTextAnchor: targetTextAnchor,
          targetContent: targetContent,
          restart: fromStart,
          viewport: viewport,
          devicePixelRatio: devicePixelRatio,
          cancellation: openingCancellation?.token,
          preflight: false,
        ),
        isActive: active,
        beforeRecovery: finishLoading,
        beforeRetry: beginLoading,
      );
      if (volume == null || !context.mounted || !active()) return;
      final initialVolume = volume;
      final navigator = Navigator.of(context);
      final route = MaterialPageRoute<void>(
        builder: (_) => StatefulBuilder(
          builder: (readerContext, refresh) {
            final current = volume!;
            final sequence = sequenceFor(current.entry);
            final previous = sequence.previous;
            final next = sequence.hasAmbiguousNextOrder ? null : sequence.next;
            final canChoose =
                sequence.volumes.length > 1 ||
                sequence.volumes.single.candidates.length > 1;
            String label(ReaderVolumeTarget target) {
              final candidate = _preferredVolume(
                target,
                current.entry,
                remembered: remembered[target.publication.id],
              );
              if (candidate != null &&
                  !failed.contains(target.publication.id)) {
                return _volumeTitle(candidate);
              }
              if (target.candidates.length == 1) {
                return _volumeTitle(target.candidates.single);
              }
              return trf('{title} · 选择版本', {'title': target.title});
            }

            bool continueAutomatically() {
              if (switching ||
                  !identical(volume, current) ||
                  !onReader(readerContext)) {
                return true;
              }
              final activeEntry = _entry(current.entry.document.id);
              if (activeEntry == null) return false;
              final sequence = sequenceFor(activeEntry);
              final next = sequence.next;
              final candidate = sequence.automaticLocalNext(activeEntry);
              if (next == null ||
                  candidate == null ||
                  failed.contains(next.publication.id)) {
                return false;
              }
              unawaited(
                switchVolume(
                  readerContext,
                  refresh,
                  current: current,
                  target: next,
                  automaticTarget: candidate,
                ),
              );
              return true;
            }

            current.handedToReader = true;
            return _readerScreen(
              readerContext,
              current,
              showOpeningIndicator: identical(current, initialVolume),
              onCancelOpening: openingCancellation?.cancel,
              isCurrentVolume: () =>
                  identical(volume, current) &&
                  !switching &&
                  onReader(readerContext),
              isActiveVolume: () =>
                  identical(volume, current) &&
                  !switching &&
                  readerContext.mounted &&
                  active() &&
                  ModalRoute.of(readerContext)?.isActive == true,
              fullscreenSession: fullscreen,
              navigatorAnnotations: () => _seriesAnnotations(current, sequence),
              onRevealAnnotation: (annotation) => navigateToAnnotation(
                readerContext,
                refresh,
                current,
                annotation,
              ),
              previousTitle: previous == null ? null : label(previous),
              nextTitle: next == null ? null : label(next),
              nextWarning: switch (next?.gap) {
                (first: final first, last: final last) when first == last =>
                  trf('当前未登记第 {first} 卷', {'first': first}),
                (first: final first, last: final last) => trf(
                  '当前未登记第 {first}–{last} 卷',
                  {'first': first, 'last': last},
                ),
                null when sequence.hasAmbiguousNextOrder => tr(
                  '无法确定下一卷的卷序，请选择卷册。',
                ),
                null => null,
              },
              onAutomaticEndTurn:
                  current.preview == null && current.remoteOpenClock == null
                  ? continueAutomatically
                  : null,
              onPrevious: previous == null
                  ? null
                  : () => unawaited(
                      switchVolume(
                        readerContext,
                        refresh,
                        current: current,
                        target: previous,
                        pickerTitle: tr('选择上一卷版本'),
                      ),
                    ),
              onNext: next == null
                  ? null
                  : () => unawaited(
                      switchVolume(
                        readerContext,
                        refresh,
                        current: current,
                        target: next,
                      ),
                    ),
              onChoose: canChoose
                  ? () => unawaited(
                      switchVolume(
                        readerContext,
                        refresh,
                        current: current,
                        volumes: sequence.volumes,
                      ),
                    )
                  : null,
              loadingLabel: loadingLabel,
              onReturnHome: onReturnHome == null
                  ? null
                  : () {
                      if (!onReader(readerContext)) return;
                      navigator.pop();
                      onReturnHome();
                    },
              onSourceLocationChanged: onSourceLocationChanged,
              onCancel: pending == null || pending!.token.isCancelled
                  ? null
                  : () {
                      pending?.cancel();
                      refresh(() => loadingLabel = tr('正在取消换卷…'));
                    },
            );
          },
        ),
      );
      onSourceCloseAvailable?.call(() async {
        bool canLeave() => route.isCurrent && active() && !switching;
        bool blocked() {
          if (context.mounted) {
            _message(context, tr('请先完成当前操作，再打开漫笺链接。'));
          }
          return false;
        }

        if (!context.mounted || !route.isActive) return false;
        if (!canLeave()) return blocked();
        final editor = volume!.editorKey.currentState;
        if (editor == null) {
          // A quick capture can be saving before the editor appears.
          if (route.popDisposition != RoutePopDisposition.pop) return blocked();
        } else {
          if (editor.isSaving) return blocked();
          final choice = await _draftChoice(context, externalLink: true);
          if (choice == null || !canLeave()) return false;
          if (choice == _SwitchDraft.save && !await editor.save()) return false;
          if (!canLeave()) return false;
        }
        navigator.pop();
        return true;
      });
      finishLoading();
      final closed = navigator.push<void>(route);
      fullscreen.beginReading();
      onReaderShown?.call();
      await closed;
      if (_isTemporary) await route.completed;
    } catch (error) {
      finishLoading();
      if (context.mounted && active()) {
        final latest = _entry(id);
        if (latest != null &&
            onUnavailableFile != null &&
            (hasUnavailableLibraryFile(latest) ||
                error is SourceException &&
                    error.cause is IPadOriginalFileException ||
                error is ComicDocumentFingerprintMismatch &&
                    IPadOriginalFiles.isReference(
                      latest.replica?.location ?? '',
                    ))) {
          await onUnavailableFile(latest);
          return;
        }
        final message = _readerMessage(error);
        _message(
          context,
          fromStart
              ? trf('无法查阅链接指定的单本。{message}', {'message': message})
              : message,
        );
      }
    } finally {
      await fullscreen.close();
      pending?.cancel();
      finishLoading();
      await volume?.closeIfUnhanded();
      await preferences?.flushBestEffort();
    }
  }

  LibraryEntry? _entry(DocumentId id) {
    final entry = catalog.browseDocument(id);
    return entry != null && privacy?.canOpen(entry.series.id) != false
        ? entry
        : null;
  }

  List<LibraryEntry> _seriesEntries(SeriesId seriesId) {
    final library = catalog;
    return library is SqliteLibraryCatalog
        ? library.summariesForSeries(seriesId)
        : library.browseEntries;
  }

  List<ReaderNavigatorAnnotation> _seriesAnnotations(
    _ReaderVolume current,
    ReaderVolumeSequence sequence,
  ) {
    final documents = <DocumentId, Set<DocumentId>>{
      for (final volume in sequence.volumes)
        for (final entry in volume.candidates)
          entry.document.id: {entry.document.id},
    };
    for (final note in annotationStore.sourceRepresentatives()) {
      if (documents.containsKey(note.documentId)) continue;
      final alias = catalog.resolveDocumentAlias(note.documentId);
      documents[alias]?.add(note.documentId);
    }
    return [
      for (final volume in sequence.volumes)
        for (final entry in volume.candidates)
          ..._volumeAnnotations(current, entry, documents[entry.document.id]!),
    ];
  }

  List<ReaderNavigatorAnnotation> _volumeAnnotations(
    _ReaderVolume current,
    LibraryEntry entry,
    Set<DocumentId> sourceIds,
  ) {
    final notes = [
      for (final id in sourceIds) ...annotationStore.forDocument(id),
    ];
    if (notes.isEmpty) return [];
    final pages = entry.document.id == current.document.id
        ? current.document.documentPages
        : catalog.pagesForDocument(entry.document.id);
    final pageById = {for (final page in pages) page.id: page.pageIndex};
    final title = readerVolumeTitle(entry);
    return [
      for (final note in notes)
        ReaderNavigatorAnnotation(
          annotation: note,
          pageIndex: pageById[note.pageId] ?? note.pageIndex,
          volumeLabel: title,
          localDocumentId: entry.document.id,
          localPageIds:
              note.documentId == entry.document.id &&
                  pageById.containsKey(note.pageId)
              ? null
              : _navigatorVerifiedPages(note, current, entry),
        ),
    ]..sort((a, b) {
      final pageOrder = (a.pageIndex ?? entry.document.pageCount).compareTo(
        b.pageIndex ?? entry.document.pageCount,
      );
      return pageOrder == 0
          ? b.annotation.updatedAt.compareTo(a.annotation.updatedAt)
          : pageOrder;
    });
  }

  Set<PageId> _navigatorVerifiedPages(
    Annotation note,
    _ReaderVolume current,
    LibraryEntry entry,
  ) {
    if (current.document.id != entry.document.id) return const {};
    final index = verifiedNotePageByIndex(
      note,
      current.document,
      entry.document,
      note.source?.fingerprint,
    );
    if (index == null) return const {};
    final document = current.document;
    return {
      document.pageAt(index).id,
      if (note.spread case final spread?)
        for (final side in [spread.left, spread.right])
          if (side.pageIndex < document.pageCount)
            document.pageAt(side.pageIndex).id,
    };
  }

  static final _kana = RegExp(r'[ぁ-ゖァ-ヺ]');

  ReaderPreferences _preferencesFor(
    LibraryEntry entry,
    ComicDocument document,
    Size viewport,
  ) {
    final info = document.embeddedComicInfo;
    final language = (info?.originalLanguageIso ?? info?.languageIso)
        ?.toLowerCase()
        .split(RegExp('[-_]'))
        .first;
    final manga =
        document.prefersRightToLeft ||
        info?.isManga == true ||
        language == 'ja' ||
        language == 'jpn' ||
        editionLabelsForEntry(entry).contains('日版') || // l10n-ignore
        _kana.hasMatch(entry.series.originalTitle ?? '') ||
        _kana.hasMatch(entry.series.title);
    final automatic = ReaderPreferencesStore.automaticComicLayout(
      viewport,
      phone: iPhone,
      manga: manga,
    );
    return preferences?.forSeries(
          entry.series.id.value,
          automatic: automatic,
          documentId: entry.document.id.value,
          folder: preferences?.folderForEntry(entry),
        ) ??
        automatic;
  }

  Future<_ReaderVolume> _prepareVolume(
    LibraryEntry entry, {
    required bool Function() active,
    required bool recordProgress,
    required Size viewport,
    required double devicePixelRatio,
    Annotation? targetAnnotation,
    PageId? targetPageId,
    int? targetPageIndex,
    LightNovelTextAnchor? targetTextAnchor,
    ContentSearchHit? targetContent,
    bool allowAliasedAnnotation = false,
    bool restart = false,
    CancellationToken? cancellation,
    bool preflight = true,
  }) async {
    final id = entry.document.id;
    final openClock = Stopwatch()..start();
    ComicDocument? document;
    void ensureActive() {
      cancellation?.throwIfCancelled();
      if (!active()) {
        throw const SourceException(
          kind: SourceErrorKind.cancelled,
          message: 'Reader is no longer active',
          retryable: false,
        );
      }
    }

    try {
      ensureActive();
      final alias =
          targetAnnotation != null &&
          targetAnnotation.documentId != id &&
          (!recordProgress || allowAliasedAnnotation) &&
          catalog.resolveDocumentAlias(targetAnnotation.documentId) == id;
      if (targetAnnotation != null &&
          ((!alias && targetAnnotation.documentId != id) ||
              (targetPageId != null &&
                  targetAnnotation.pageId != targetPageId))) {
        throw ReaderSourceUnavailable(tr('摘录的文档或页面标识不匹配，未打开其他页面。'));
      }
      final openMobi = openMobiByPage;
      if (openMobi != null &&
          entry.document.format == DocumentFormat.mobi &&
          recordProgress &&
          targetAnnotation == null &&
          targetPageId == null &&
          targetPageIndex == null) {
        document = await openMobi(id, cancellation: cancellation);
      } else {
        document = cancellation != null && openVolumeDocument != null
            ? await openVolumeDocument!(id, cancellation)
            : await openDocument(id);
      }
      final documentReadyMilliseconds = openClock.elapsedMilliseconds;
      final remoteOpenClock =
          document is LeasedDocument &&
              document.replicaKind == DocumentReplicaKind.remote
          ? openClock
          : null;
      ensureActive();
      if (document.id != id || document.pageCount == 0) {
        if (_isTemporary) {
          throw ReaderSourceUnavailable(tr('文件没有可阅读的页面。'));
        }
        throw ReaderSourceUnavailable(tr('打开的文件与书库记录不一致，或文件没有可阅读页面。'));
      }
      Uint8List? verifiedContentPage;
      if (targetContent != null) {
        try {
          verifiedContentPage = await verifyContentSearchTarget(
            document,
            targetContent,
            checkActive: ensureActive,
          );
        } on ContentSearchTargetUnavailable {
          try {
            contentSearch?.forget(targetContent.id);
          } catch (_) {
            // A cache write failure cannot make a stale target safe to open.
          }
          rethrow;
        }
      }
      final preview = _quarkReaderPreview(document);
      if (preview != null &&
          (targetAnnotation != null ||
              targetPageId != null ||
              targetPageIndex != null)) {
        throw ReaderSourceUnavailable(tr('请使用原件打开这则摘录或指定页面。'));
      }
      final stableIndex = preview == null
          ? document.documentPages.indexWhere(
              (p) => p.id == entry.progress?.pageId,
            )
          : -1;
      final int? targetIndex;
      if (targetAnnotation != null) {
        targetIndex = await _annotationPage(
          targetAnnotation,
          document,
          entry.document,
          alias: alias,
          checkActive: ensureActive,
          requireVerifiedLegacy: targetPageId != null || allowAliasedAnnotation,
        );
      } else if (targetPageId != null) {
        targetIndex = document.documentPages.indexWhere(
          (p) => p.id == targetPageId,
        );
        if (targetIndex == -1) {
          throw ReaderSourceUnavailable(tr('摘录对应的稳定页面已不可用，未跳到其他页。请检查原文件版本。'));
        }
      } else {
        targetIndex = targetPageIndex;
        if (targetIndex != null &&
            (targetIndex < 0 || targetIndex >= document.pageCount)) {
          throw ReaderSourceUnavailable(tr('目录中的页码已失效，请重新打开聚合目录。'));
        }
      }
      final publication = document.epubPublication;
      if (targetTextAnchor != null &&
          (targetTextAnchor.documentId != document.id ||
              targetTextAnchor.fingerprint != document.fingerprint ||
              publication == null)) {
        throw ReaderSourceUnavailable(tr('收藏文字的原文件版本已变化。摘录仍保留，未跳到其他版本。'));
      }
      final firstChapter = publication == null
          ? 0
          : publication.spine.indexWhere((item) => item.linear);
      final page = preview != null || restart
          ? firstChapter
          : (targetIndex ??
                    (stableIndex >= 0
                        ? stableIndex
                        : entry.progress?.pageIndex ?? firstChapter))
                .clamp(0, document.pageCount - 1)
                .toInt();
      final quarkClock = switch (document) {
        _ when preview != null && quarkExperimentEnabled => openClock,
        LeasedDocument(
          replicaKind: DocumentReplicaKind.remote,
          replicaLocator: final locator?,
        )
            when quarkExperimentEnabled &&
                (entry.document.format == DocumentFormat.cbz ||
                    entry.document.format == DocumentFormat.epub) &&
                QuarkLocator.fileId(locator) != null =>
          openClock,
        _ => null,
      };
      final readerPreferences = _preferencesFor(entry, document, viewport);
      final pageRotations =
          preferences?.rotationsForDocument(id.value) ??
          const <PageId, ReaderPageRotation>{};
      final standalonePages = pageRotations.isEmpty
          ? const <int>[]
          : ([
              for (final page in document.documentPages)
                if (pageRotations[page.id]?.isWide ?? false) page.pageIndex,
            ]..sort());
      if (verifiedContentPage != null) {
        document = PreparedVolumeDocument(document, {
          page: verifiedContentPage,
        });
      }
      final useScreens =
          publication == null &&
          document.screenSource != null &&
          (entry.document.format == DocumentFormat.cbz ||
              entry.document.format == DocumentFormat.epub) &&
          OnlineCatalogService.maybeOf(catalog)?.ownsDocument(document.id) ==
              true;
      if (publication == null && cancellation != null && preflight) {
        final screenWidth = useScreens
            ? archiveOpeningWidth(
                document,
                archiveScreenWidth(
                  viewport.width,
                  devicePixelRatio,
                  doublePage:
                      readerPreferences.doublePage &&
                      readerPreferences.layout != 'continuous',
                ),
                pageBytes: firstScreenPageBytes(
                  document,
                  page: page,
                  preferences: readerPreferences,
                  standalonePages: standalonePages,
                ),
              )
            : null;
        final bytes = await prepareVolumeFirstScreen(
          document,
          page: page,
          preferences: readerPreferences,
          screenWidth: screenWidth,
          standalonePages: standalonePages,
          viewport: viewport,
          devicePixelRatio: devicePixelRatio,
          pageRotations: pageRotations,
          cancellation: cancellation,
        );
        ensureActive();
        document = PreparedVolumeDocument(
          document,
          bytes,
          preparedScreenWidth: screenWidth,
        );
      } else if (publication == null &&
          !useScreens &&
          document is LeasedDocument &&
          document.replicaKind == DocumentReplicaKind.remote) {
        document = PreparedVolumeDocument.warming(
          document,
          page: page,
          preferences: readerPreferences,
          standalonePages: standalonePages,
        );
      }
      if (!_isTemporary && preview == null) {
        catalog.saveDocumentPages(id, document.documentPages);
      }
      final opened = document;
      final storedAnnotations =
          !_isTemporary && preview == null && publication == null
          ? annotationStore.forDocument(entry.document.id.value)
          : const <Annotation>[];
      final annotations = <Annotation>[];
      final pendingAttachmentMigrations = <Annotation>[];
      final attachmentStore = attachments;
      for (final annotation in storedAnnotations) {
        try {
          if (attachmentStore != null &&
              annotation.kind != AnnotationKind.bookmark) {
            if (annotation.spread != null) {
              annotations.add(annotation);
            } else if (annotation.pageId.value ==
                'legacy-${annotation.pageIndex}') {
              // An old anchor may conflict with the durable crop's source.json.
              // Verify it before displaying a region on a stable page.
              final migrated = await attachmentStore.migrateLegacyPage(
                annotation,
                opened,
                store: annotationStore,
              );
              if (migrated != null) annotations.add(migrated);
            } else {
              // Modern notes already have stable page IDs. Repairing leftover
              // attachment metadata does not need to hold up the first frame.
              annotations.add(annotation);
              pendingAttachmentMigrations.add(annotation);
            }
          } else {
            final resolved = resolveLegacyNotePage(annotation, opened);
            if (resolved != null) annotationStore.save(resolved);
            annotations.add(resolved ?? annotation);
          }
        } catch (_) {
          // Keep the original record on a failed migration. It can be retried
          // on a later open without making the document itself unavailable.
          annotations.add(annotation);
        }
        ensureActive();
      }
      // Only the reader highlight uses the local page ID. The stored note,
      // attachment anchor and deep link retain their original identities.
      final sourceAnnotation = switch (targetAnnotation) {
        null => null,
        final note
            when alias ||
                (targetIndex != null &&
                    note.pageId.value != 'legacy-${note.pageIndex}' &&
                    note.pageId != opened.pageAt(targetIndex).id) =>
          _highlightLocalAnnotation(note, opened, id, targetIndex ?? page),
        final note =>
          annotations.where((n) => n.id == note.id).firstOrNull ?? note,
      };
      final resumeSavedPosition =
          !restart && targetIndex == null && targetTextAnchor == null;
      final progress = entry.progress;
      final initialSplitHalfFromLeft =
          resumeSavedPosition &&
              recordProgress &&
              targetContent == null &&
              publication == null &&
              stableIndex == page &&
              progress != null
          ? preferences?.splitResumeHalf(
              id.value,
              fingerprint: opened.fingerprint,
              pageId: opened.pageAt(page).id,
              progressUpdatedAt: progress.updatedAt,
            )
          : null;
      final result = _ReaderVolume(
        entry: entry,
        document: opened,
        page: page,
        preferences: readerPreferences,
        recordProgress: recordProgress,
        annotations: annotations,
        pendingAttachmentMigrations: pendingAttachmentMigrations,
        sourceAnnotation: sourceAnnotation,
        quarkClock: quarkClock,
        remoteOpenClock: remoteOpenClock,
        documentReadyMilliseconds: documentReadyMilliseconds,
        readerReadyMilliseconds: openClock.elapsedMilliseconds,
        preview: preview,
        resumeTextPosition: resumeSavedPosition,
        initialSplitHalfFromLeft: initialSplitHalfFromLeft,
        targetTextAnchor: targetTextAnchor,
        targetContent: targetContent,
      );
      document = null;
      return result;
    } finally {
      if (document != null) await _closeDocument(document);
    }
  }

  Future<void> _migrateAttachmentsAfterFirstFrame(
    _ReaderVolume volume,
    bool Function() isCurrent,
  ) async {
    final attachmentStore = attachments;
    if (attachmentStore == null || volume.attachmentMigrationStarted) return;
    volume.attachmentMigrationStarted = true;
    try {
      for (final note in volume.pendingAttachmentMigrations) {
        if (!isCurrent()) return;
        try {
          await attachmentStore.migrateLegacyPage(
            note,
            volume.document,
            store: annotationStore,
          );
        } catch (_) {
          // Repair is retryable on reopening or when this note is used. A
          // failed attachment must never make the comic unreadable.
        }
      }
    } finally {
      volume.pendingAttachmentMigrations.clear();
    }
  }

  Future<int> _annotationPage(
    Annotation annotation,
    ComicDocument document,
    Document expected, {
    required bool alias,
    required VoidCallback checkActive,
    bool requireVerifiedLegacy = false,
  }) async {
    var capturedFingerprint = annotation.source?.fingerprint;
    final attachmentStore = attachments;
    if (attachmentStore != null) {
      var attachment = await attachmentStore.inspect(annotation);
      checkActive();
      if (!alias && attachment.state == NoteAttachmentState.anchorMismatch) {
        await attachmentStore.migrateLegacyPage(
          annotation,
          document,
          store: annotationStore,
        );
        attachment = await attachmentStore.inspect(annotation);
      }
      checkActive();
      if (attachment.state == NoteAttachmentState.anchorMismatch) {
        throw ReaderSourceUnavailable(tr('笔记附件与原始出处不一致，未跳转。请先在笔记工作区检查出处。'));
      }
      final attachmentFingerprint = attachment.fingerprint;
      if (attachmentFingerprint != null && attachmentFingerprint.isNotEmpty) {
        if (capturedFingerprint != null &&
            capturedFingerprint.isNotEmpty &&
            capturedFingerprint != attachmentFingerprint) {
          throw ReaderSourceUnavailable(
            tr('笔记与附件的原始版本记录不一致，未跳转。请先在笔记工作区检查出处，已保存的摘录仍保留。'),
          );
        }
        capturedFingerprint = attachmentFingerprint;
      }
    }
    if (capturedFingerprint != null &&
        capturedFingerprint.isNotEmpty &&
        capturedFingerprint != document.fingerprint) {
      throw ReaderSourceUnavailable(
        tr('笔记来自其他文件版本，当前原作与收藏时的版本不一致，未跳转。已保存的摘录仍可在笔记工作区查看和导出。'),
      );
    }
    final stable = alias
        ? -1
        : document.documentPages.indexWhere((p) => p.id == annotation.pageId);
    if (stable >= 0) return stable;
    if (alias || annotation.pageId.value != 'legacy-${annotation.pageIndex}') {
      final page = verifiedNotePageByIndex(
        annotation,
        document,
        expected,
        capturedFingerprint,
      );
      if (page != null) return page;
      if (alias) {
        throw ReaderSourceUnavailable(tr('无法核实这则笔记在本机副本中的页面，未跳转。'));
      }
    }
    if (!requireVerifiedLegacy) return notePageIndex(document, annotation);
    final legacy = (capturedFingerprint?.isNotEmpty ?? false)
        ? resolveLegacyNotePage(annotation, document)?.pageIndex
        : null;
    if (legacy != null) return legacy;
    throw ReaderSourceUnavailable(tr('摘录对应的稳定页面已不可用，未跳到其他页。请检查原文件版本。'));
  }

  Annotation _highlightLocalAnnotation(
    Annotation note,
    ComicDocument document,
    DocumentId id,
    int page,
  ) {
    final localId = document.pageAt(page).id;
    final verifiedIndex = note.documentId != id || note.pageId != localId;
    Map<String, Object?> localPage(AnnotationSpreadPage side) {
      final int index;
      if (side.pageId == note.pageId) {
        index = page;
      } else if (verifiedIndex) {
        index = side.pageIndex;
      } else {
        index = document.documentPages.indexWhere((p) => p.id == side.pageId);
      }
      if (index < 0 || index >= document.pageCount) {
        throw ReaderSourceUnavailable(tr('无法核实这则笔记在本机副本中的双页画面，未跳转。'));
      }
      return {
        ...side.toJson(),
        'pageIndex': index,
        'pageId': document.pageAt(index).id.value,
      };
    }

    return Annotation.fromJson({
      ...note.toJson(),
      'documentId': id.value,
      'pageId': localId.value,
      'pageIndex': page,
      if (note.spread case final spread?)
        'spread': {
          ...spread.toJson(),
          'left': localPage(spread.left),
          'right': localPage(spread.right),
        },
    });
  }

  Widget _readerScreen(
    BuildContext context,
    _ReaderVolume volume, {
    required bool Function() isCurrentVolume,
    required bool Function() isActiveVolume,
    required ReaderFullscreenSession fullscreenSession,
    required List<ReaderNavigatorAnnotation> Function() navigatorAnnotations,
    required Future<ReaderAnnotationDestination?> Function(Annotation)
    onRevealAnnotation,
    required bool showOpeningIndicator,
    VoidCallback? onCancelOpening,
    String? previousTitle,
    String? nextTitle,
    String? nextWarning,
    bool Function()? onAutomaticEndTurn,
    VoidCallback? onPrevious,
    VoidCallback? onNext,
    VoidCallback? onChoose,
    String? loadingLabel,
    VoidCallback? onCancel,
    VoidCallback? onSourceLocationChanged,
    VoidCallback? onReturnHome,
  }) {
    final entry = volume.entry;
    final opened = volume.document;
    final seriesId = entry.series.id.value;
    final preview = volume.preview;
    final libraryTools = !_isTemporary && preview == null;
    final savedPreferences = _isTemporary ? null : preferences;
    final previewLabel = preview?.format == DocumentFormat.mobi
        ? tr('夸克 MOBI 按页读取')
        : tr('夸克 PDF 预览');
    Future<void> useAsDefaults(ReaderPreferences value) async {
      try {
        await savedPreferences!.commitDefaults((_) => value);
        if (!context.mounted) return;
        cnShowNotice(
          context,
          CNNotice(title: tr('已设为全局默认'), kind: CNNoticeKind.success),
        );
      } catch (_) {
        if (context.mounted) _message(context, tr('阅读设置未能保存，请检查本机存储权限。'));
      }
    }

    Future<void> saveAnnotation(Annotation note) async {
      await _saveAnnotation(
        entry,
        note,
        opened,
        spreadImage: volume.spreadImages[note.id],
      );
      volume.spreadImages.remove(note.id);
    }

    void saveProgress(int page, {bool? completed, int? splitHalfFromLeft}) {
      if (!libraryTools ||
          !volume.recordProgress ||
          !context.mounted ||
          ModalRoute.of(context)?.isActive != true) {
        return;
      }
      final finished =
          volume.completedReading ||
          (completed ?? page == opened.pageCount - 1);
      final pageId = opened.pageAt(page).id;
      final updatedAt = DateTime.now().toUtc();
      catalog.updateProgress(
        DocumentProgress(
          documentId: entry.document.id,
          pageId: pageId,
          pageIndex: page,
          updatedAt: updatedAt,
          completed: finished,
        ),
      );
      volume.completedReading = finished;
      if (opened.epubPublication == null) {
        savedPreferences?.saveSplitResumeHalf(
          entry.document.id.value,
          fingerprint: opened.fingerprint,
          pageId: pageId,
          progressUpdatedAt: updatedAt,
          halfFromLeft: splitHalfFromLeft,
        );
      }
    }

    TranslationSettingsStore readTranslationSettings() =>
        TranslationSettingsScope.maybeOf(context) ??
        TranslationSettingsStore.forPreferencesFile(preferences?.file);

    Widget buildScreen(
      ReadingActivityTracker? activity,
      int controlsAutoHideSeconds,
    ) {
      if (opened.epubPublication != null) {
        return EpubReaderScreen(
          key: ObjectKey(opened),
          document: opened,
          title: entry.publication.title,
          stateStore: savedPreferences?.epub,
          contentSearch: contentSearch,
          initialContentTarget: volume.targetContent,
          lightNovels: lightNovels,
          translationSettings: catalog is SqliteLibraryCatalog
              ? volume.translationSettings ??= readTranslationSettings()
              : null,
          vocabulary: catalog is SqliteLibraryCatalog
              ? (catalog as SqliteLibraryCatalog).vocabulary
              : null,
          // A study/configuration dialog covers the route without invalidating
          // it. The EPUB screen also guards its own lifecycle and generation.
          isCurrent: () =>
              context.mounted && ModalRoute.of(context)?.isActive == true,
          onOpenVocabulary: catalog is SqliteLibraryCatalog
              ? () async {
                  if (!isCurrentVolume()) return;
                  await showVocabularyDialog(
                    context,
                    store: (catalog as SqliteLibraryCatalog).vocabulary,
                    onOpenSource: (vocabulary) async {
                      if (!context.mounted || !isCurrentVolume()) return;
                      await openVocabularySource(context, vocabulary);
                    },
                  );
                }
              : null,
          seriesId: entry.series.id,
          publicationId: entry.publication.id,
          initialTextAnchor: volume.targetTextAnchor,
          initialSpineIndex: volume.page,
          initialProgressUpdatedAt: entry.progress?.updatedAt,
          resumeSavedLocation: volume.resumeTextPosition,
          lookupOnly: !_isTemporary && !volume.recordProgress,
          onProgress: (location) {
            activity?.interaction();
            if (location.spineIndex >= 0 &&
                location.spineIndex < opened.pageCount) {
              saveProgress(location.spineIndex, completed: location.atEnd);
            }
            onSourceLocationChanged?.call();
          },
          onContinueReading: _isTemporary
              ? null
              : () {
                  volume.recordProgress = true;
                  activity?.setReadingEnabled(true);
                  savedPreferences?.rememberLastRead(entry.document.id.value);
                },
          onReady: () {
            activity?.markFrameReady();
            if (volume.recordProgress) {
              savedPreferences?.rememberLastRead(entry.document.id.value);
            }
          },
          onPaused: (paused) => activity?.setReaderPaused(paused),
          onPreviousVolume: onPrevious,
          onNextVolume: onNext,
          onChooseVolume: onChoose,
          previousVolumeTitle: previousTitle,
          nextVolumeTitle: nextTitle,
          volumeLoadingLabel: loadingLabel,
          onCancelVolume: onCancel,
          onReturnHome: onReturnHome,
        );
      }
      return NoteCapturePromptHost(
        key: volume.capturePromptKey,
        onInputFocusChanged: activity?.setReaderPaused,
        child: ComicReaderScreen(
          key: ValueKey(entry.document.id),
          document: opened,
          preparedScreenWidth: opened is PreparedVolumeDocument
              ? opened.preparedScreenWidth
              : null,
          takeInitialPages:
              opened is PreparedVolumeDocument &&
                  opened.preparedScreenWidth != null
              ? opened.takeInitialPages
              : null,
          // The replica that actually opened is known before the document is
          // wrapped for first-screen warm-up. A downloaded copy stays local.
          prefetchRemotePages:
              volume.remoteOpenClock != null &&
              (entry.document.format == DocumentFormat.cbz ||
                  entry.document.format == DocumentFormat.epub) &&
              OnlineCatalogService.maybeOf(catalog)?.ownsDocument(opened.id) ==
                  true,
          onTranslate: catalog is SqliteLibraryCatalog
              ? (request) async {
                  if (!isCurrentVolume() || !request.isCurrent()) return;
                  final session = ReaderTranslationSession(
                    request: request,
                    store: (catalog as SqliteLibraryCatalog).translations,
                    vocabulary: (catalog as SqliteLibraryCatalog).vocabulary,
                    settings: readTranslationSettings(),
                    onRecognized: (key, blocks) {
                      // The translation dialog covers the reader while OCR
                      // and translation complete. The route is still active.
                      if (!isActiveVolume() || !request.isCurrent()) return;
                      contentSearch?.captureOcr(
                        documentId: opened.id.value,
                        fingerprint: opened.fingerprint,
                        pageId: key.pageId.value,
                        pageIndex: request.pageIndex,
                        pageDigest: key.pageDigest,
                        selection: key.region,
                        blocks: blocks,
                      );
                    },
                  );
                  var published = session.entries;
                  void publishOverlay() {
                    if (!isActiveVolume() || !request.isCurrent()) return;
                    // A progress notification has no new snapshot. In
                    // particular, starting/cancelling OCR must not erase the
                    // previous bubbles before the new result is available.
                    if (identical(published, session.entries)) return;
                    published = session.entries;
                    final engine = session.config.engine.cacheKey;
                    if (volume.translationEngineKey != null &&
                        volume.translationEngineKey != engine) {
                      request.onClearMachineOverlays?.call();
                    }
                    volume.translationEngineKey = engine;
                    final overlayEntries = <ReaderTranslationOverlayEntry>[];
                    for (final item in session.entries) {
                      if (item.translationIsStale || item.historicalResult) {
                        continue;
                      }
                      final translated = (item.effectiveTranslation ?? '')
                          .trim();
                      if (translated.isEmpty) continue;
                      overlayEntries.add(
                        ReaderTranslationOverlayEntry(
                          id: item.block.id,
                          order: overlayEntries.length + 1,
                          region: item.block.region,
                          sourceText: item.effectiveSource,
                          translatedText: translated,
                          isManualCorrection:
                              item.translationCorrection != null,
                        ),
                      );
                    }
                    request.onOverlayUpdated?.call(overlayEntries);
                  }

                  session.addListener(publishOverlay);
                  NormalizedRect? region;
                  try {
                    region = await showReaderTranslationDialog(
                      context,
                      session,
                    );
                  } catch (_) {
                    session.removeListener(publishOverlay);
                    session.dispose();
                    if (context.mounted && isCurrentVolume()) {
                      _message(context, tr('无法打开翻译工具，请检查本机存储后重试。'));
                    }
                    return;
                  }
                  session.removeListener(publishOverlay);
                  if (region != null &&
                      context.mounted &&
                      isCurrentVolume() &&
                      request.isCurrent()) {
                    await request.revealRegion(region);
                  }
                }
              : null,
          showOpeningIndicator: showOpeningIndicator,
          onCancelOpening: onCancelOpening,
          chapterProvider:
              catalog is SqliteLibraryCatalog &&
                  entry.document.format != DocumentFormat.remotePages
              ? () => editorialReaderChapters(
                  catalog as SqliteLibraryCatalog,
                  opened,
                )
              : null,
          onMarkChapter:
              libraryTools &&
                  catalog is SqliteLibraryCatalog &&
                  entry.document.format != DocumentFormat.remotePages &&
                  !entry.document.isReflowableEpub
              ? (page) => isCurrentVolume()
                    ? markReaderChapter(
                        context,
                        catalog: catalog as SqliteLibraryCatalog,
                        document: opened,
                        pageIndex: page,
                      )
                    : Future.value(false)
              : null,
          onEditDocument:
              preview == null &&
                  catalog is SqliteLibraryCatalog &&
                  entry.document.format != DocumentFormat.remotePages
              ? (page, turns) async {
                  try {
                    if (!isCurrentVolume()) return null;
                    await opened.loadComicInfo();
                    final localPath = await editorialLocalPath(entry);
                    if (!context.mounted || !isCurrentVolume()) return null;
                    final result = await showEditorialDialog(
                      context,
                      EditorialSession(
                        catalog: catalog as SqliteLibraryCatalog,
                        document: opened,
                        native: NativeEditorial(),
                        localPath: localPath,
                        suggestions:
                            editorialSuggestionsForSeries?.call(
                              _entry(entry.document.id)?.series.id ??
                                  entry.series.id,
                            ) ??
                            const [],
                      ),
                      pageIndex: page,
                      quarterTurns: turns,
                      translationSettings: readTranslationSettings(),
                    );
                    return result?.pageIndex;
                  } catch (error) {
                    if (context.mounted) {
                      _message(
                        context,
                        trf('无法打开整理工具：{error}', {'error': error}),
                      );
                    }
                    return null;
                  }
                }
              : null,
          fullscreenSession: fullscreenSession,
          preferences: volume.preferences,
          controlsAutoHideSeconds: controlsAutoHideSeconds,
          keyboardShortcuts: AppShortcut.readerBindings(
            appPreferences?.value.shortcuts ?? const {},
          ),
          pageRotations:
              savedPreferences?.rotationsForDocument(entry.document.id.value) ??
              const {},
          gutterMarks:
              savedPreferences?.gutterMarksForDocument(
                entry.document.id.value,
              ) ??
              const {},
          onGutterMarkChanged: savedPreferences == null
              ? null
              : (spread, bounds) => savedPreferences.saveGutterMark(
                  entry.document.id.value,
                  spread,
                  bounds,
                ),
          onPageRotationChanged: savedPreferences == null
              ? null
              : (page, rotation) => savedPreferences.savePageRotation(
                  entry.document.id.value,
                  page,
                  rotation,
                ),
          onPreferencesChanged: savedPreferences == null
              ? null
              : (value) => savedPreferences.save(seriesId, value),
          onAnnotationDisplayChanged: savedPreferences == null
              ? null
              : (mode) =>
                    savedPreferences.setSeriesAnnotationDisplay(seriesId, mode),
          onSetDefaults: savedPreferences == null ? null : useAsDefaults,
          onResetPreferences: savedPreferences == null
              ? null
              : () {
                  savedPreferences.reset(seriesId);
                  return _preferencesFor(
                    entry,
                    opened,
                    MediaQuery.sizeOf(context),
                  );
                },
          onPreviousVolume: onPrevious,
          previousVolumeTitle: previousTitle,
          onNextVolume: onNext,
          nextVolumeTitle: nextTitle,
          nextVolumeWarning: nextWarning,
          onChooseVolume: onChoose,
          showVolumeEnd: !_isTemporary,
          continueOnEndTurn:
              onAutomaticEndTurn != null &&
              (appPreferences?.value.continueOnLocalVolumeEndTurn ?? true),
          onAutomaticEndTurn: onAutomaticEndTurn,
          continueOnEndTurnPreference: switch (appPreferences) {
            final store? when libraryTools => (
              read: () => store.value.continueOnLocalVolumeEndTurn,
              write: (value) {
                try {
                  store.setContinueOnLocalVolumeEndTurn(value);
                } on FileSystemException {
                  if (context.mounted) {
                    _message(context, tr('阅读设置未能保存，请检查本机存储权限。'));
                  }
                }
              },
            ),
            _ => null,
          },
          onReturnHome: onReturnHome,
          onReadingPausedChanged: activity?.setComicReaderPaused,
          volumeLoadingLabel: loadingLabel,
          onCancelVolume: onCancel,
          title: preview != null && CNCompactWindowToolbar.available
              ? '$previewLabel · ${entry.series.title}'
              : entry.series.title,
          subtitle: _isTemporary
              ? tr('临时阅读')
              : preview != null
              ? previewLabel
              : readerVolumeSuggestedNumber(entry) == null
              ? entry.publication.title
              : readerVolumeTitle(entry),
          initialPage: volume.page,
          initialSplitHalfFromLeft: volume.initialSplitHalfFromLeft,
          openPageClock: volume.remoteOpenClock ?? volume.quarkClock,
          onPageFrameReady: (sample) {
            activity?.markFrameReady();
            unawaited(
              _migrateAttachmentsAfterFirstFrame(volume, isCurrentVolume),
            );
            if (sample.fromPage == null &&
                volume.remoteOpenClock != null &&
                !volume.openTimingReported) {
              volume.openTimingReported = true;
              debugPrint(
                'Reader open format=${entry.document.format.name} '
                'document_ms=${volume.documentReadyMilliseconds} '
                'reader_ms=${volume.readerReadyMilliseconds} '
                'first_frame_ms=${sample.elapsed.inMilliseconds}',
              );
            }
            if (!_isTemporary &&
                !volume.rememberedAsLastRead &&
                context.mounted &&
                ModalRoute.of(context)?.isActive == true) {
              savedPreferences?.rememberLastRead(entry.document.id.value);
              volume.rememberedAsLastRead = true;
            }
            if (volume.quarkClock == null) return;
            final from = sample.fromPage;
            final event = from == null ? 'open' : 'navigate';
            final position =
                'from=${from == null ? 0 : from + 1} page=${sample.page + 1}';
            final elapsed = sample.elapsed.inMilliseconds;
            if (preview == null) {
              final format = entry.document.format.name.toUpperCase();
              debugPrint(
                'Quark $format reader frame event=$event $position '
                'count=${opened.pageCount} elapsed_ms=$elapsed',
              );
            } else {
              final transfer = preview.transfer;
              final format = preview.format.name.toUpperCase();
              debugPrint(
                'Quark $format reader frame event=$event $position '
                'count=${opened.pageCount} size=${transfer.size} '
                'bytes=${transfer.bytes} requests=${transfer.requests} '
                'elapsed_ms=$elapsed',
              );
            }
          },
          sourceAnnotation: volume.sourceAnnotation,
          lookupOnly: libraryTools && !volume.recordProgress,
          onLookupPageChanged: libraryTools ? onSourceLocationChanged : null,
          onContinueReading: libraryTools
              ? (_) {
                  onSourceLocationChanged?.call();
                  volume.recordProgress = true;
                  activity?.setReadingEnabled(true);
                }
              : null,
          annotations: volume.annotations,
          navigatorAnnotations: libraryTools ? navigatorAnnotations : null,
          onRevealAnnotation: libraryTools ? onRevealAnnotation : null,
          createAnnotation: libraryTools
              ? (page, pageId, region, kind) => _createAnnotation(
                  entry,
                  page,
                  pageId,
                  region,
                  kind,
                  opened.fingerprint,
                )
              : null,
          createPointAnnotation: libraryTools
              ? (page, pageId, point) => _createAnnotation(
                  entry,
                  page,
                  pageId,
                  null,
                  AnnotationKind.pageNote,
                  opened.fingerprint,
                  point: point,
                )
              : null,
          createSpreadAnnotation: libraryTools
              ? (page, pageId, region, kind, spread) => _createAnnotation(
                  entry,
                  page,
                  pageId,
                  region,
                  kind,
                  opened.fingerprint,
                  spread: spread,
                )
              : null,
          onSpreadImageCaptured: libraryTools
              ? (noteId, bytes) {
                  if (bytes == null) {
                    volume.spreadImages.remove(noteId);
                  } else {
                    volume.spreadImages[noteId] = bytes;
                  }
                }
              : null,
          onSaveAnnotation: libraryTools ? saveAnnotation : null,
          onQuickAnnotationSaved: libraryTools
              ? (note, onRenamed, returnFocus) =>
                    volume.capturePromptKey.currentState?.show(
                      note: note,
                      rename: (title) =>
                          NoteService(annotationStore).rename(note, title),
                      onRenamed: onRenamed,
                      returnFocus: returnFocus,
                    )
              : null,
          confirmDiscardAnnotation: libraryTools
              ? () async =>
                    await volume.editorKey.currentState?.confirmDiscard() ??
                    true
              : null,
          annotationEditorBuilder: libraryTools
              ? (context, note, onCancel, onSaved) => NoteComposer(
                  key: volume.editorKey,
                  note: note,
                  onSave: saveAnnotation,
                  onCancel: onCancel,
                  onSaved: onSaved,
                  recentTags: annotationStore.recentTags(
                    visibility: annotationVisibilityFor(
                      privacy,
                      catalog,
                      annotationStore,
                    ),
                  ),
                  source: [
                    entry.series.title,
                    entry.publication.title,
                    ?notePageLabel(note),
                  ].join(' · '),
                  preview: note.kind == AnnotationKind.bookmark
                      ? null
                      : _AnnotationPreview(
                          note: note,
                          document: opened,
                          spreadImage: volume.spreadImages[note.id],
                          attachments: attachments,
                        ),
                )
              : null,
          onReadingPositionChanged: libraryTools
              ? (page, completed, halfFromLeft) => saveProgress(
                  page,
                  completed: completed,
                  splitHalfFromLeft: halfFromLeft,
                )
              : null,
        ),
      );
    }

    Widget buildWithPreferences(ReadingActivityTracker? activity) {
      final store = appPreferences;
      if (store == null) {
        return buildScreen(
          activity,
          AppPreferences.defaultReaderControlsAutoHideSeconds,
        );
      }
      return ListenableBuilder(
        listenable: store,
        builder: (context, _) =>
            buildScreen(activity, store.value.readerControlsAutoHideSeconds),
      );
    }

    final statistics = readingStatistics;
    if (statistics == null) return buildWithPreferences(null);
    return ReadingActivityScope(
      key: ValueKey('reading-activity-${entry.document.id.value}'),
      store: statistics,
      target: ReadingActivityTarget(
        documentId: entry.document.id.value,
        publicationId: entry.publication.id.value,
        seriesId: entry.series.id.value,
        documentTitle: entry.publication.title,
        seriesTitle: entry.series.title,
      ),
      readingEnabled: volume.recordProgress,
      loading: loadingLabel != null,
      builder: (_, activity) => buildWithPreferences(activity),
    );
  }

  Future<LibraryEntry?> _chooseVersion(
    BuildContext context,
    ReaderVolumeTarget target,
    String title, {
    required LibraryEntry current,
  }) async {
    if (_usesNovelEditions(current)) {
      final selection = await showLightNovelVolumePicker(
        context,
        lightNovels!,
        [target],
        current,
        title: title,
      );
      return selection?.entry;
    }
    return showDialog<LibraryEntry>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(title),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in target.candidates)
                ListTile(
                  onTap: () => Navigator.pop(context, entry),
                  title: Text(
                    [
                      readerVolumeTitle(entry, includeEdition: false),
                      ...editionLabelsForEntry(entry),
                    ].join(' · '),
                  ),
                  subtitle: Text(readerVolumeDetails(entry)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消换卷')),
          ),
        ],
      ),
    );
  }

  Future<_SwitchDraft?> _draftChoice(
    BuildContext context, {
    bool externalLink = false,
  }) => cnAlert<_SwitchDraft>(
    context,
    title: externalLink ? tr('打开链接前处理笔记') : tr('切换卷册前处理笔记'),
    message: externalLink ? tr('当前有一则尚未保存的笔记。') : tr('放弃草稿会在目标卷成功打开后生效。'),
    actions: [
      CNAlertAction(
        label: externalLink ? tr('留在当前页') : tr('取消换卷'),
        isCancel: true,
      ),
      CNAlertAction(
        value: _SwitchDraft.discard,
        label: tr('放弃并继续'),
        destructive: true,
      ),
      CNAlertAction(
        value: _SwitchDraft.save,
        label: tr('保存后继续'),
        isDefault: true,
      ),
    ],
  );

  Future<bool?> _restartChoice(BuildContext context, String title) =>
      cnAlert<bool>(
        context,
        title: trf('{title} 已读完', {'title': title}),
        actions: [
          CNAlertAction(label: tr('取消换卷'), isCancel: true),
          CNAlertAction(value: false, label: tr('从上次位置打开')),
          CNAlertAction(value: true, label: tr('重新阅读'), isDefault: true),
        ],
      );

  static void _message(BuildContext context, String text) {
    cnShowNotice(
      context,
      CNNotice(title: text, kind: CNNoticeKind.warning),
      replaceCurrent: true,
    );
  }

  static String _readerMessage(Object error) => switch (error) {
    ReaderSourceUnavailable() => error.message,
    ComicDocumentFingerprintMismatch() => sourceMessage(error),
    ComicDocumentException() => error.message,
    _ => sourceMessage(error),
  };

  Annotation _createAnnotation(
    LibraryEntry entry,
    int pageIndex,
    PageId pageId,
    NormalizedRect? region,
    AnnotationKind kind,
    String? fingerprint, {
    AnnotationSpreadCapture? spread,
    NormalizedPoint? point,
  }) {
    final now = DateTime.now().toUtc();
    return Annotation(
      id: 'annotation-${generateUuidV4()}',
      documentId: entry.document.id,
      pageId: pageId,
      publicationId: entry.publication.id,
      pageIndex: pageIndex,
      kind: kind,
      title: kind == AnnotationKind.pageNote
          ? ''
          : spread != null
          ? trf('跨页截图 · {spread}', {'spread': capturedSpreadLabel(spread)})
          : defaultCaptureTitle(
              kind: kind,
              pageIndex: pageIndex,
              region: region,
            ),
      body: '',
      region: region,
      spread: spread,
      point: point,
      createdAt: now,
      updatedAt: now,
      source: AnnotationSourceSnapshot(
        seriesId: entry.series.id,
        seriesTitle: entry.series.title,
        publicationTitle: entry.publication.title,
        fingerprint: fingerprint,
        format: entry.document.format.name,
      ),
    );
  }

  Future<void> _saveAnnotation(
    LibraryEntry entry,
    Annotation note,
    ComicDocument document, {
    Uint8List? spreadImage,
  }) async {
    final service = NoteService(annotationStore);
    final saved = note.source != null
        ? note
        : Annotation.fromJson({
            ...note.toJson(),
            'source': AnnotationSourceSnapshot(
              seriesId: entry.series.id,
              seriesTitle: entry.series.title,
              publicationTitle: entry.publication.title,
              fingerprint: document.fingerprint,
              format: entry.document.format.name,
            ).toJson(),
          });
    if (attachments == null || saved.kind == AnnotationKind.bookmark) {
      await service.save(saved);
      return;
    }
    // A note can be edited before the background pass reaches it. Reconcile its
    // existing attachment first, under the attachment store's normal lock.
    final existing = annotationStore
        .query(AnnotationQuery(annotationIds: [saved.id], limit: 1))
        .firstOrNull;
    if (existing != null) {
      await attachments!.migrateLegacyPage(
        existing,
        document,
        store: annotationStore,
      );
    }
    final image =
        await attachments!.read(saved) ??
        await readNoteSourceImage(
          document,
          saved,
          fromPdf: entry.document.format == DocumentFormat.pdf,
          spreadImage: spreadImage,
          provenance: {
            'seriesTitle': entry.series.title,
            'publicationTitle': entry.publication.title,
          },
        );
    await attachments!.commit(
      saved,
      image,
      saveNote: () async {
        await service.save(saved);
      },
    );
  }
}

enum _SwitchDraft { save, discard }

class _ReaderVolume {
  _ReaderVolume({
    required this.entry,
    required this.document,
    required this.page,
    required this.preferences,
    required this.recordProgress,
    required this.annotations,
    required this.pendingAttachmentMigrations,
    required this.sourceAnnotation,
    required this.quarkClock,
    required this.remoteOpenClock,
    required this.documentReadyMilliseconds,
    required this.readerReadyMilliseconds,
    required this.preview,
    required this.resumeTextPosition,
    this.initialSplitHalfFromLeft,
    this.targetTextAnchor,
    this.targetContent,
  }) : completedReading = entry.progress?.completed == true;

  final LibraryEntry entry;
  final ComicDocument document;
  final int page;
  final ReaderPreferences preferences;
  final List<Annotation> annotations;
  final List<Annotation> pendingAttachmentMigrations;
  final Annotation? sourceAnnotation;
  final Stopwatch? quarkClock;
  final Stopwatch? remoteOpenClock;
  final int documentReadyMilliseconds, readerReadyMilliseconds;
  final QuarkReaderPreviewDocument? preview;
  final bool resumeTextPosition;
  final int? initialSplitHalfFromLeft;
  final LightNovelTextAnchor? targetTextAnchor;
  final ContentSearchHit? targetContent;
  TranslationSettingsStore? translationSettings;
  String? translationEngineKey;
  final editorKey = GlobalKey<NoteComposerState>();
  final capturePromptKey = GlobalKey<NoteCapturePromptHostState>();
  final spreadImages = <AnnotationId, Uint8List>{};
  bool recordProgress;
  bool completedReading;
  bool handedToReader = false;
  bool rememberedAsLastRead = false;
  bool attachmentMigrationStarted = false, openTimingReported = false;

  Future<void> closeIfUnhanded() async {
    if (!handedToReader) await _closeDocument(document);
  }
}

QuarkReaderPreviewDocument? _quarkReaderPreview(ComicDocument document) {
  while (document is LeasedDocument) {
    if (document is QuarkReaderPreviewDocument) return document;
    document = document.inner;
  }
  return null;
}

Future<void> _closeDocument(ComicDocument document) async {
  try {
    await document.close();
  } catch (_) {
    // Closing a rejected volume must not interrupt the current reader.
  }
}

class ReaderSourceUnavailable implements Exception {
  const ReaderSourceUnavailable(this.message);
  final String message;
}

class _AnnotationPreview extends StatefulWidget {
  const _AnnotationPreview({
    required this.note,
    required this.document,
    this.spreadImage,
    this.attachments,
  });
  final Annotation note;
  final ComicDocument document;
  final Uint8List? spreadImage;
  final NoteAttachments? attachments;

  @override
  State<_AnnotationPreview> createState() => _AnnotationPreviewState();
}

class _AnnotationPreviewState extends State<_AnnotationPreview> {
  late final Future<Uint8List> _image = _load();

  Future<Uint8List> _load() async {
    if (widget.spreadImage case final image?) return image;
    final saved = await widget.attachments?.read(widget.note);
    if (saved != null) return saved.bytes;
    final resolved = await readNoteSourceImage(
      widget.document,
      widget.note,
      fromPdf: false,
    );
    return resolved.alreadyCropped
        ? resolved.bytes
        : cropAnnotationImage(widget.note, resolved);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 180,
    width: double.infinity,
    child: FutureBuilder<Uint8List>(
      future: _image,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return Image.memory(
            snapshot.data!,
            fit: BoxFit.contain,
            cacheWidth: 720,
          );
        }
        return Center(
          child: Text(
            snapshot.hasError ? tr('选区预览暂不可用，仍可重试保存') : tr('正在加载选区…'),
          ),
        );
      },
    ),
  );
}
