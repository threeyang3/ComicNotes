import 'dart:async';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _settingsChannel = MethodChannel('comicnotes/settings');
const _platformChannel = MethodChannel('comicnotes/platform');
const _guideAddress = 'https://threeyang.top/ComicNotes/';
const _guideSearch = ValueKey('user-guide-search');
const _openFailure = '无法打开说明网站。';

void main() {
  testWidgets(
    'iPad settings opens offline help and launches the website only on tap',
    (tester) async {
      final browserCalls = <MethodCall>[];
      var canOpenWebsite = true;
      _mockBrowser(tester, browserCalls, () => canOpenWebsite);
      await _openSettings(tester);
      tester.view.physicalSize = const Size(390, 900);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      await tester.pumpAndSettle();
      await tester.tap(find.text('帮助'));
      await tester.pumpAndSettle();

      final offlineGuide = find.widgetWithText(ListTile, '应用内使用说明');
      final website = find.widgetWithText(ListTile, '说明网站');
      expect(offlineGuide, findsOneWidget);
      expect(website, findsOneWidget);
      expect(browserCalls, isEmpty);
      await tester.tap(offlineGuide);
      await tester.pumpAndSettle();
      expect(find.text('使用说明'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(BackButton)).dy,
        greaterThanOrEqualTo(24),
      );

      final search = find.byKey(_guideSearch);
      await tester.enterText(search, 'OPDS');
      await tester.pumpAndSettle();
      final opds = find.text('在线书库（OPDS）');
      await tester.tap(opds);
      await tester.pumpAndSettle();
      expect(find.text('漫笺云端漫画库'), findsOneWidget);
      expect(find.textContaining('无需添加服务器或开启账号同步'), findsOneWidget);
      expect(find.text('连接已有的 OPDS 服务器'), findsOneWidget);
      expect(search, findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: search, matching: find.byType(EditableText)),
            )
            .controller
            .text,
        'OPDS',
      );
      expect(opds, findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(website, findsOneWidget);
      expect(browserCalls, isEmpty);

      await tester.tap(website);
      await tester.pumpAndSettle();
      _expectWebsiteCall(browserCalls.single);
      canOpenWebsite = false;
      await tester.tap(website);
      await tester.pumpAndSettle();
      expect(find.textContaining(_openFailure), findsOneWidget);
      expect(browserCalls, hasLength(2));
      _expectWebsiteCall(browserCalls.last);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'macOS native settings routes help to the guide and website separately',
    (tester) async {
      final settingsCalls = <MethodCall>[];
      final browserCalls = <MethodCall>[];
      var canOpenWebsite = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_settingsChannel, (call) async {
        settingsCalls.add(call);
        return call.method == 'show' ? true : null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(_settingsChannel, null);
      });
      _mockBrowser(tester, browserCalls, () => canOpenWebsite);
      await _openSettings(tester);

      final snapshot =
          settingsCalls.singleWhere((call) => call.method == 'show').arguments
              as Map;
      final helpItems = (snapshot['sections'] as List)
          .cast<Map>()
          .where((section) => section['category'] == 'help')
          .expand((section) => (section['items'] as List).cast<Map>());
      final guideItem = helpItems.singleWhere(
        (item) => item['id'] == 'userGuide',
      );
      final websiteItem = helpItems.singleWhere(
        (item) => item['id'] == 'guideWebsite',
      );
      expect(snapshot['actions'], containsPair('userGuide', true));
      expect(snapshot['actions'], containsPair('guideWebsite', true));
      expect(guideItem['opensLibraryDialog'], isTrue);
      expect(websiteItem['opensLibraryDialog'], anyOf(isFalse, isNull));
      expect(browserCalls, isEmpty);

      final guideReply = _invokeNativeAction(tester, 'userGuide');
      await tester.pumpAndSettle();
      expect(find.byKey(_guideSearch), findsOneWidget);
      expect(find.text('使用说明'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await guideReply, isNull);
      expect(browserCalls, isEmpty);

      final websiteReply = _invokeNativeAction(tester, 'guideWebsite');
      await tester.pumpAndSettle();
      expect(await websiteReply, isNull);
      _expectWebsiteCall(browserCalls.single);
      expect(find.byKey(_guideSearch), findsNothing);

      canOpenWebsite = false;
      final failure = expectLater(
        _invokeNativeAction(tester, 'guideWebsite'),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.message,
            'message',
            startsWith(_openFailure),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await failure;
      expect(browserCalls, hasLength(2));
      _expectWebsiteCall(browserCalls.last);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );
}

Future<void> _openSettings(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1100, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(ComicNotesApp(catalog: MemoryLibraryCatalog()));
  await tester.pumpAndSettle();
  final settings = find.widgetWithText(CNSidebarItem, '设置');
  await tester.ensureVisible(settings);
  await tester.tap(settings);
  await tester.pumpAndSettle();
}

void _mockBrowser(
  WidgetTester tester,
  List<MethodCall> calls,
  bool Function() canOpen,
) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_platformChannel, (call) async {
    if (call.method != 'openSeriesWebLink') return null;
    calls.add(call);
    return canOpen();
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_platformChannel, null));
}

void _expectWebsiteCall(MethodCall call) {
  expect(call.method, 'openSeriesWebLink');
  expect(call.arguments, {'url': _guideAddress});
}

Future<Object?> _invokeNativeAction(WidgetTester tester, String id) {
  const codec = StandardMethodCodec();
  final reply = Completer<Object?>();
  unawaited(
    // ignore: deprecated_member_use
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _settingsChannel.name,
      codec.encodeMethodCall(MethodCall('action', {'id': id})),
      (response) {
        try {
          if (response == null) throw MissingPluginException();
          reply.complete(codec.decodeEnvelope(response));
        } catch (error, stack) {
          reply.completeError(error, stack);
        }
      },
    ),
  );
  return reply.future;
}
