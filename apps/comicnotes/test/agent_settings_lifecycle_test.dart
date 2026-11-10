import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/automation/agent_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory workspace;
  late File flag;
  String? token;
  var writes = 0;
  final models = <AgentSettings>[];

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp(
      'manjian-agent-lifecycle-',
    );
    flag = File('${workspace.path}/agent-enabled');
    token = null;
    writes = 0;
  });

  tearDown(() async {
    for (final model in models) {
      await model.setEnabled(false);
      model.dispose();
    }
    models.clear();
    await workspace.delete(recursive: true);
  });

  AgentSettings settings({
    File? enabledFlag,
    Future<String?> Function()? readToken,
  }) {
    final model = AgentSettings(
      handle: (_, _) async => {'ok': true},
      flag: enabledFlag ?? flag,
      readToken: readToken ?? () async => token,
      saveToken: (value) async {
        writes++;
        token = value;
      },
      port: 0,
    );
    models.add(model);
    return model;
  }

  test('missing legacy token needs explicit recovery on restore', () async {
    await flag.writeAsString('enabled\n');
    final model = settings();

    await model.restore();
    expect(model.error, contains('重新授权'));
    expect(model.configured, isTrue);
    expect(model.enabled, isFalse);
    expect(model.endpoint, isNull);
    expect(writes, 0);
    expect(token, isNull);
    expect(await flag.readAsString(), 'enabled\n');
    expect(
      () => model.codexConfiguration(adapterPath: '/synthetic/server.mjs'),
      throwsStateError,
    );

    await model.restore();
    expect(writes, 0);
    await model.reauthorize();
    expect(model.error, isNull);
    expect(model.enabled, isTrue);
    expect(writes, 1);
    expect(token, isNotEmpty);
    expect(
      model.codexConfiguration(adapterPath: '/synthetic/server.mjs'),
      contains(token!),
    );
  });

  test(
    'first enable creates a token and subsequent enables reuse it',
    () async {
      final model = settings();
      await model.restore();
      expect(model.error, isNull);
      expect(model.configured, isFalse);
      expect(model.enabled, isFalse);
      expect(writes, 0);

      await model.setEnabled(true);
      expect(model.error, isNull);
      expect(model.enabled, isTrue);
      expect(model.configured, isTrue);
      expect(writes, 1);
      final saved = token;
      await model.setEnabled(false);
      expect(await flag.exists(), isFalse);
      await model.setEnabled(true);
      expect(model.error, isNull);
      expect(model.enabled, isTrue);
      expect(token, saved);
      expect(writes, 1);
    },
  );

  test(
    'disable write failure still stops access and warns about restart',
    () async {
      await flag.writeAsString('enabled\n');
      token = 'synthetic-existing-agent-token';
      final deniedFlag = _DeleteDeniedFlag(flag);
      final model = settings(enabledFlag: deniedFlag);
      await model.restore();
      expect(model.error, isNull);
      expect(model.enabled, isTrue);

      await model.setEnabled(false);
      expect(deniedFlag.deletes, 1);
      expect(model.enabled, isFalse);
      expect(model.endpoint, isNull);
      expect(model.configured, isTrue);
      expect(model.error, contains('已停止'));
      expect(model.error, contains('下次启动可能再次启用'));
      expect(await flag.readAsString(), 'enabled\n');
      expect(token, 'synthetic-existing-agent-token');
      expect(writes, 0);
      expect(
        () => model.codexConfiguration(adapterPath: '/synthetic/server.mjs'),
        throwsStateError,
      );
    },
  );

  test('disposing during a pending read never creates credentials', () async {
    final reading = Completer<void>();
    final result = Completer<String?>();
    final model = settings(
      readToken: () {
        reading.complete();
        return result.future;
      },
    );
    final enabling = model.setEnabled(true);
    await reading.future;
    models.remove(model);
    model.dispose();
    result.complete(null);
    await enabling;

    expect(writes, 0);
    expect(token, isNull);
    expect(model.enabled, isFalse);
    expect(await flag.exists(), isFalse);
  });
}

// Exercise only the persistence failure, independent of user/root permissions.
class _DeleteDeniedFlag extends Fake implements File {
  _DeleteDeniedFlag(this.file);

  final File file;
  var deletes = 0;

  @override
  Future<bool> exists() => file.exists();

  @override
  Future<File> delete({bool recursive = false}) async {
    deletes++;
    throw FileSystemException('synthetic delete denied', file.path);
  }
}
