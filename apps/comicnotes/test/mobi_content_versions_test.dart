import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/documents/mobi_content_versions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final key = 'mobi-sha256:${'a' * 64}';
  final otherKey = 'mobi-sha256:${'b' * 64}';
  final digest = 'c' * 32;
  late Directory directory;
  late MobiContentVersions store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mobi-version-test-');
    addTearDown(() => directory.delete(recursive: true));
    store = MobiContentVersions(directory);
  });

  test(
    'keeps one complete normalized record across concurrent writes',
    () async {
      await Future.wait([
        for (var attempt = 0; attempt < 8; attempt++)
          store.remember(key, md5: digest.toUpperCase(), size: 1024),
        store.remember(otherKey, md5: 'd' * 32, size: 4096),
      ]);
      final reopened = MobiContentVersions(directory);
      expect(await reopened.find(key), (md5: digest, size: 1024));
      expect(await reopened.find(otherKey), (md5: 'd' * 32, size: 4096));
      expect(await directory.list().length, 2);
    },
  );

  test(
    'rejects malformed records and records filed under the wrong key',
    () async {
      final target = File('${directory.path}/${'a' * 64}.json');
      final data = {
        'version': 1,
        'fingerprint': key,
        'md5': digest,
        'size': 1024,
      };
      for (final invalid in [
        '{',
        ' ' * 513 + jsonEncode(data),
        jsonEncode({...data, 'version': 2}),
        jsonEncode({...data, 'fingerprint': otherKey}),
        jsonEncode({...data, 'md5': 'incorrect'}),
        jsonEncode({...data, 'size': 0}),
        jsonEncode({...data, 'size': '1024'}),
      ]) {
        await target.writeAsString(invalid);
        expect(await store.find(key), isNull);
      }
    },
  );

  test('ignores invalid proof inputs and unavailable directories', () async {
    await store.remember('mobi-index-v1:${'a' * 64}', md5: digest, size: 1);
    await store.remember(key, md5: digest, size: 0);
    await store.remember(key, md5: 'wrong', size: 1);
    expect(await store.find(key), isNull);
    expect(await directory.list().isEmpty, isTrue);

    final file = File('${directory.path}/occupied');
    await file.writeAsString('existing');
    final unavailable = MobiContentVersions(Directory(file.path));
    await unavailable.remember(key, md5: digest, size: 1);
    expect(await unavailable.find(key), isNull);
    expect(await file.readAsString(), 'existing');
  });
}
