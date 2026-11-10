import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/automation/agent_credential_store.dart';
import 'package:comicnotes/features/automation/agent_settings.dart';
import 'package:comicnotes/features/automation/agent_settings_panel.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy credential remains unchanged until explicit rotation', () async {
    final f = await _Fixture.create();
    expect(await f.store().readToken(), _oldToken);
    expect(f.writes, isEmpty);
    expect(await f.reference.exists(), isFalse);
  });

  test(
    'denied upgrade recovers, rejects old token and survives restart',
    () async {
      final f = await _Fixture.create();
      f.denied.add(_legacyKey);
      await f.flag.writeAsString('enabled\n');
      final model = f.settings();
      await model.restore();
      expect(model.configured, isTrue);
      expect(model.enabled, isFalse);
      expect(model.error, contains('重新授权'));
      expect(f.writes, isEmpty);
      expect(await f.reference.exists(), isFalse);

      await model.reauthorize();
      expect(model.error, isNull);
      expect(model.enabled, isTrue);
      final token = f.secrets[f.writes.single]!;
      expect(token, isNot(_oldToken));
      expect(f.secrets[_legacyKey], _oldToken);
      expect(f.secrets['comicnotes/cloud-fixture'], 'untouched');
      expect(await _call(model.endpoint!, _oldToken), 401);
      expect(await _call(model.endpoint!, token), 200);
      expect(
        model.codexConfiguration(adapterPath: '/synthetic/server.mjs'),
        contains(token),
      );

      await model.setEnabled(false);
      expect(await f.reference.exists(), isTrue);
      await model.setEnabled(true);
      expect(model.error, isNull);
      expect(f.writes, hasLength(1));
      expect(await _call(model.endpoint!, token), 200);
      // Leave the persisted enable flag in place, but stop this process's server.
      f.models.remove(model);
      model.dispose();
      final restarted = f.settings();
      await restarted.restore();
      expect(restarted.error, isNull);
      expect(await _call(restarted.endpoint!, token), 200);
      expect(f.writes, hasLength(1));
    },
  );

  test(
    'reference is non-secret and a missing selected item never uses legacy',
    () async {
      final f = await _Fixture.create();
      await f.store().saveToken('new-agent-token');
      final key = f.writes.single;
      expect(key, startsWith('$_legacyKey/credential/'));
      final reference = await f.reference.readAsString();
      expect(reference, matches(RegExp(r'^v1:[0-9a-f]{32}\n$')));
      expect(reference, isNot(contains('new-agent-token')));
      expect(await f.store().readToken(), 'new-agent-token');
      f.secrets.remove(key);
      await expectLater(
        f.store().readToken(),
        throwsA(isA<AgentCredentialException>()),
      );
      expect(f.secrets[_legacyKey], _oldToken);
    },
  );

  for (final failure in ['write', 'readback', 'denied']) {
    test(
      '$failure failure retains current reference and live authorization',
      () async {
        final f = await _Fixture.create();
        final model = f.settings();
        await model.setEnabled(true);
        await model.revoke();
        final reference = await f.reference.readAsString();
        final token = (await f.store().readToken())!;
        f.failure = failure;
        await model.revoke();
        expect(model.error, isNotNull);
        expect(await f.reference.readAsString(), reference);
        expect(model.enabled, isTrue);
        expect(await _call(model.endpoint!, token), 200);
        expect(
          model.codexConfiguration(adapterPath: '/synthetic/server.mjs'),
          contains(token),
        );
      },
    );
  }

  test(
    'rotation invalidates prior requests without deleting old Keychain items',
    () async {
      final f = await _Fixture.create();
      final model = f.settings();
      await model.setEnabled(true);
      await model.revoke();
      final firstKey = f.writes.single;
      final firstToken = f.secrets[firstKey]!;
      await model.revoke();
      expect(f.writes.toSet(), hasLength(2));
      final currentToken = f.secrets[f.writes.last]!;
      expect(f.secrets[firstKey], firstToken);
      expect(await _call(model.endpoint!, firstToken), 401);
      expect(await _call(model.endpoint!, currentToken), 200);
    },
  );

  test(
    'malformed reference stops restore; explicit recovery replaces it',
    () async {
      final f = await _Fixture.create();
      await f.reference.writeAsString('../wrong-key');
      await f.flag.writeAsString('enabled\n');
      final model = f.settings();
      await model.restore();
      expect(model.enabled, isFalse);
      expect(f.reads, isEmpty);
      expect(await f.reference.readAsString(), '../wrong-key');
      await model.reauthorize();
      expect(model.error, isNull);
      expect(await _call(model.endpoint!, f.secrets[f.writes.single]!), 200);
    },
  );

  test(
    'reference publication failure never replaces unrelated files',
    () async {
      final f = await _Fixture.create();
      final blocker = Directory(f.reference.path);
      await blocker.create();
      final sentinel = File('${blocker.path}/keep')
        ..writeAsStringSync('preserve');
      await expectLater(
        f.store().saveToken('new'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await sentinel.readAsString(), 'preserve');
      expect(f.root.listSync().whereType<Directory>().length, 1);
      expect(f.secrets[_legacyKey], _oldToken);
    },
  );

  test(
    'enable flag failure closes listener without creating a partial flag',
    () async {
      final f = await _Fixture.create();
      await Directory(f.flag.path).create();
      final model = f.settings();
      await model.reauthorize();
      expect(model.error, isNotNull);
      expect(model.enabled, isFalse);
      expect(model.configured, isFalse);
      expect(
        await FileSystemEntity.type(f.flag.path),
        FileSystemEntityType.directory,
      );
      expect(
        () => model.codexConfiguration(adapterPath: '/synthetic/server.mjs'),
        throwsStateError,
      );
      await Directory(f.flag.path).delete();
    },
  );

  test(
    'busy recovery is single-flight and disposal never reopens the listener',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'manjian-agent-dispose-',
      );
      addTearDown(() => root.delete(recursive: true));
      final gate = Completer<void>();
      var writes = 0;
      final model = AgentSettings(
        handle: (_, _) async => {},
        flag: File('${root.path}/enabled'),
        readToken: () async =>
            throw const AccountException(AccountProblem.denied),
        saveToken: (_) async {
          writes++;
          await gate.future;
        },
        port: 0,
      );
      final first = model.reauthorize();
      await model.reauthorize();
      expect(writes, 1);
      model.dispose();
      gate.complete();
      await first;
      expect(model.enabled, isFalse);
      expect(await model.flag.exists(), isFalse);
    },
  );

  testWidgets(
    'stopped Agent offers recovery and cancellation writes nothing',
    (tester) async {
      final f = (await tester.runAsync(_Fixture.create))!;
      f.denied.add(_legacyKey);
      final model = f.settings();
      await tester.runAsync(() async {
        await f.flag.writeAsString('enabled\n');
        await model.restore();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: TextButton(
                  onPressed: () => showAgentSettings(context, model),
                  child: const Text('open'),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final action = find.widgetWithText(TextButton, '重新授权并启用');
      expect(tester.widget<TextButton>(action).onPressed, isNotNull);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('重新授权本机 Agent？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(f.writes, isEmpty);
      expect(model.enabled, isFalse);
      expect(model.configured, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}

const _legacyKey = 'comicnotes/agent/v1/synthetic-library';
const _oldToken = 'synthetic-old-agent-token';

class _Fixture {
  _Fixture(this.root);
  final Directory root;
  final secrets = <String, String>{
    _legacyKey: _oldToken,
    'comicnotes/cloud-fixture': 'untouched',
  };
  final denied = <String>{};
  final reads = <String>[];
  final writes = <String>[];
  final models = <AgentSettings>[];
  String? failure;

  static Future<_Fixture> create() async {
    final f = _Fixture(
      await Directory.systemTemp.createTemp('manjian-agent-recovery-'),
    );
    addTearDown(() async {
      for (final model in f.models) {
        await model.setEnabled(false);
        model.dispose();
      }
      await f.root.delete(recursive: true);
    });
    return f;
  }

  File get flag => File('${root.path}/agent-enabled');
  File get reference =>
      File('${root.path}/${AgentCredentialStore.referenceFileName}');

  AgentCredentialStore store() => AgentCredentialStore(
    reference: reference,
    legacyKey: _legacyKey,
    readSecret: (key) async {
      reads.add(key);
      if (denied.contains(key)) {
        throw const AccountException(AccountProblem.denied);
      }
      if (writes.isNotEmpty && key == writes.last) {
        if (failure == 'readback') return null;
        if (failure == 'denied') {
          throw const AccountException(AccountProblem.denied);
        }
      }
      return secrets[key];
    },
    writeSecret: (key, value) async {
      writes.add(key);
      if (failure == 'write') {
        throw const AccountException(AccountProblem.locked);
      }
      if (denied.contains(key)) {
        throw const AccountException(AccountProblem.denied);
      }
      secrets[key] = value;
    },
  );

  AgentSettings settings() {
    final credentials = store();
    final model = AgentSettings(
      handle: (_, _) async => {'ok': true},
      flag: flag,
      readToken: credentials.readToken,
      saveToken: credentials.saveToken,
      port: 0,
    );
    models.add(model);
    return model;
  }
}

Future<int> _call(Uri endpoint, String token) async {
  final client = _LoopbackHttpOverrides().createHttpClient(null)
    ..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.postUrl(endpoint.resolve('/v1/tools/status'));
    request.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.write(jsonEncode(<String, Object?>{}));
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

// Use a real loopback client rather than the widget binding's HTTP stub.
class _LoopbackHttpOverrides extends HttpOverrides {}
