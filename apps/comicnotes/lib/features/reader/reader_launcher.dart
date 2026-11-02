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
import '../notes/notes_gallery.dart' show notePageIndex;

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
      catalog.saveDocumentPages(entry.document.id, document.documentPages);
      if (!context.mounted) return;
      final stableIndex = document.documentPages.indexWhere(
        (p) => p.id == entry.progress?.pageId,
      );
      final targetIndex = targetPageId == null
          ? null
          : document.documentPages.indexWhere((p) => p.id == targetPageId);
      if (targetIndex != null && targetIndex < 0) {
        throw const ReaderSourceUnavailable('摘录对应的稳定页面已不可用，未跳到其他页。请检查原文件版本。');
      }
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
        final index = annotation.pageIndex;
        if (index != null &&
            index >= 0 &&
            index < document.pageCount &&
            annotation.pageId.value == 'legacy-$index') {
          final resolved = Annotation(
            id: annotation.id,
            documentId: annotation.documentId,
            pageId: document.pageAt(index).id,
            publicationId: annotation.publicationId,
            pageIndex: index,
            kind: annotation.kind,
            body: annotation.body,
            createdAt: annotation.createdAt,
            updatedAt: annotation.updatedAt,
            region: annotation.region,
            style: annotation.style,
            tags: annotation.tags,
            coordinateSpaceVersion: annotation.coordinateSpaceVersion,
          );
          annotationStore.save(resolved);
          annotations.add(resolved);
        } else {
          annotations.add(annotation);
        }
      }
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
              sourceAnnotation: targetAnnotation,
              lookupOnly: lookupOnly,
              onContinueReading: (pageIndex) {
                recordProgress = true;
                saveProgress(pageIndex);
              },
              annotations: annotations,
              createAnnotation: (pageIndex, pageId, region, kind) =>
                  _createAnnotation(entry, pageIndex, pageId, region, kind),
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
  ) {
    final now = DateTime.now().toUtc();
    return Annotation(
      id: 'annotation-${now.microsecondsSinceEpoch}',
      documentId: entry.document.id,
      pageId: pageId,
      publicationId: entry.publication.id,
      pageIndex: pageIndex,
      kind: kind,
      body: '',
      region: region,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> _saveAnnotation(
    LibraryEntry entry,
    Annotation note,
    ComicDocument document,
  ) async {
    await NoteService(annotationStore).save(
      note,
      prepareAttachment:
          attachments == null || note.kind == AnnotationKind.bookmark
          ? null
          : (note) async {
              await attachments!.save(
                note,
                ResolvedAnnotationImage(
                  bytes: await document.readPage(note.pageIndex!),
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
                    'pageIndex': note.pageIndex,
                  },
                ),
              );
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
