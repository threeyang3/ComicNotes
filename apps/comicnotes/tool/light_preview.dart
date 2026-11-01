// Local visual QA entrypoint; production main follows system brightness.
import 'package:flutter/widgets.dart';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/comicnotes_app.dart';

export 'package:comicnotes/app/comicnotes_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dependencies = await openAppDependencies();
  runApp(
    MediaQuery(
      data: MediaQueryData.fromView(
        WidgetsBinding.instance.platformDispatcher.views.first,
      ).copyWith(platformBrightness: Brightness.light),
      child: ComicNotesApp(
        catalog: dependencies.catalog,
        accounts: dependencies.accounts,
        annotationStore: dependencies.annotationStore,
        documentsDirectory: dependencies.documentsDirectory,
        openDocument: (documentId) =>
            dependencies.openDocument.execute(documentId),
        sources: dependencies.sources,
        offline: dependencies.offline,
      ),
    ),
  );
}
