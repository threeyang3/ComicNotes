import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

class LibraryScreen extends StatefulWidget {
  LibraryScreen({
    super.key,
    required this.catalog,
    AnnotationStore? annotationStore,
    this.documentsDirectory,
    this.selectCbzPath,
    this.importCbz,
    this.openDocument,
  }) : annotationStore = annotationStore ?? MemoryAnnotationStore();

  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String? documentsDirectory;
  final Future<String?> Function()? selectCbzPath;
  final Future<ImportedComicDocument> Function(String, String, DocumentId)?
  importCbz;
  final Future<ComicDocument> Function(
    String,
    DocumentId,
    List<DocumentPage>,
    String?,
  )?
  openDocument;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final LibraryCatalog _catalog = widget.catalog;
  String _filter = 'All titles';

  @override
  Widget build(BuildContext context) {
    Shelf? selectedShelf;
    for (final shelf in _catalog.shelves) {
      if ('shelf:${shelf.id.value}' == _filter) selectedShelf = shelf;
    }
    final shelfSeriesIds = selectedShelf == null
        ? const <SeriesId>{}
        : _catalog
              .seriesOnShelf(selectedShelf.id)
              .map((series) => series.id)
              .toSet();
    final entries = _catalog.entries.where((entry) {
      if (_filter == 'In progress') return entry.progress != null;
      if (_filter == 'Unread') return entry.progress == null;
      if (selectedShelf != null) {
        return shelfSeriesIds.contains(entry.series.id);
      }
      return true;
    }).toList();
    final visibleSeries = _catalog.seriesSummaries
        .map(
          (summary) => SeriesSummary(
            series: summary.series,
            publications: summary.publications.where(entries.contains).toList(),
            documents: summary.documents.where(entries.contains).toList(),
            lastRead: summary.lastRead,
          ),
        )
        .where((summary) => summary.publications.isNotEmpty)
        .toList();

    return Scaffold(
      body: Row(
        children: [
          _LibraryRail(
            selected: _filter,
            onSelected: (value) => setState(() => _filter = value),
            onAdd: _addPublication,
            onImport: _importCbz,
            shelves: _catalog.shelves,
            onCreateShelf: _createShelf,
            onDeleteShelf: (shelf) {
              _catalog.deleteShelf(shelf.id);
              setState(() {
                if (_filter == 'shelf:${shelf.id.value}') {
                  _filter = 'All titles';
                }
              });
            },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _LibraryHeader(
                  count: _catalog.entries.length,
                  onAdd: _addPublication,
                  onImport: _importCbz,
                ),
                Expanded(
                  child: entries.isEmpty
                      ? _EmptyLibrary(
                          onAdd: _addPublication,
                          onImport: _importCbz,
                        )
                      : _PublicationGrid(
                          series: visibleSeries,
                          onOpen: _showSeries,
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSeries(SeriesSummary summary) async {
    final selected = await Navigator.of(context).push<LibraryEntry>(
      PageRouteBuilder<LibraryEntry>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, animation, secondaryAnimation) =>
            _SeriesDetailScreen(
              summary: summary,
              onOpen: (entry) => Navigator.of(context).pop(entry),
              onContinue: summary.lastRead == null
                  ? null
                  : () => Navigator.of(context).pop(summary.lastRead),
              shelves: _catalog.shelves,
              seriesShelves: [
                for (final shelf in _catalog.shelves)
                  if (_catalog
                      .seriesOnShelf(shelf.id)
                      .any((series) => series.id == summary.series.id))
                    shelf.id,
              ],
              onShelvesChanged: (selected) {
                for (final shelf in _catalog.shelves) {
                  _catalog.setSeriesOnShelf(
                    shelf.id,
                    summary.series.id,
                    selected.contains(shelf.id),
                  );
                }
              },
            ),
      ),
    );
    if (selected != null && mounted) await _openEntry(selected);
    if (mounted) setState(() {});
  }

  Future<void> _createShelf() async {
    final formKey = GlobalKey<FormState>();
    var title = '';
    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('New shelf'),
          content: Form(
            key: formKey,
            child: TextFormField(
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Shelf name'),
              onSaved: (value) => title = value?.trim() ?? '',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                formKey.currentState!.save();
                Navigator.pop(context);
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );
    if (title.isEmpty) return;
    final now = DateTime.now().toUtc();
    final shelf = Shelf(
      id: ShelfId('shelf-${now.microsecondsSinceEpoch}'),
      title: title,
      createdAt: now,
    );
    _catalog.saveShelf(shelf);
    setState(() => _filter = 'shelf:${shelf.id.value}');
  }

  Future<void> _addPublication() async {
    final values = await showDialog<_PublicationDraft>(
      context: context,
      builder: (_) => const _AddPublicationDialog(),
    );
    if (values == null) return;

    final now = DateTime.now().toUtc();
    final matchingEntries = _catalog.entries.where(
      (entry) =>
          entry.series.title.toLowerCase() == values.series.toLowerCase(),
    );
    final series = matchingEntries.isEmpty
        ? Series(
            id: SeriesId('series-${now.microsecondsSinceEpoch}'),
            title: values.series,
            author: values.author.isEmpty ? null : values.author,
          )
        : matchingEntries.first.series;
    final publicationId = PublicationId(
      'publication-${now.microsecondsSinceEpoch}',
    );
    _catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: publicationId,
          seriesId: series.id,
          title: values.title,
        ),
        document: Document(
          id: DocumentId('document-${now.microsecondsSinceEpoch}'),
          format: values.format,
          title: values.title,
          pageCount: values.pageCount,
          createdAt: now,
        ),
      ),
    );
    setState(() => _filter = 'All titles');
  }

  Future<void> _importCbz() async {
    final selectedPath = widget.selectCbzPath == null
        ? (await openFile(
            acceptedTypeGroups: const [
              XTypeGroup(label: 'Comic archive', extensions: ['cbz']),
            ],
          ))?.path
        : await widget.selectCbzPath!();
    if (selectedPath == null || !mounted) return;
    final managedDirectory = widget.documentsDirectory;
    if (managedDirectory == null) {
      _showMessage('Import storage is not configured for this preview');
      return;
    }
    try {
      final documentId = _catalog.allocateDocumentId();
      final imported = widget.importCbz == null
          ? await CbzDocument.importCopy(
              selectedPath,
              managedDirectory,
              id: documentId,
            )
          : await widget.importCbz!(selectedPath, managedDirectory, documentId);
      final document = imported.document;
      if (document.id != documentId) {
        await document.close();
        throw StateError('Imported document identity does not match Catalog');
      }
      final now = DateTime.now().toUtc();
      final basename = p.basenameWithoutExtension(selectedPath);
      final existing = _catalog.entries.where(
        (entry) =>
            entry.series.title.trim().toLowerCase() ==
            basename.trim().toLowerCase(),
      );
      final series = existing.isEmpty
          ? Series(
              id: SeriesId('series-${now.microsecondsSinceEpoch}'),
              title: basename,
            )
          : existing.first.series;
      final pageCount = document.pages.length;
      final documentPath = imported.replicaLocation;
      await document.close();
      final publication = Publication(
        id: PublicationId('publication-${now.microsecondsSinceEpoch}'),
        seriesId: series.id,
        title: basename,
      );
      final documentPages = document.documentPages;
      final documentFingerprint = document.fingerprint;
      _catalog.add(
        LibraryEntry(
          series: series,
          publication: publication,
          document: Document(
            id: documentId,
            format: DocumentFormat.cbz,
            title: basename,
            pageCount: pageCount,
            fingerprint: documentFingerprint,
            pages: documentPages,
            createdAt: now,
          ),
          documentPages: documentPages,
          replica: DocumentReplica(
            id: DocumentReplicaId('replica-${now.microsecondsSinceEpoch}'),
            documentId: documentId,
            sourceId: const SourceId('local'),
            location: documentPath,
            kind: DocumentReplicaKind.managedLocal,
            updatedAt: now,
          ),
        ),
      );
      setState(() => _filter = 'All titles');
      _showMessage('Imported $pageCount pages');
    } on ComicDocumentException catch (error) {
      _showMessage(error.message);
    } on FileSystemException catch (error) {
      _showMessage('Could not copy the CBZ: ${error.message}');
    } catch (error) {
      _showMessage('Could not import the CBZ: $error');
    }
  }

  Future<void> _openEntry(LibraryEntry entry) async {
    final replica = entry.replica;
    if (replica == null || entry.document.format != DocumentFormat.cbz) {
      _advanceProgress(entry);
      return;
    }
    try {
      final document = widget.openDocument == null
          ? await CbzDocument.open(
              replica.location,
              id: entry.document.id,
              pageMap: _catalog.pagesForDocument(entry.document.id),
              expectedFingerprint: entry.document.fingerprint,
            )
          : await widget.openDocument!(
              replica.location,
              entry.document.id,
              _catalog.pagesForDocument(entry.document.id),
              entry.document.fingerprint,
            );
      if (document.id != entry.document.id) {
        await document.close();
        throw StateError('Opened document identity does not match Catalog');
      }
      _catalog.saveDocumentPages(entry.document.id, document.documentPages);
      if (!mounted) return;
      final page = (entry.progress?.pageIndex ?? 0)
          .clamp(0, document.pageCount - 1)
          .toInt();
      final storedAnnotations = widget.annotationStore.forDocument(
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
          widget.annotationStore.save(resolved);
          annotations.add(resolved);
        } else {
          annotations.add(annotation);
        }
      }
      if (entry.progress case final progress? when progress.pageId == null) {
        _catalog.updateProgress(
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
          builder: (_) => ComicReaderScreen(
            document: document,
            initialPage: page,
            annotations: annotations,
            onRegionCreated: (pageIndex, pageId, region) =>
                _createAnnotation(entry, pageIndex, pageId, region),
            onPageChanged: (pageIndex) {
              _catalog.updateProgress(
                DocumentProgress(
                  documentId: entry.document.id,
                  pageId: document.pageAt(pageIndex).id,
                  pageIndex: pageIndex,
                  updatedAt: DateTime.now().toUtc(),
                ),
              );
            },
          ),
        ),
      );
      if (mounted) setState(() {});
    } on ComicDocumentException catch (error) {
      _showMessage(error.message);
    }
  }

  Future<Annotation?> _createAnnotation(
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
    widget.annotationStore.save(annotation);
    return annotation;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _advanceProgress(LibraryEntry entry) {
    final nextPage = (entry.progress?.pageIndex ?? -1) + 1;
    _catalog.updateProgress(
      DocumentProgress(
        documentId: entry.document.id,
        pageId: null,
        pageIndex: nextPage.clamp(0, entry.document.pageCount - 1),
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    setState(() {});
  }
}

class _LibraryRail extends StatelessWidget {
  const _LibraryRail({
    required this.selected,
    required this.onSelected,
    required this.onAdd,
    required this.onImport,
    required this.shelves,
    required this.onCreateShelf,
    required this.onDeleteShelf,
  });

  final String selected;
  final ValueChanged<String> onSelected;
  final VoidCallback onAdd;
  final VoidCallback onImport;
  final List<Shelf> shelves;
  final VoidCallback onCreateShelf;
  final ValueChanged<Shelf> onDeleteShelf;

  @override
  Widget build(BuildContext context) {
    const sections = ['All titles', 'In progress', 'Unread'];
    return Container(
      width: 228,
      decoration: const BoxDecoration(
        color: Color(0xFF171A1C),
        border: Border(right: BorderSide(color: Color(0xFF303639))),
      ),
      padding: const EdgeInsets.fromLTRB(18, 27, 14, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 31,
                height: 36,
                decoration: BoxDecoration(
                  color: ComicNotesTheme.red,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Icon(
                  Icons.bookmark,
                  size: 19,
                  color: Color(0xFFFFF9F2),
                ),
              ),
              const SizedBox(width: 11),
              const Expanded(
                child: Text(
                  'ComicNotes',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 34),
          const Padding(
            padding: EdgeInsets.only(left: 10, bottom: 8),
            child: Text(
              'LIBRARY',
              style: TextStyle(
                color: Color(0xFF859093),
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ),
          for (final section in sections)
            _RailItem(
              label: section,
              icon: switch (section) {
                'In progress' => Icons.menu_book_outlined,
                'Unread' => Icons.fiber_new_outlined,
                _ => Icons.grid_view_rounded,
              },
              selected: selected == section,
              onTap: () => onSelected(section),
            ),
          if (shelves.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.only(left: 10, top: 18, bottom: 8),
              child: Text(
                'SHELVES',
                style: TextStyle(
                  color: Color(0xFF859093),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
            ),
            for (final shelf in shelves)
              _RailItem(
                label: shelf.title,
                icon: Icons.bookmarks_outlined,
                selected: selected == 'shelf:${shelf.id.value}',
                onTap: () => onSelected('shelf:${shelf.id.value}'),
                trailing: IconButton(
                  tooltip: 'Delete shelf',
                  onPressed: () => onDeleteShelf(shelf),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
          TextButton.icon(
            onPressed: onCreateShelf,
            icon: const Icon(Icons.create_new_folder_outlined, size: 17),
            label: const Text('New shelf'),
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              foregroundColor: const Color(0xFFB6C7C1),
            ),
          ),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add publication'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFE8ECE9),
              side: const BorderSide(color: Color(0xFF4A5558)),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: onImport,
            icon: const Icon(Icons.file_open_outlined, size: 17),
            label: const Text('Import CBZ'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFB6C7C1),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: ListTile(
      dense: true,
      minLeadingWidth: 24,
      visualDensity: const VisualDensity(vertical: -2),
      selected: selected,
      selectedTileColor: const Color(0xFF293235),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      leading: Icon(
        icon,
        size: 18,
        color: selected ? ComicNotesTheme.mint : const Color(0xFF9AA4A5),
      ),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          color: selected ? const Color(0xFFF0F2EF) : const Color(0xFFB7BFBE),
        ),
      ),
      onTap: onTap,
      trailing: trailing,
    ),
  );
}

class _LibraryHeader extends StatelessWidget {
  const _LibraryHeader({
    required this.count,
    required this.onAdd,
    required this.onImport,
  });

  final int count;
  final VoidCallback onAdd;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) => Container(
    height: 88,
    padding: const EdgeInsets.symmetric(horizontal: 34),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Color(0xFF303639))),
    ),
    child: Row(
      children: [
        const Text(
          'Library',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 12),
        Text(
          '$count ${count == 1 ? 'title' : 'titles'}',
          style: const TextStyle(color: Color(0xFF929C9C), fontSize: 13),
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Add publication',
          onPressed: onAdd,
          icon: const Icon(Icons.add_box_outlined),
        ),
        IconButton(
          tooltip: 'Import CBZ',
          onPressed: onImport,
          icon: const Icon(Icons.file_open_outlined),
        ),
      ],
    ),
  );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onAdd, required this.onImport});

  final VoidCallback onAdd;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.auto_stories_outlined,
            size: 38,
            color: ComicNotesTheme.mint,
          ),
          const SizedBox(height: 18),
          const Text(
            'Your reading shelf starts here',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          const Text(
            'Add a publication to keep its details and reading progress together.',
            textAlign: TextAlign.center,
            style: TextStyle(
              height: 1.5,
              color: Color(0xFF9DA7A6),
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: onImport,
            icon: const Icon(Icons.file_open_outlined, size: 18),
            label: const Text('Import CBZ'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add publication'),
          ),
        ],
      ),
    ),
  );
}

class _PublicationGrid extends StatelessWidget {
  const _PublicationGrid({required this.series, required this.onOpen});

  final List<SeriesSummary> series;
  final ValueChanged<SeriesSummary> onOpen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = ((constraints.maxWidth - 68) / 220).floor().clamp(1, 7);
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(34, 28, 34, 36),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 22,
          mainAxisSpacing: 26,
          childAspectRatio: .72,
        ),
        itemCount: series.length,
        itemBuilder: (context, index) => _PublicationTile(
          summary: series[index],
          onOpen: () => onOpen(series[index]),
        ),
      );
    },
  );
}

class _PublicationTile extends StatelessWidget {
  const _PublicationTile({required this.summary, required this.onOpen});

  final SeriesSummary summary;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final primary = summary.publications.first;
    final color =
        ComicNotesTheme.coverColors[summary.series.title.hashCode.abs() %
            ComicNotesTheme.coverColors.length];
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${summary.publicationCount} ${summary.publicationCount == 1 ? 'publication' : 'publications'}',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    summary.series.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    primary.publication.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            primary.publication.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 3),
          Text(
            summary.publicationCount == 1 && primary.progress == null
                ? '${primary.document.pageCount} pages · unread'
                : '${summary.unreadCount} unread · ${summary.publicationCount} total',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFF9DA7A6), fontSize: 11),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              minHeight: 3,
              value: summary.progress,
              backgroundColor: const Color(0xFF353C3E),
              color: ComicNotesTheme.mint,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            summary.lastRead == null
                ? 'Not started'
                : summary.publicationCount == 1
                ? 'Page ${summary.lastRead!.progress!.pageIndex + 1} of ${summary.lastRead!.document.pageCount}'
                : 'Continue ${summary.lastRead!.publication.title}',
            style: const TextStyle(color: Color(0xFF9DA7A6), fontSize: 10),
          ),
        ],
      ),
    );
  }
}

class _SeriesDetailScreen extends StatelessWidget {
  const _SeriesDetailScreen({
    required this.summary,
    required this.onOpen,
    this.onContinue,
    required this.shelves,
    required this.seriesShelves,
    required this.onShelvesChanged,
  });

  final SeriesSummary summary;
  final ValueChanged<LibraryEntry> onOpen;
  final VoidCallback? onContinue;
  final List<Shelf> shelves;
  final List<ShelfId> seriesShelves;
  final ValueChanged<Set<ShelfId>> onShelvesChanged;

  @override
  Widget build(BuildContext context) {
    final documents = [...summary.documents]
      ..sort((a, b) {
        final publicationOrder = a.publication.sortOrder.compareTo(
          b.publication.sortOrder,
        );
        if (publicationOrder != 0) return publicationOrder;
        return (a.document.title ?? a.publication.title).compareTo(
          b.document.title ?? b.publication.title,
        );
      });
    final selectedShelves = seriesShelves.toSet();
    return Scaffold(
      appBar: AppBar(title: Text(summary.series.title)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 150,
                  height: 205,
                  alignment: Alignment.bottomLeft,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color:
                        ComicNotesTheme.coverColors[summary
                                .series
                                .title
                                .hashCode
                                .abs() %
                            ComicNotesTheme.coverColors.length],
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    summary.series.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        summary.series.title,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (summary.series.author != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          summary.series.author!,
                          style: const TextStyle(color: Color(0xFF9DA7A6)),
                        ),
                      ],
                      if (summary.series.description != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          summary.series.description!,
                          style: const TextStyle(height: 1.45),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Text(
                        '${summary.publicationCount} publications · ${summary.unreadCount} unread',
                        style: const TextStyle(color: Color(0xFF9DA7A6)),
                      ),
                      if (onContinue != null) ...[
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: onContinue,
                          icon: const Icon(Icons.play_arrow),
                          label: Text(
                            'Continue ${summary.lastRead!.publication.title}',
                          ),
                        ),
                      ],
                      if (shelves.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        StatefulBuilder(
                          builder: (context, setState) {
                            return Wrap(
                              spacing: 8,
                              children: [
                                for (final shelf in shelves)
                                  FilterChip(
                                    label: Text(shelf.title),
                                    selected: selectedShelves.contains(
                                      shelf.id,
                                    ),
                                    onSelected: (value) {
                                      if (value) {
                                        selectedShelves.add(shelf.id);
                                      } else {
                                        selectedShelves.remove(shelf.id);
                                      }
                                      onShelvesChanged(selectedShelves);
                                      setState(() {});
                                    },
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const _LibraryHeaderLabel('Publications'),
          for (final entry in documents)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 28),
              title: Text(entry.document.title ?? entry.publication.title),
              subtitle: Text(
                summary.documents
                            .where(
                              (document) =>
                                  document.publication.id ==
                                  entry.publication.id,
                            )
                            .length >
                        1
                    ? '${entry.publication.title} · ${entry.progress == null ? '${entry.document.pageCount} pages · unread' : 'Page ${entry.progress!.pageIndex + 1} of ${entry.document.pageCount}'}'
                    : entry.progress == null
                    ? '${entry.document.pageCount} pages · unread'
                    : 'Page ${entry.progress!.pageIndex + 1} of ${entry.document.pageCount}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onOpen(entry),
            ),
        ],
      ),
    );
  }
}

class _LibraryHeaderLabel extends StatelessWidget {
  const _LibraryHeaderLabel(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 24, 28, 8),
    child: Text(
      label,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
  );
}

class _PublicationDraft {
  const _PublicationDraft({
    required this.series,
    required this.title,
    required this.author,
    required this.pageCount,
    required this.format,
  });

  final String series;
  final String title;
  final String author;
  final int pageCount;
  final DocumentFormat format;
}

class _AddPublicationDialog extends StatefulWidget {
  const _AddPublicationDialog();

  @override
  State<_AddPublicationDialog> createState() => _AddPublicationDialogState();
}

class _AddPublicationDialogState extends State<_AddPublicationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _series = TextEditingController();
  final _title = TextEditingController();
  final _author = TextEditingController();
  final _pages = TextEditingController(text: '1');
  DocumentFormat _format = DocumentFormat.cbz;

  @override
  void dispose() {
    _series.dispose();
    _title.dispose();
    _author.dispose();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add publication'),
    content: SizedBox(
      width: 390,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_series, 'Series'),
            const SizedBox(height: 12),
            _field(_title, 'Publication title'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _field(_author, 'Author (optional)', required: false),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 98,
                  child: _field(_pages, 'Pages', number: true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<DocumentFormat>(
              initialValue: _format,
              decoration: const InputDecoration(labelText: 'Format'),
              items: DocumentFormat.values
                  .map(
                    (format) => DropdownMenuItem(
                      value: format,
                      child: Text(format.name.toUpperCase()),
                    ),
                  )
                  .toList(),
              onChanged: (format) => setState(() => _format = format!),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Add to library')),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = true,
    bool number = false,
  }) => TextFormField(
    controller: controller,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      if (required && (value == null || value.trim().isEmpty)) {
        return 'Required';
      }
      if (number && (int.tryParse(value ?? '') ?? 0) < 1) {
        return 'Enter 1 or more';
      }
      return null;
    },
  );

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      _PublicationDraft(
        series: _series.text.trim(),
        title: _title.text.trim(),
        author: _author.text.trim(),
        pageCount: int.parse(_pages.text),
        format: _format,
      ),
    );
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

class ComicNotesTheme {
  static const red = Color(0xFFC34D3E);
  static const mint = CNColors.accent;
  static const coverColors = [
    Color(0xFF245C5A),
    Color(0xFF804F3C),
    Color(0xFF4F5C83),
    Color(0xFF8B6741),
    Color(0xFF486C58),
  ];

  static final dark = ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: const Color(0xFF202426),
    colorScheme: const ColorScheme.dark(
      primary: mint,
      onPrimary: Color(0xFF10221D),
      secondary: red,
      surface: Color(0xFF292F31),
      onSurface: Color(0xFFE9EDE9),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Color(0xFF202426),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(5)),
      ),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: Color(0xFF292F31)),
    useMaterial3: true,
  );
}
