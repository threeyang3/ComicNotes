import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationSupportDirectory();
  final database = sqlite3.open('${directory.path}/comicnotes.sqlite');
  runApp(
    ComicNotesApp(
      catalog: SqliteLibraryCatalog(database),
      annotationStore: SqliteAnnotationStore(database),
      documentsDirectory: p.join(directory.path, 'documents'),
    ),
  );
}

class ComicNotesApp extends StatelessWidget {
  ComicNotesApp({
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
  final Future<ComicDocument> Function(String, String)? importCbz;
  final Future<ComicDocument> Function(String)? openDocument;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ComicNotes',
      debugShowCheckedModeBanner: false,
      theme: ComicNotesTheme.dark,
      home: LibraryScreen(
        catalog: catalog,
        annotationStore: annotationStore,
        documentsDirectory: documentsDirectory,
        selectCbzPath: selectCbzPath,
        importCbz: importCbz,
        openDocument: openDocument,
      ),
    );
  }
}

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
  final Future<ComicDocument> Function(String, String)? importCbz;
  final Future<ComicDocument> Function(String)? openDocument;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late final LibraryCatalog _catalog = widget.catalog;
  String _filter = 'All titles';

  @override
  Widget build(BuildContext context) {
    final entries = _catalog.entries.where((entry) {
      if (_filter == 'In progress') return entry.progress != null;
      if (_filter == 'Unread') return entry.progress == null;
      return true;
    }).toList();

    return Scaffold(
      body: Row(
        children: [
          _LibraryRail(
            selected: _filter,
            onSelected: (value) => setState(() => _filter = value),
            onAdd: _addPublication,
            onImport: _importCbz,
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
                      : _PublicationGrid(entries: entries, onOpen: _openEntry),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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
            id: EntityId('series-${now.microsecondsSinceEpoch}'),
            title: values.series,
            author: values.author.isEmpty ? null : values.author,
          )
        : matchingEntries.first.series;
    final publicationId = EntityId('publication-${now.microsecondsSinceEpoch}');
    _catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: publicationId,
          seriesId: series.id,
          title: values.title,
          format: values.format,
          pageCount: values.pageCount,
          importedAt: now,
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
      final document = await (widget.importCbz ?? CbzDocument.importCopy)(
        selectedPath,
        managedDirectory,
      );
      final now = DateTime.now().toUtc();
      final basename = p.basenameWithoutExtension(selectedPath);
      final series = Series(
        id: EntityId('series-${now.microsecondsSinceEpoch}'),
        title: basename,
      );
      final pageCount = document.pages.length;
      final documentPath = document.path;
      document.close();
      final publication = Publication(
        id: EntityId('publication-${now.microsecondsSinceEpoch}'),
        seriesId: series.id,
        title: basename,
        format: DocumentFormat.cbz,
        pageCount: pageCount,
        importedAt: now,
        filePath: documentPath,
      );
      _catalog.add(LibraryEntry(series: series, publication: publication));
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
    final filePath = entry.publication.filePath;
    if (filePath == null || entry.publication.format != DocumentFormat.cbz) {
      _advanceProgress(entry);
      return;
    }
    try {
      final document = await (widget.openDocument ?? CbzDocument.open)(
        filePath,
      );
      if (!mounted) return;
      final page = entry.progress?.pageIndex ?? 0;
      final annotations = widget.annotationStore.forPublication(
        entry.publication.id.value,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ComicReaderScreen(
            document: document,
            initialPage: page,
            annotations: annotations,
            onRegionCreated: (pageIndex, region) =>
                _createAnnotation(entry, pageIndex, region),
            onPageChanged: (pageIndex) {
              _catalog.updateProgress(
                ReadingProgress(
                  publicationId: entry.publication.id,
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
      publicationId: entry.publication.id.value,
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
      ReadingProgress(
        publicationId: entry.publication.id,
        pageIndex: nextPage.clamp(0, entry.publication.pageCount - 1),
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
  });

  final String selected;
  final ValueChanged<String> onSelected;
  final VoidCallback onAdd;
  final VoidCallback onImport;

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
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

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
  const _PublicationGrid({required this.entries, required this.onOpen});

  final List<LibraryEntry> entries;
  final ValueChanged<LibraryEntry> onOpen;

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
        itemCount: entries.length,
        itemBuilder: (context, index) => _PublicationTile(
          entry: entries[index],
          onOpen: () => onOpen(entries[index]),
        ),
      );
    },
  );
}

class _PublicationTile extends StatelessWidget {
  const _PublicationTile({required this.entry, required this.onOpen});

  final LibraryEntry entry;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final color =
        ComicNotesTheme.coverColors[entry.series.title.hashCode.abs() %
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
                    entry.publication.format.name.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    entry.series.title,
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
                    entry.publication.title,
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
            entry.publication.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 3),
          Text(
            entry.series.author ?? entry.publication.format.name.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFF9DA7A6), fontSize: 11),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              minHeight: 3,
              value: entry.progressFraction,
              backgroundColor: const Color(0xFF353C3E),
              color: ComicNotesTheme.mint,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            entry.progress == null
                ? '${entry.publication.pageCount} pages · unread'
                : 'Page ${entry.progress!.pageIndex + 1} of ${entry.publication.pageCount}',
            style: const TextStyle(color: Color(0xFF9DA7A6), fontSize: 10),
          ),
        ],
      ),
    );
  }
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
  static const mint = Color(0xFF63B69D);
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
