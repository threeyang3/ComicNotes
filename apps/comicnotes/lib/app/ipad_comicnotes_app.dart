import 'package:flutter/material.dart';

import 'app_dependencies.dart';
import 'workspace_app.dart';

/// Retained as a stable host/test entry point. iPad no longer maintains a
/// separate three-tab library with its own feature wiring and preferences.
class IPadComicNotesApp extends StatelessWidget {
  const IPadComicNotesApp({super.key, required this.dependencies});
  final AppDependencies dependencies;

  @override
  Widget build(BuildContext context) => buildComicNotesWorkspace(dependencies);
}
