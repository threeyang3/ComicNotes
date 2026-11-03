import '../notes/note_attachments.dart';
import '../notes/note_export_service.dart';
import 'dart:typed_data';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../notes/note_editor.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import '../sources/source_errors.dart';
import 'reader_preferences_store.dart';
import '../notes/note_previews.dart' show notePageIndex;

class ReaderLauncher {
  const ReaderLauncher({
    required this.catalog,
    required this.annotationStore,
    required this.openDocument,
    this.preferences,
    this.attachments,
  });
  final ReaderPreferencesStore? preferences;
  final NoteAttachments? attachments;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  Future<void> open(
    BuildContext context,
    DocumentId id, {
    bool Function()? isCurrent,
    ValueChanged<bool>? onLoading,
    Annotation? targetAnnotation,
    PageId? targetPageId,
    bool lookupOnly = false,
  }) async {
    bool active() => context.mounted && (isCurrent?.call() ?? true);
    final entry = catalog.entries.where((e) => e.document.id == id).firstOrNull;
    if (entry == null) {
      if (active() && (targetPageId != null || targetAnnotation != null)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('这则摘录对应的漫画不在当前资料库中。已保存的摘录仍可在 Eagle 查看。'),
          ),
        );
      }
      return;
    }
    var recordProgress = !lookupOnly;
    final siblings =
        catalog.entries.where((e) => e.series.id == entry.series.id).toList()
          ..sort((a, b) {
            final order = a.publication.sortOrder.compareTo(
              b.publication.sortOrder,
            );
            if (order != 0) return order;
            final number = (a.publication.number ?? 1 << 30).compareTo(
              b.publication.number ?? 1 << 30,
            );
            if (number != 0) return number;
            final created = a.document.createdAt.compareTo(
              b.document.createdAt,
            );
            return created != 0
                ? created
                : a.document.id.value.compareTo(b.document.id.value);
          });
    // Alternate files of the same publication are not another volume.
    final seen = <PublicationId>{};
    siblings.removeWhere(
      (e) =>
          (e.publication.id == entry.publication.id && e.document.id != id) ||
          !seen.add(e.publication.id),
    );
    final index = siblings.indexWhere((e) => e.document.id == id);
    DocumentId? nextDocument;
    void updatePreferences(VoidCallback save) {
      try {
        save();
      } catch (_) {
        if (active()) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('阅读设置未能保存，请检查本机存储权限。')));
        }
      }
    }

    ComicDocument? document;
    var handedToReader = false;
    var loading = true;
    onLoading?.call(true);
    void finishLoading() {
      if (loading) {
        loading = false;
        onLoading?.call(false);
      }
    }

    try {
      if (targetAnnotation != null &&
          (targetAnnotation.documentId != id ||
              (targetPageId != null &&
                  targetAnnotation.pageId != targetPageId))) {
        throw const ReaderSourceUnavailable('摘录的文档或页面标识不匹配，未打开其他页面。');
      }
      document = await openDocument(id);
      finishLoading();
      if (!active()) return;
      if (document.id != entry.document.id) {
        throw StateError('Opened document identity does not match Catalog');
      }
      var capturedFingerprint = targetAnnotation?.source?.fingerprint;
      final attachmentStore = attachments;
      if (targetAnnotation != null && attachmentStore != null) {
        var attachment = await attachmentStore.inspect(targetAnnotation);
        if (!active()) return;
        if (attachment.state == NoteAttachmentState.anchorMismatch) {
          await attachmentStore.migrateLegacyPage(
            targetAnnotation,
            document,
            store: annotationStore,
          );
          attachment = await attachmentStore.inspect(targetAnnotation);
        }
        if (!active()) return;
        if (attachment.state == NoteAttachmentState.anchorMismatch) {
          throw const ReaderSourceUnavailable('笔记附件与原始出处不一致，未跳转。请先在笔记工作区检查出处。');
        }
        final attachmentFingerprint = attachment.fingerprint;
        if (attachmentFingerprint != null && attachmentFingerprint.isNotEmpty) {
          if (capturedFingerprint != null &&
              capturedFingerprint.isNotEmpty &&
              capturedFingerprint != attachmentFingerprint) {
            throw const ReaderSourceUnavailable(
              '笔记与附件的原始版本记录不一致，未跳转。请先在笔记工作区检查出处，已保存的摘录仍保留。',
            );
          }
          capturedFingerprint = attachmentFingerprint;
        }
      }
      if (capturedFingerprint != null &&
          capturedFingerprint.isNotEmpty &&
          capturedFingerprint != document.fingerprint) {
        throw const ReaderSourceUnavailable(
          '笔记来自其他文件版本，当前原作与收藏时的版本不一致，未跳转。已保存的摘录仍可在笔记工作区查看和导出。',
        );
      }
      catalog.saveDocumentPages(entry.document.id, document.documentPages);
      if (!context.mounted) return;
      final stableIndex = document.documentPages.indexWhere(
        (p) => p.id == entry.progress?.pageId,
      );
      final stableTargetIndex = targetPageId == null
          ? null
          : document.documentPages.indexWhere((p) => p.id == targetPageId);
      final legacyTargetIndex =
          stableTargetIndex == -1 &&
              targetAnnotation != null &&
              (capturedFingerprint?.isNotEmpty ?? false)
          ? resolveLegacyNotePage(targetAnnotation, document)?.pageIndex
          : null;
      if (stableTargetIndex == -1 && legacyTargetIndex == null) {
        throw const ReaderSourceUnavailable('摘录对应的稳定页面已不可用，未跳到其他页。请检查原文件版本。');
      }
      final targetIndex = legacyTargetIndex ?? stableTargetIndex;
      final page =
          (targetIndex ??
                  (targetAnnotation != null
                      ? notePageIndex(document, targetAnnotation)
                      : stableIndex >= 0
                      ? stableIndex
                      : entry.progress?.pageIndex ?? 0))
              .clamp(0, document.pageCount - 1)
              .toInt();
      final opened = document;
      final storedAnnotations = annotationStore.forDocument(
        entry.document.id.value,
      );
      final annotations = <Annotation>[];
      for (final annotation in storedAnnotations) {
        try {
          if (attachmentStore != null &&
              annotation.kind != AnnotationKind.bookmark) {
            final migrated = await attachmentStore.migrateLegacyPage(
              annotation,
              opened,
              store: annotationStore,
            );
            if (migrated != null) annotations.add(migrated);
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
        if (!active()) return;
      }
      final sourceAnnotation = targetAnnotation == null
          ? null
          : annotations.where((n) => n.id == targetAnnotation.id).firstOrNull ??
                targetAnnotation;
      if (entry.progress case final progress?
          when progress.pageId == null && recordProgress) {
        catalog.updateProgress(
          DocumentProgress(
            documentId: progress.documentId,
            pageId: document.pageAt(page).id,
            pageIndex: page,
            updatedAt: progress.updatedAt,
            completed: progress.completed,
          ),
        );
      }
      final editorKey = GlobalKey<NoteComposerState>();
      Future<void> saveAnnotation(Annotation note) =>
          _saveAnnotation(entry, note, opened);
      void saveProgress(int pageIndex, {bool? completed}) {
        if (!recordProgress) return;
        catalog.updateProgress(
          DocumentProgress(
            documentId: entry.document.id,
            pageId: opened.pageAt(pageIndex).id,
            pageIndex: pageIndex,
            updatedAt: DateTime.now().toUtc(),
            completed: completed ?? pageIndex == opened.pageCount - 1,
          ),
        );
      }

      if (!context.mounted) return;
      nextDocument = await Navigator.of(context).push<DocumentId>(
        MaterialPageRoute<DocumentId>(
          builder: (readerContext) {
            handedToReader = true;
            return ComicReaderScreen(
              document: opened,
              preferences:
                  preferences?.forSeries(entry.series.id.value) ??
                  const ReaderPreferences(),
              onPreferencesChanged: preferences == null
                  ? null
                  : (value) => updatePreferences(
                      () => preferences!.save(entry.series.id.value, value),
                    ),
              onSetDefaults: preferences == null
                  ? null
                  : (value) => updatePreferences(
                      () => preferences!.setDefaults(value),
                    ),
              onResetPreferences: preferences == null
                  ? null
                  : () {
                      updatePreferences(
                        () => preferences!.reset(entry.series.id.value),
                      );
                      return preferences!.defaults;
                    },
              onPreviousVolume: index <= 0
                  ? null
                  : () => Navigator.pop(
                      readerContext,
                      siblings[index - 1].document.id,
                    ),
              onNextVolume: index >= siblings.length - 1
                  ? null
                  : () => Navigator.pop(
                      readerContext,
                      siblings[index + 1].document.id,
                    ),
              title: entry.series.title,
              subtitle: entry.publication.title,
              initialPage: page,
              sourceAnnotation: sourceAnnotation,
              lookupOnly: lookupOnly,
              onContinueReading: (pageIndex) {
                recordProgress = true;
                saveProgress(pageIndex);
              },
              annotations: annotations,
              createAnnotation: (pageIndex, pageId, region, kind) =>
                  _createAnnotation(
                    entry,
                    pageIndex,
                    pageId,
                    region,
                    kind,
                    opened.fingerprint,
                  ),
              onSaveAnnotation: saveAnnotation,
              confirmDiscardAnnotation: () async =>
                  await editorKey.currentState?.confirmDiscard() ?? true,
              annotationEditorBuilder: (context, note, onCancel, onSaved) =>
                  NoteComposer(
                    key: editorKey,
                    note: note,
                    onSave: saveAnnotation,
                    onCancel: onCancel,
                    onSaved: onSaved,
                    recentTags: annotationStore.recentTags(),
                    source:
                        '${entry.series.title} · ${entry.publication.title} · 第 ${note.pageIndex! + 1} 页',
                    preview: note.kind == AnnotationKind.bookmark
                        ? null
                        : _AnnotationPreview(note: note, document: opened),
                  ),
              onProgressChanged: (pageIndex, completed) =>
                  saveProgress(pageIndex, completed: completed),
            );
          },
        ),
      );
    } catch (error) {
      if (context.mounted && active()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ReaderSourceUnavailable
                  ? error.message
                  : sourceMessage(error),
            ),
          ),
        );
      }
    } finally {
      finishLoading();
      if (!handedToReader && document != null) {
        try {
          await document.close();
        } catch (_) {}
      }
    }
    if (nextDocument != null && context.mounted && active()) {
      await open(
        context,
        nextDocument,
        isCurrent: isCurrent,
        onLoading: onLoading,
        lookupOnly: !recordProgress,
      );
    }
  }

  Annotation _createAnnotation(
    LibraryEntry entry,
    int pageIndex,
    PageId pageId,
    NormalizedRect? region,
    AnnotationKind kind,
    String? fingerprint,
  ) {
    final now = DateTime.now().toUtc();
    return Annotation(
      id: 'annotation-${generateUuidV4()}',
      documentId: entry.document.id,
      pageId: pageId,
      publicationId: entry.publication.id,
      pageIndex: pageIndex,
      kind: kind,
      body: '',
      region: region,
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
    ComicDocument document,
  ) async {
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
    final page = notePageIndex(document, saved);
    await attachments!.commit(
      saved,
      ResolvedAnnotationImage(
        bytes: await document.readPage(page),
        quality: entry.document.format == DocumentFormat.pdf
            ? AnnotationImageQuality.displayCache
            : AnnotationImageQuality.original,
        warning: entry.document.format == DocumentFormat.pdf
            ? '图片来自 PDF 页面渲染'
            : null,
        provenance: {
          'seriesTitle': entry.series.title,
          'publicationTitle': entry.publication.title,
          'fingerprint': document.fingerprint,
          'pageIndex': page,
        },
      ),
      saveNote: () async {
        await service.save(saved);
      },
    );
  }
}

class ReaderSourceUnavailable implements Exception {
  const ReaderSourceUnavailable(this.message);
  final String message;
}

class _AnnotationPreview extends StatefulWidget {
  const _AnnotationPreview({required this.note, required this.document});
  final Annotation note;
  final ComicDocument document;

  @override
  State<_AnnotationPreview> createState() => _AnnotationPreviewState();
}

class _AnnotationPreviewState extends State<_AnnotationPreview> {
  late final Future<Uint8List> _image = _load();

  Future<Uint8List> _load() async => cropAnnotationImage(
    widget.note,
    ResolvedAnnotationImage(
      bytes: await widget.document.readPage(widget.note.pageIndex!),
      quality: AnnotationImageQuality.original,
    ),
  );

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
          child: Text(snapshot.hasError ? '选区预览暂不可用，仍可重试保存' : '正在加载选区…'),
        );
      },
    ),
  );
}
