import 'dart:io';

import 'package:comicnotes/app/third_party_licenses.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'declared assets preserve the complete canonical notice texts',
    () async {
      final dependency = LicenseEntryWithLineBreaks([
        'fixture_dependency',
      ], 'Synthetic dependency notice.\n\nNo external request.');
      final notices = await loadThirdPartyNotices(
        dependencyLicenses: Stream.value(dependency),
      );
      expect(notices, hasLength(bundledThirdPartyNotices.length + 1));
      expect(
        notices
            .singleWhere((notice) => notice.title == 'fixture_dependency')
            .text,
        contains('Synthetic dependency notice.'),
      );
      for (final asset in bundledThirdPartyNotices) {
        final source = asset.asset.startsWith('packages/')
            ? File('../../${asset.asset}')
            : File(asset.asset);
        expect(
          notices.singleWhere((notice) => notice.title == asset.title).text,
          await source.readAsString(),
          reason: 'Asset must reproduce the source verbatim: ${asset.asset}',
        );
      }
    },
  );

  test('missing notice fails visibly instead of yielding a partial list', () {
    return expectLater(
      loadThirdPartyNotices(
        bundle: _MissingNotices(),
        dependencyLicenses: const Stream<LicenseEntry>.empty(),
      ),
      throwsA(isA<FlutterError>()),
    );
  });

  testWidgets(
    'iPad license page clears search and navigates below the status bar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 850);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      var loads = 0;
      const original =
          'Original notice.\n  Preserved indentation.\n\nAttribution.';
      final page = ThirdPartyLicensesPage(
        load: () async {
          loads++;
          return const [
            ThirdPartyNotice.text('Fixture EPUB', original),
            ThirdPartyNotice.text('Other component', 'Other notice.'),
          ];
        },
      );
      expect(loads, 0);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: page,
        ),
      );
      await tester.pumpAndSettle();
      expect(loads, 1);
      await tester.enterText(
        find.byKey(const ValueKey('third-party-license-search')),
        'epub',
      );
      await tester.pump();
      expect(find.text('Fixture EPUB'), findsOneWidget);
      expect(find.text('Other component'), findsNothing);
      expect(loads, 1);
      await tester.tap(find.text('Fixture EPUB'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SelectableText, original), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(BackButton)).dy,
        greaterThanOrEqualTo(24),
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Other component'), findsNothing);
      await tester.tap(find.byTooltip('清除许可搜索'));
      await tester.pumpAndSettle();
      expect(find.text('Other component'), findsOneWidget);
      expect(loads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed loading waits for explicit retry', (tester) async {
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ThirdPartyLicensesPage(
          load: () async {
            if (++loads == 1) throw const FormatException('fixture');
            return const [ThirdPartyNotice.text('Recovered notice', 'Text')];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂时无法读取许可文本。'), findsOneWidget);
    expect(loads, 1);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('Recovered notice'), findsOneWidget);
    expect(loads, 2);
  });

  testWidgets('shared settings exposes a searchable license action', (
    tester,
  ) async {
    final app = AppPreferencesStore();
    final reader = ReaderPreferencesStore();
    addTearDown(app.dispose);
    addTearDown(reader.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            appPreferences: app,
            readerPreferences: reader,
            onThirdPartyLicenses: () => opened++,
          ),
        ),
      ),
    );
    expect(opened, 0);
    await tester.enterText(find.byKey(const ValueKey('settings-search')), '许可');
    await tester.pumpAndSettle();
    expect(find.text('第三方许可'), findsOneWidget);
    await tester.tap(find.text('查看…'));
    await tester.pump();
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });
}

class _MissingNotices extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    throw FlutterError('Synthetic missing notice: $key');
  }
}
