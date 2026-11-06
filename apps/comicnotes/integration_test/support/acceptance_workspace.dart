import 'dart:io';

import 'package:path/path.dart' as p;

const acceptanceWorkspacePath = String.fromEnvironment(
  'MANJIAN_ACCEPTANCE_WORKSPACE',
);

/// Multi-process runs share a workspace owned by the acceptance runner.
Future<Directory> acceptanceWorkspace() async {
  final path = p.normalize(acceptanceWorkspacePath);
  if (!p.isAbsolute(path) ||
      !p.basename(path).startsWith('manjian-acceptance.') ||
      await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.directory) {
    throw StateError(
      'Run this acceptance entrypoint via tools/run_manjian_acceptance.sh.',
    );
  }

  final root = Directory(await Directory(path).resolveSymbolicLinks());
  final parent = root.parent;
  if (root.path != path ||
      p.basename(parent.path) != 'tmp' ||
      p.basename(parent.parent.path) != 'Data' ||
      p.basename(parent.parent.parent.path) != 'com.example.comicnotes' ||
      p.basename(parent.parent.parent.parent.path) != 'Containers') {
    throw StateError(
      'The acceptance workspace must be in the app container’s tmp directory.',
    );
  }
  return root;
}
