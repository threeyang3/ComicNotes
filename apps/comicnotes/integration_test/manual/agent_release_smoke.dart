import 'dart:io';

import 'package:comicnotes/features/automation/agent_settings.dart';
import 'package:flutter/widgets.dart';

/// A Release Runner with an isolated enable flag and an in-memory credential.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final settings = AgentSettings(
    handle: (tool, arguments) async => {
      'apiVersion': 1,
      'libraryId': 'release-smoke',
    },
    flag: File(
      '${(await Directory.systemTemp.createTemp('manjian-agent-')).path}/enabled',
    ),
    readToken: () async => 'synthetic-release-smoke-token',
    saveToken: (_) async {},
    port: 0,
  );
  await settings.setEnabled(true);
  if (settings.endpoint case final endpoint?) {
    stdout.writeln('MANJIAN_AGENT_SMOKE_READY $endpoint');
  } else {
    stdout.writeln('MANJIAN_AGENT_SMOKE_FAILED ${settings.error}');
    exitCode = 1;
  }
  // A standalone Runner launched directly by the MCP smoke harness receives
  // an EOF when that harness exits. Keep no data or credential on disk.
  await stdin.drain<void>();
  settings.dispose();
  await settings.flag.parent.delete(recursive: true);
  exit(exitCode);
}
