import 'dart:convert';
import 'dart:io';

import '../../../apps/comicnotes/lib/features/automation/agent_server.dart';

Future<void> main() async {
  final server = AgentServer((tool, arguments) async {
    return switch (tool) {
      'get_library_info' => {
        'apiVersion': 1,
        'capabilityVersion': 4,
        'libraryId': 'fixture-library',
      },
      'preview_imports' ||
      'get_personal_review' ||
      'open_workflow' ||
      'change_annotation' ||
      'get_reading_statistics' => {'verifiedInput': arguments},
      _ => throw const AgentToolException(
        'not_found',
        'The selected fixture does not exist.',
        statusCode: 404,
      ),
    };
  }, port: 0);
  await server.start('fixture-before');
  stdout.writeln(server.endpoint);
  await for (final command
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (command == 'revoke') {
      server.rotateToken('fixture-after');
      stdout.writeln('revoked');
    }
    if (command == 'close') {
      await server.close();
      stdout.writeln('closed');
    }
  }
  await server.close();
}
