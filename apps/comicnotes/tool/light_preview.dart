// Local visual QA entrypoint; production main follows system brightness.
import 'package:flutter/material.dart';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:path/path.dart' as p;

import '../integration_test/support/acceptance_workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final workspace = await acceptanceWorkspace();
  await CNNativeGlass.initialize();
  await CNCompactWindowToolbar.initialize();
  runApp(
    ComicNotesApp(
      catalog: MemoryLibraryCatalog(),
      appPreferences: AppPreferencesStore()..setTheme(ThemeMode.light),
      documentsDirectory: p.join(workspace.path, 'documents'),
    ),
  );
}
