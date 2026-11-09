import 'package:comicnotes/features/library/author_filter.dart';
import 'package:comicnotes/features/library/author_filter_button.dart';
import 'package:comicnotes/features/library/series_editor.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart' show CupertinoCheckbox;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      'author sheet uses Apple controls and preserves cancellation ($platform)',
      (tester) async {
        tester.view.physicalSize = const Size(420, 620);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var filter = const LibraryAuthorFilter.all();
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, refresh) => LibraryAuthorFilterButton(
                  filter: filter,
                  series: [
                    Series(
                      id: const SeriesId('a'),
                      title: '作品甲',
                      author: '作者甲',
                    ),
                    Series(
                      id: const SeriesId('b'),
                      title: '作品乙',
                      author: '作者乙',
                    ),
                  ],
                  onChanged: (value) => refresh(() => filter = value),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byTooltip('筛选作者'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(CupertinoCheckbox), findsNWidgets(2));
        await tester.tap(find.byKey(const ValueKey('author-option:作者乙')));
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(filter.isAll, isTrue);

        await tester.tap(find.byTooltip('筛选作者'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('author-option:作者乙')));
        await tester.tap(find.byKey(const ValueKey('author-filter-apply')));
        await tester.pumpAndSettle();
        expect(filter.keys, {'作者乙'});
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'moving a volume uses AppKit independently of macOS 26 glass',
    (tester) async {
      final previousGlass = CNNativeGlass.available;
      CNNativeGlass.available = false;
      addTearDown(() => CNNativeGlass.available = previousGlass);
      final catalog = MemoryLibraryCatalog([_entry('a'), _entry('b')]);
      final source = catalog.entries.first;
      const channel = MethodChannel('comicnotes/series-editor');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var requests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'move');
        expect(call.arguments['current'], 'a');
        requests++;
        return requests == 1 ? null : {'id': 'b', 'name': ''};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      bool? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  changed = await moveToSeries(context, catalog, source);
                },
                child: const Text('更改所属系列'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('更改所属系列'));
      await tester.pumpAndSettle();
      expect(changed, isFalse);
      expect(catalog.entries.first.series.id, const SeriesId('a'));
      await tester.tap(find.text('更改所属系列'));
      await tester.pumpAndSettle();
      expect(changed, isTrue);
      expect(
        catalog.entries
            .firstWhere((entry) => entry.document.id == source.document.id)
            .series
            .id,
        const SeriesId('b'),
      );
      expect(requests, 2);
      expect(find.byType(CNDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

LibraryEntry _entry(String id) => LibraryEntry(
  series: Series(id: SeriesId(id), title: '系列 $id'),
  publication: Publication(
    id: PublicationId('volume-$id'),
    seriesId: SeriesId(id),
    title: '卷册 $id',
  ),
  document: Document(
    id: DocumentId('file-$id'),
    format: DocumentFormat.cbz,
    pageCount: 2,
  ),
);
