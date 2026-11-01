import 'dart:io';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../offline/offline_actions.dart';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import '../reader/reader_launcher.dart';
import '../sources/sources_controller.dart';
import '../sources/sources_screen.dart';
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
    required this.openDocument,
    this.sources,
    this.offline,
    this.onAccounts,
  }) : annotationStore = annotationStore ?? MemoryAnnotationStore();

  final VoidCallback? onAccounts;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String? documentsDirectory;
  final Future<String?> Function()? selectCbzPath;
  final Future<ImportedComicDocument> Function(String, String, DocumentId)?
  importCbz;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final SourcesController? sources;
  final OfflineCoordinator? offline;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final LibraryCatalog _catalog = widget.catalog;
  String _filter = 'All titles';
  int _navigation = 0;

  void _selectSection(String value) {
    // Navigation intent is synchronous; disposal happens in a later frame.
    ++_navigation;
    if (_filter == 'Sources') widget.sources?.leave();
    setState(() => _filter = value);
  }

  @override
  Widget build(BuildContext context) {
    final navigation = _navigation;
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
    final visibleIds = entries
        .map((e) => (e.publication.id, e.document.id))
        .toSet();
    final visibleSeries = _catalog.seriesSummaries
        .map(
          (summary) => SeriesSummary(
            series: summary.series,
            publications: summary.publications
                .where(
                  (e) => visibleIds.contains((e.publication.id, e.document.id)),
                )
                .toList(),
            documents: summary.documents
                .where(
                  (e) => visibleIds.contains((e.publication.id, e.document.id)),
                )
                .toList(),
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
            onSelected: _selectSection,
            onSources: widget.sources == null
                ? null
                : () => _selectSection('Sources'),
            onAccounts: widget.onAccounts,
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
            child: _filter == 'Sources' && widget.sources != null
                ? SourcesScreen(
                    controller: widget.sources!,
                    onAccounts: widget.onAccounts,
                    onShow: (entry) {
                      if (!mounted ||
                          navigation != _navigation ||
                          _filter != 'Sources') {
                        return;
                      }
                      _selectSection('All titles');
                      final summary = _catalog.seriesSummaries.firstWhere(
                        (s) => s.series.id == entry.series.id,
                      );
                      _showSeries(summary);
                    },
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _LibraryHeader(
                        count: visibleSeries.length,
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
    final navigation = ++_navigation;
    final selected = await Navigator.of(context).push<LibraryEntry>(
      PageRouteBuilder<LibraryEntry>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, animation, secondaryAnimation) =>
            _SeriesDetailScreen(
              summary: summary,
              offline: widget.offline,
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
    if (selected != null && mounted && navigation == _navigation) {
      await _openEntry(selected);
    }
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
    _selectSection('shelf:${shelf.id.value}');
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
    _selectSection('All titles');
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
            locator: SourceLocator(documentPath),
            kind: DocumentReplicaKind.managedLocal,
            updatedAt: now,
          ),
        ),
      );
      if (!mounted) return;
      _selectSection('All titles');
      _showMessage('Imported $pageCount pages');
    } on ComicDocumentException catch (error) {
      _showMessage(error.message);
    } on FileSystemException catch (error) {
      _showMessage('Could not copy the CBZ: ${error.message}');
    } catch (error) {
      _showMessage('Could not import the CBZ. Please retry.');
    }
  }

  Future<void> _openEntry(LibraryEntry entry) async {
    final navigation = ++_navigation;
    await ReaderLauncher(
      catalog: _catalog,
      annotationStore: widget.annotationStore,
      openDocument: widget.openDocument,
    ).open(
      context,
      entry.document.id,
      isCurrent: () => mounted && navigation == _navigation,
    );
    if (mounted) setState(() {});
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _LibraryRail extends StatelessWidget {
  const _LibraryRail({
    this.onSources,
    this.onAccounts,
    required this.selected,
    required this.onSelected,
    required this.onAdd,
    required this.onImport,
    required this.shelves,
    required this.onCreateShelf,
    required this.onDeleteShelf,
  });

  final VoidCallback? onSources, onAccounts;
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
    return CNSidebar(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 31,
                height: 36,
                decoration: const BoxDecoration(
                  color: CNColors.accent,
                  borderRadius: CNRadius.control,
                ),
                child: const Icon(
                  Icons.bookmark,
                  size: 19,
                  color: CNColors.canvas,
                ),
              ),
              const SizedBox(width: 11),
              const Expanded(
                child: Text(
                  'ComicNotes',
                  overflow: TextOverflow.ellipsis,
                  style: CNTypography.title,
                ),
              ),
            ],
          ),
          const SizedBox(height: CNSpace.lg),
          CNSidebarSection(
            title: 'LIBRARY',
            children: [
              for (final section in sections)
                CNSidebarItem(
                  label: section,
                  icon: switch (section) {
                    'In progress' => Icons.menu_book_outlined,
                    'Unread' => Icons.fiber_new_outlined,
                    _ => Icons.grid_view_rounded,
                  },
                  selected: selected == section,
                  onTap: () => onSelected(section),
                ),
            ],
          ),
          if (onSources != null)
            CNSidebarItem(
              label: 'Sources',
              icon: Icons.cloud_outlined,
              selected: selected == 'Sources',
              onTap: onSources!,
            ),
          if (onAccounts != null)
            CNSidebarItem(
              label: '来源账号',
              icon: Icons.manage_accounts,
              selected: false,
              onTap: onAccounts!,
            ),
          if (shelves.isNotEmpty) ...[
            CNSidebarSection(
              title: 'SHELVES',
              children: [
                for (final shelf in shelves)
                  CNSidebarItem(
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
            ),
          ],
          TextButton.icon(
            onPressed: onCreateShelf,
            icon: const Icon(Icons.create_new_folder_outlined, size: 17),
            label: const Text('New shelf'),
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              foregroundColor: CNColors.textSecondary,
            ),
          ),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add publication'),
            style: OutlinedButton.styleFrom(
              foregroundColor: CNColors.textPrimary,
              side: const BorderSide(color: CNColors.separatorStrong),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: CNRadius.control),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: onImport,
            icon: const Icon(Icons.file_open_outlined, size: 17),
            label: const Text('Import CBZ'),
            style: TextButton.styleFrom(
              foregroundColor: CNColors.textSecondary,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            ),
          ),
        ],
      ),
    );
  }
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
  Widget build(BuildContext context) => CNToolbar(
    title: 'Library',
    subtitle: '$count Series',
    actions: [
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
  );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onAdd, required this.onImport});

  final VoidCallback onAdd;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) => CNEmptyState(
    icon: const Icon(
      Icons.auto_stories_outlined,
      size: 38,
      color: CNColors.accent,
    ),
    title: 'Your reading shelf starts here',
    description:
        'Add a publication to keep its details and reading progress together.',
    primaryAction: FilledButton.icon(
      onPressed: onAdd,
      icon: const Icon(Icons.add, size: 18),
      label: const Text('Add publication'),
    ),
    secondaryAction: OutlinedButton.icon(
      onPressed: onImport,
      icon: const Icon(Icons.file_open_outlined, size: 18),
      label: const Text('Import CBZ'),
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
      final columns = ((constraints.maxWidth - 56) / CNLayout.posterMinWidth)
          .floor()
          .clamp(1, 8);
      final cardWidth =
          ((constraints.maxWidth -
                      CNLayout.contentPadding * 2 -
                      CNSpace.lg * (columns - 1)) /
                  columns)
              .clamp(0, CNLayout.posterMaxWidth);
      final boundedCardWidth = cardWidth.toDouble();
      return GridView.builder(
        padding: const EdgeInsets.all(CNLayout.contentPadding),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: CNSpace.lg,
          mainAxisSpacing: CNSpace.xl,
          mainAxisExtent: boundedCardWidth / CNLayout.posterAspectRatio + 152,
        ),
        itemCount: series.length,
        itemBuilder: (context, index) => Center(
          child: SizedBox(
            width: boundedCardWidth,
            child: _PublicationTile(
              summary: series[index],
              onOpen: () => onOpen(series[index]),
            ),
          ),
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
    final progress = summary.lastRead?.progress;
    return CNPosterCard(
      title: summary.series.title,
      subtitle:
          '${summary.publicationCount} ${summary.publicationCount == 1 ? 'publication' : 'publications'} · ${summary.unreadCount} unread',
      progress: summary.progress,
      progressLabel: progress == null
          ? summary.publicationCount == 1
                ? '${primary.document.pageCount} pages · unread'
                : 'Not started'
          : 'Page ${progress.pageIndex + 1} of ${summary.lastRead!.document.pageCount}',
      status: summary.unreadCount > 0 ? 'Unread' : null,
      placeholderSeed: summary.series.id.value,
      semanticLabel:
          '${summary.series.title}, ${summary.publicationCount} publications',
      onTap: onOpen,
    );
  }
}

class _SeriesDetailScreen extends StatelessWidget {
  final OfflineCoordinator? offline;
  const _SeriesDetailScreen({
    this.offline,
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
      body: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: constraints.maxWidth.clamp(0, CNLayout.detailMaxWidth),
            height: constraints.maxHeight,
            child: ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CNLayout.contentPadding,
                    CNSpace.xl,
                    CNLayout.contentPadding,
                    CNSpace.sm,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 150,
                        child: AspectRatio(
                          aspectRatio: CNLayout.posterAspectRatio,
                          child: CNPosterPlaceholder(
                            title: summary.series.title,
                            seed: summary.series.id.value,
                            showTitle: false,
                          ),
                        ),
                      ),
                      const SizedBox(width: CNSpace.xl),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              summary.series.title,
                              style: CNTypography.display,
                            ),
                            if (summary.series.author != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                summary.series.author!,
                                style: CNTypography.bodySecondary,
                              ),
                            ],
                            if (summary.series.description != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                summary.series.description!,
                                style: CNTypography.body,
                              ),
                            ],
                            const SizedBox(height: 14),
                            Text(
                              '${summary.publicationCount} publications · ${summary.unreadCount} unread',
                              style: CNTypography.bodySecondary,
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
                for (final entry in documents) ...[
                  CNMediaRow(
                    title: entry.document.title ?? entry.publication.title,
                    subtitle:
                        summary.documents
                                .where(
                                  (document) =>
                                      document.publication.id ==
                                      entry.publication.id,
                                )
                                .length >
                            1
                        ? entry.publication.title
                        : null,
                    metadata: entry.progress == null
                        ? '${entry.document.pageCount} pages · unread'
                        : 'Page ${entry.progress!.pageIndex + 1} of ${entry.document.pageCount}',
                    status: entry.document.format.name.toUpperCase(),
                    onTap: () => onOpen(entry),
                  ),
                  if (offline != null)
                    OfflineActions(
                      key: ValueKey(entry.document.id),
                      coordinator: offline!,
                      documentId: entry.document.id,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryHeaderLabel extends StatelessWidget {
  const _LibraryHeaderLabel(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      CNLayout.contentPadding,
      CNSpace.xl,
      CNLayout.contentPadding,
      CNSpace.xs,
    ),
    child: Text(label, style: CNTypography.title),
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
