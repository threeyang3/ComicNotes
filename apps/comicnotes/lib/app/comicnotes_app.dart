import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../features/library/library_screen.dart';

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
  Widget build(BuildContext context) => MaterialApp(
    title: 'ComicNotes',
    debugShowCheckedModeBanner: false,
    theme: CNTheme.dark(),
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
