import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'native sandbox Keychain writes reads replaces and deletes synthetic item',
    (tester) async {
      if (const bool.fromEnvironment('MANJIAN_CLOUD_AUTH_PREVIEW')) {
        final storage = await const MethodChannel(
          'comicnotes/platform',
        ).invokeMapMethod<String, String>('cloudAuthPreviewStorage');
        expect(storage?['acceptanceWorkspace'], isNotNull);
      }
      const store = KeychainCredentialStore();
      final key = 'comicnotes/smoke/${generateUuidV4()}';
      final now = DateTime.now().toUtc();
      CredentialBundle value(int revision) => CredentialBundle(
        accessToken: 'synthetic-$revision',
        refreshToken: 'synthetic-refresh-$revision',
        receivedAt: now,
        expiresAt: now.add(const Duration(minutes: 5)),
        scope: 'synthetic',
        accountId: 'synthetic',
        authProfileId: 'synthetic',
        revision: revision,
      );
      addTearDown(() => store.delete(key));
      expect(await store.read(key), isNull);
      await store.write(key, value(1));
      expect((await store.read(key))?.encode(), value(1).encode());
      await store.write(key, value(2));
      expect((await store.read(key))?.encode(), value(2).encode());
      await store.delete(key);
      expect(await store.read(key), isNull);
    },
  );
}
