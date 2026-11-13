import 'package:flutter/material.dart';

import 'app_dependencies.dart';
import 'workspace_app.dart';

/// Stable host/test entry, not a second three-tab library or preference store.
class IPadComicNotesApp extends StatelessWidget {
  const IPadComicNotesApp({super.key, required this.dependencies});
  final AppDependencies dependencies;

  @override
  Widget build(BuildContext context) => buildComicNotesWorkspace(dependencies, iPad: true);
}
