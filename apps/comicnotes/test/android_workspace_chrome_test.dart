import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/series_workspace_shell.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shelf_contents_test.dart' show book;

void main() {
  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'Android workspace and detail use themed system bars at width ${width.toInt()}',
      (tester) async {
        const height = 820.0;
        const topInset = 24.0;
        const bottomInset = 32.0;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, height);
        tester.view.padding = const FakeViewPadding(
          top: topInset,
          bottom: bottomInset,
        );
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetPadding);
        final preferences = AppPreferencesStore()
          ..setTheme(ThemeMode.light)
          ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
        addTearDown(preferences.dispose);
        final entry = book('sample');
        await tester.pumpWidget(
          ComicNotesApp(
            catalog: MemoryLibraryCatalog([entry]),
            appPreferences: preferences,
            androidTablet: true,
          ),
        );
        await tester.pumpAndSettle();
        _expectSystemBarIcons(Brightness.dark);

        final recent = find.byKey(
          ValueKey('home-recent-added-open:${entry.series.id.value}'),
        );
        await tester.ensureVisible(recent);
        await tester.tap(recent);
        await tester.pumpAndSettle();

        final workspace = tester.getRect(find.byType(SeriesWorkspaceShell));
        expect(workspace.top, topInset);
        expect(workspace.bottom, height - bottomInset);
        _expectSystemBarIcons(Brightness.dark);

        preferences.setTheme(ThemeMode.dark);
        await tester.pumpAndSettle();
        _expectSystemBarIcons(Brightness.light);

        preferences.setSeriesDetailStyle(SeriesDetailStyle.classic);
        await tester.pumpAndSettle();
        final scroll = find.byKey(const ValueKey('series-detail-scrollbar'));
        expect(tester.getRect(scroll).bottom, height - bottomInset);
        _expectSystemBarIcons(Brightness.light);

        preferences.setTheme(ThemeMode.light);
        await tester.pumpAndSettle();
        _expectSystemBarIcons(Brightness.dark);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}

void _expectSystemBarIcons(Brightness brightness) {
  final style = SystemChrome.latestStyle;
  expect(style?.statusBarIconBrightness, brightness);
  expect(style?.systemNavigationBarIconBrightness, brightness);
}
