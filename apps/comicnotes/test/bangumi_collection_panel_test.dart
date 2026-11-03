import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/bangumi_account.dart';
import 'package:comicnotes/features/discovery/bangumi_collection_panel.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'community tag settings react to whether personal tags are present',
    (tester) async {
      var collectionRequests = 0;
      final account = (await tester.runAsync(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) {
          request.response.headers.contentType = ContentType.json;
          switch (request.uri.path) {
            case '/v0/me':
              request.response.write(
                jsonEncode({'id': 1, 'username': 'reader'}),
              );
            case '/v0/users/reader/collections/101':
              collectionRequests++;
              request.response.write(
                jsonEncode({
                  'subject_id': 101,
                  'tags': ['甲', '乙'],
                  'vol_status': 3,
                }),
              );
            default:
              request.response.statusCode = HttpStatus.notFound;
          }
          request.response.close();
        });
        final value = HttpOverrides.runWithHttpOverrides(
          () => BangumiAccount(
            credentials: _Credentials(),
            apiBase: Uri(scheme: 'http', host: '127.0.0.1', port: server.port),
          ),
          _FixtureHttpOverrides(),
        );
        addTearDown(value.dispose);
        await value.signIn('test-token');
        await value.collection(101);
        return value;
      }))!;
      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BangumiCollectionPanel(
              account: account,
              subjectId: 101,
              communityTags: const ['甲', '社区特有'],
              appPreferences: preferences,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final firstColor = tester.widget<Text>(find.text('甲')).style!.color;
      expect(
        tester.widget<Text>(find.text('乙')).style!.color,
        isNot(firstColor),
      );
      expect(find.text('已读 3 卷'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('社区'), findsNothing);
      expect(find.text('社区特有'), findsNothing);

      preferences.setCommunityTagVisibility(CommunityTagVisibility.alwaysShow);
      await tester.pumpAndSettle();
      expect(find.text('社区特有'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('甲').first).style!.color,
        firstColor,
      );
      final communityColor = tester
          .widget<Text>(find.text('社区特有'))
          .style!
          .color;
      expect(
        tester.widget<Text>(find.text('甲').last).style!.color,
        communityColor,
      );
      expect(communityColor, isNot(firstColor));
      expect(collectionRequests, 1);

      preferences.setCommunityTagVisibility(CommunityTagVisibility.alwaysHide);
      await tester.pumpAndSettle();
      expect(find.text('社区'), findsNothing);
      expect(find.text('社区特有'), findsNothing);

      await account.signOut();
      await tester.pumpAndSettle();
      expect(find.text('乙'), findsNothing);
      expect(find.text('社区'), findsNothing);
      expect(find.text('社区特有'), findsNothing);

      preferences.setCommunityTagVisibility(CommunityTagVisibility.automatic);
      await tester.pumpAndSettle();
      expect(find.text('社区特有'), findsOneWidget);
    },
  );
}

class _FixtureHttpOverrides extends HttpOverrides {}

class _Credentials implements CredentialStore {
  @override
  Future<void> delete(String reference) async {}

  @override
  Future<CredentialBundle?> read(String reference) async => null;

  @override
  Future<void> write(String reference, CredentialBundle bundle) async {}
}
