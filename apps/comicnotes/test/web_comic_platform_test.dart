import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/web_comics/web_comic_screen.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (device, platform, size) in [
    ('iPhone', TargetPlatform.iOS, const Size(375, 812)),
    ('iPad', TargetPlatform.iOS, const Size(820, 1000)),
    ('Android phone', TargetPlatform.android, const Size(360, 760)),
    ('Android tablet', TargetPlatform.android, const Size(1024, 768)),
    ('Windows', TargetPlatform.windows, const Size(1200, 840)),
  ]) {
    testWidgets(
      '$device can open online comics from the library and return without a network request',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          ComicNotesApp(
            catalog: MemoryLibraryCatalog(),
            iPhone: device == 'iPhone',
            androidTablet: platform == TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();
        final menu = find
            .byKey(const ValueKey('library-import-menu'))
            .hitTestable();
        expect(menu, findsOneWidget);
        await tester.tap(menu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('漫画网站…').hitTestable());
        await tester.pumpAndSettle();
        expect(find.byType(WebComicScreen), findsOneWidget);
        for (final label in ['包子漫画', '拷贝漫画（国内）', '拷贝漫画（海外）']) {
          expect(find.text(label), findsOneWidget);
        }
        for (final action in ['打开作品链接', '阅读历史']) {
          expect(find.byTooltip(action).hitTestable(), findsOneWidget);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(WebComicScreen), findsNothing);
        expect(menu, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
