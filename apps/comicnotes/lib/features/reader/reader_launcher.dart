import '../notes/note_attachments.dart';
import '../notes/note_export_service.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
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
  }) async {
    bool active() => context.mounted && (isCurrent?.call() ?? true);
    final entry = catalog.entries.where((e) => e.document.id == id).firstOrNull;
    if (entry == null) return;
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
      final page =
          (targetAnnotation != null
                  ? notePageIndex(document, targetAnnotation)
                  : stableIndex >= 0
                  ? stableIndex
                  : entry.progress?.pageIndex ?? 0)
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
      if (entry.progress case final progress? when progress.pageId == null) {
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
              annotations: annotations,
              onRegionCreated: (pageIndex, pageId, region) => _createAnnotation(
                context,
                entry,
                pageIndex,
                pageId,
                region,
                opened,
              ),
              onPageChanged: (pageIndex) {
                catalog.updateProgress(
                  DocumentProgress(
                    documentId: entry.document.id,
                    pageId: opened.pageAt(pageIndex).id,
                    pageIndex: pageIndex,
                    updatedAt: DateTime.now().toUtc(),
                  ),
                );
              },
            );
          },
        ),
      );
    } catch (error) {
      if (context.mounted && active()) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(sourceMessage(error))));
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
      );
    }
  }

  Future<Annotation?> _createAnnotation(
    BuildContext context,
    LibraryEntry entry,
    int pageIndex,
    PageId pageId,
    NormalizedRect region,
    ComicDocument document,
  ) async {
    final pendingBody = CNNativeGlass.available
        ? const MethodChannel('comicnotes/note-editor').invokeMethod<String>(
            'create',
            {'title': entry.series.title, 'page': pageIndex + 1},
          )
        : showDialog<String>(
            context: context,
            builder: (context) => const _AnnotationBodyDialog(),
          );
    final body = await pendingBody;
    if (body == null || body.trim().isEmpty) return null;
    final now = DateTime.now().toUtc();
    final annotation = Annotation(
      id: 'annotation-${now.microsecondsSinceEpoch}',
      documentId: entry.document.id,
      pageId: pageId,
      publicationId: entry.publication.id,
      pageIndex: pageIndex,
      kind: AnnotationKind.region,
      body: body.trim(),
      region: region,
      createdAt: now,
      updatedAt: now,
    );
    try {
      if (attachments != null) {
        await attachments!.save(
          annotation,
          ResolvedAnnotationImage(
            bytes: await document.readPage(pageIndex),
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
              'pageIndex': pageIndex,
            },
          ),
        );
      }
      annotationStore.save(annotation);
      return annotation;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('笔记未保存：无法保存图片或笔记，请检查存储空间后重试。')),
        );
      }
      return null;
    }
  }
}

class _AnnotationBodyDialog extends StatefulWidget {
  const _AnnotationBodyDialog();

  @override
  State<_AnnotationBodyDialog> createState() => _AnnotationBodyDialogState();
}

class _AnnotationBodyDialogState extends State<_AnnotationBodyDialog> {
  final _body = TextEditingController();

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    title: const Text(
      '添加笔记',
      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _body,
        onChanged: (_) => setState(() {}),
        autofocus: true,
        style: const TextStyle(fontSize: 14, height: 1.5),
        minLines: 4,
        maxLines: 8,
        decoration: const InputDecoration(hintText: '记录你对这一区域的想法'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _body.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _body.text),
        child: const Text('保存笔记'),
      ),
    ],
  );
}
