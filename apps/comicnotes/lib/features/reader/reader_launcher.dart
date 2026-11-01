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
  }) async {
    bool active() => context.mounted && (isCurrent?.call() ?? true);
    final entry = catalog.entries.where((e) => e.document.id == id).firstOrNull;
    if (entry == null) return;
    ComicDocument? document;
    var handedToReader = false;
    try {
      document = await openDocument(id);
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
    final body = await showDialog<String>(
      context: context,
      builder: (context) => const _AnnotationBodyDialog(),
    );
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
    title: const Text('Add note'),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _body,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        decoration: const InputDecoration(
          hintText: 'Write a note about this region',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _body.text),
        child: const Text('Save note'),
      ),
    ],
  );
}
