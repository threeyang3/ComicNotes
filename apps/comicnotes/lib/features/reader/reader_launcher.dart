import 'package:flutter/services.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import '../sources/source_errors.dart';

class ReaderLauncher {
  const ReaderLauncher({
    required this.catalog,
    required this.annotationStore,
    required this.openDocument,
  });
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  Future<void> open(
    BuildContext context,
    DocumentId id, {
    bool Function()? isCurrent,
    ValueChanged<bool>? onLoading,
  }) async {
    bool active() => context.mounted && (isCurrent?.call() ?? true);
    final entry = catalog.entries.where((e) => e.document.id == id).firstOrNull;
    if (entry == null) return;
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
          (stableIndex >= 0 ? stableIndex : entry.progress?.pageIndex ?? 0)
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
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) {
            handedToReader = true;
            return ComicReaderScreen(
              document: opened,
              title: entry.series.title,
              subtitle: entry.publication.title,
              initialPage: page,
              annotations: annotations,
              onRegionCreated: (pageIndex, pageId, region) =>
                  _createAnnotation(context, entry, pageIndex, pageId, region),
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
  }

  Future<Annotation?> _createAnnotation(
    BuildContext context,
    LibraryEntry entry,
    int pageIndex,
    PageId pageId,
    NormalizedRect region,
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
    annotationStore.save(annotation);
    return annotation;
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
