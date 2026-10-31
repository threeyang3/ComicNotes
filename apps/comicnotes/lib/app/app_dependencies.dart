import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

class AppDependencies {
  const AppDependencies({
    required this.catalog,
    required this.annotationStore,
    required this.documentsDirectory,
    required this.database,
    required this.openDocument,
  });

  final LibraryCatalog catalog;
  final AnnotationStore annotationStore;
  final String documentsDirectory;
  final Database database;
  final OpenDocumentUseCase openDocument;
}

Future<AppDependencies> openAppDependencies() async {
  final directory = await getApplicationSupportDirectory();
  final database = sqlite3.open(p.join(directory.path, 'comicnotes.sqlite'));
  final catalog = SqliteLibraryCatalog(database);
  final documents = SqliteDocumentStore(database);
  final sources = SourceRegistry([const LocalStorageSource()]);
  return AppDependencies(
    catalog: catalog,
    annotationStore: SqliteAnnotationStore(database),
    documentsDirectory: p.join(directory.path, 'documents'),
    database: database,
    openDocument: OpenDocumentUseCase(
      documents: documents,
      replicas: documents,
      pageMaps: catalog,
      sources: sources,
    ),
  );
}
