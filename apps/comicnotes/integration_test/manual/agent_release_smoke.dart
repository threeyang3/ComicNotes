import 'dart:io';

import 'package:comicnotes/features/automation/agent_settings.dart';
import 'package:flutter/widgets.dart';

/// A Release Runner with an isolated enable flag and an in-memory credential.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final workspace = await Directory.systemTemp.createTemp('manjian-agent-');
  final settings = AgentSettings(
    handle: (tool, arguments) async => {
      'apiVersion': 1,
      'libraryId': 'release-smoke',
    },
    flag: File('${workspace.path}/enabled'),
    readToken: () async => 'synthetic-release-smoke-token',
    saveToken: (_) async {},
    port: 0,
  );
  try {
    await settings.setEnabled(true);
    if (settings.endpoint case final endpoint?) {
      stdout.writeln('MANJIAN_AGENT_SMOKE_READY $endpoint');
    } else {
      stdout.writeln('MANJIAN_AGENT_SMOKE_FAILED ${settings.error}');
      exitCode = 1;
    }
    // The MCP harness closes stdin at the end of the test.
    await stdin.drain<void>();
  } finally {
    settings.dispose();
    await workspace.delete(recursive: true);
  }
  exit(exitCode);
}
