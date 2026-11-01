import 'package:flutter/widgets.dart';

import 'app/app_dependencies.dart';
import 'app/comicnotes_app.dart';

export 'app/comicnotes_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dependencies = await openAppDependencies();
  runApp(
    ComicNotesApp(
      catalog: dependencies.catalog,
      accounts: dependencies.accounts,
      annotationStore: dependencies.annotationStore,
      documentsDirectory: dependencies.documentsDirectory,
      openDocument: (documentId) =>
          dependencies.openDocument.execute(documentId),
      sources: dependencies.sources,
      offline: dependencies.offline,
    ),
  );
}
