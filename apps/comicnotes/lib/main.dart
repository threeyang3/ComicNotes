import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/widgets.dart';

import 'app/app_dependencies.dart';
import 'app/comicnotes_app.dart';

export 'app/comicnotes_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CNNativeGlass.initialize();
  final dependencies = await openAppDependencies();
  runApp(
    ComicNotesApp(
      catalog: dependencies.catalog,
      accounts: dependencies.accounts,
      annotationStore: dependencies.annotationStore,
      documentsDirectory: dependencies.documentsDirectory,
      openDocument: (documentId) => dependencies.preparations.open(documentId),
      sources: dependencies.sources,
      preparations: dependencies.preparations,
      offline: dependencies.offline,
    ),
  );
}
