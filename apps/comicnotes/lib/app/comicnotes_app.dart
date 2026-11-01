import '../features/sources/remote_preparation_controller.dart';
import '../features/documents/local_document_factory.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import '../features/sources/sources_controller.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../features/library/library_screen.dart';
import '../features/accounts/account_model.dart';
import '../features/accounts/account_sheet.dart';

class ComicNotesApp extends StatelessWidget {
  ComicNotesApp({
    super.key,
    required this.catalog,
    AnnotationStore? annotationStore,
    this.documentsDirectory,
    this.selectCbzPath,
    this.importCbz,
    this.openDocument,
    this.accounts,
    this.sources,
    this.offline,
    this.preparations,
  }) : annotationStore = annotationStore ?? MemoryAnnotationStore();

  final AccountModel? accounts;
  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String? documentsDirectory;
  final Future<String?> Function()? selectCbzPath;
  final Future<ImportedComicDocument> Function(String, String, DocumentId)?
  importCbz;
  final Future<ComicDocument> Function(DocumentId)? openDocument;
  final SourcesController? sources;
  final OfflineCoordinator? offline;
  final RemotePreparationController? preparations;

  Future<ComicDocument> _open(DocumentId id) {
    if (openDocument != null) return openDocument!(id);
    final store = MemoryDocumentStore(
      documents: catalog.entries.map((e) => e.document),
      replicas: catalog.entries
          .map((e) => e.replica)
          .whereType<DocumentReplica>(),
    );
    return OpenDocumentUseCase(
      factory: const LocalDocumentFactory(),
      documents: store,
      replicas: store,
      pageMaps: catalog,
      sources: SourceRegistry([const LocalStorageSource()]),
    ).execute(id);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '漫笺',
    debugShowCheckedModeBanner: false,
    theme: CNTheme.light(),
    darkTheme: CNTheme.dark(),
    themeMode: ThemeMode.system,
    home: Builder(
      builder: (context) => LibraryScreen(
        onAccounts: accounts == null
            ? null
            : () => showDialog<void>(
                context: context,
                builder: (_) => AccountSheet(model: accounts!),
              ),
        catalog: catalog,
        annotationStore: annotationStore,
        documentsDirectory: documentsDirectory,
        selectCbzPath: selectCbzPath,
        importCbz: importCbz,
        openDocument: _open,
        sources: sources,
        offline: offline,
        preparations: preparations,
      ),
    ),
  );
}
