// Opt-in test only. Provide a dedicated disposable code, never a user's password.
import 'dart:io';
import 'dart:math';

import 'package:comicnotes/features/manjian_cloud/cloud_account.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_api.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/cloud_fixtures.dart';

String _unique() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

void main() {
  final input = Platform.environment['MANJIAN_TEST_INVITE_FILE'];
  final endpoint = Platform.environment['MANJIAN_TEST_ACCOUNT_ORIGIN'];
  test(
    'invited registration, two libraries, restore, revocation and removal',
    () async {
      final uri = Uri.parse(endpoint!);
      final code = (await File(input!).readAsLines())
          .where((line) => RegExp(r'^[a-f0-9]{32}$').hasMatch(line))
          .single;
      final name = 'test_${_unique().substring(0, 16)}';
      final password = _unique();
      final first = cloudTestLibrary();
      final second = cloudTestLibrary();
      addCloudBook(
        first,
        'test-a',
        readAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      );
      addCloudBook(second, 'test-b');
      final store = MemoryLogin();
      final a = CloudAccount(
        api: CloudApi(uri),
        progress: first,
        credentials: store,
      );
      addTearDown(a.dispose);
      final b = CloudAccount(
        api: CloudApi(uri),
        progress: second,
        credentials: MemoryLogin(),
      );
      addTearDown(b.dispose);
      await a.register(name, password, code);
      expect(a.error, isNull);
      expect(a.signedIn, isTrue);
      bool removed = false;
      addTearDown(() async {
        if (removed) return;
        if (!a.signedIn) await a.signIn(name, password);
        await a.deleteAccount(password);
        expect(
          a.error,
          isNull,
          reason: 'Dispose the temporary Cloudflare account',
        );
      });
      await b.register(name, password, code);
      expect(b.signedIn, isFalse);
      expect(b.error, contains('邀请码'));
      await b.signIn(name.toUpperCase(), password);
      expect(b.error, isNull);
      await b.syncNow();
      expect(b.error, isNull);
      expect(second.catalog.readDocumentProgress(), isEmpty);
      await a.syncNow();
      expect(a.error, isNull);
      await b.syncNow();
      expect(b.error, isNull);
      expect(
        second.catalog.readDocumentProgress().single.progress.pageIndex,
        1,
      );
      second.catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('test-b'),
          pageIndex: 3,
          updatedAt: DateTime.now().toUtc(),
          completed: true,
        ),
      );
      await b.syncNow();
      expect(b.error, isNull);
      final restored = CloudAccount(
        api: CloudApi(uri),
        progress: first,
        credentials: store,
      );
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.signedIn, isTrue);
      await restored.syncNow();
      expect(restored.error, isNull);
      expect(first.catalog.readDocumentProgress().single.progress.pageIndex, 3);
      await restored.signOut();
      expect(restored.error, isNull);
      await a.syncNow();
      expect(a.signedIn, isFalse);
      await b.deleteAccount(password);
      expect(b.error, isNull);
      expect(b.signedIn, isFalse);
      removed = true;
      await a.signIn(name, password);
      expect(a.signedIn, isFalse);
      expect(a.error, contains('用户名或密码'));
      expect(
        first.catalog.readDocumentProgress().single.progress.completed,
        isTrue,
      );
    },
    skip: input == null || endpoint == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
