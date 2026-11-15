import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_gallery_layout.dart';
import 'package:comicnotes/features/notes/note_previews.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PNG thumbnail dimensions need only a complete IHDR header', () {
    final bytes = _pngHeader(400, 800);
    expect(noteThumbnailAspectRatio(bytes), .5);
    final backing = Uint8List(40)..setRange(7, 40, bytes);
    expect(noteThumbnailAspectRatio(Uint8List.sublistView(backing, 7)), .5);
    expect(noteThumbnailAspectRatio(bytes.sublist(0, 32)), isNull);
    expect(noteThumbnailAspectRatio(_pngHeader(400, 0)), isNull);
    expect(noteThumbnailAspectRatio(_pngHeader(0x80000000, 1)), isNull);
    final otherFormat = Uint8List.fromList(bytes)..[0] = 0;
    expect(noteThumbnailAspectRatio(otherFormat), isNull);
    final otherChunk = Uint8List.fromList(bytes)..[12] = 0;
    expect(noteThumbnailAspectRatio(otherChunk), isNull);
  });

  test('series grouping keeps stable IDs and missing sources separate', () {
    final items = [
      _item('b', seriesId: 'b', title: '同名作品'),
      _item('a', seriesId: 'a', title: '同名作品'),
      _item(
        'saved-a',
        sourceAvailable: false,
        savedSeriesId: 'a',
        title: '旧标题',
      ),
      _item('orphan-a', documentId: 'a', sourceAvailable: false, title: '同名作品'),
      _item('orphan-b', documentId: 'b', sourceAvailable: false, title: '同名作品'),
    ];
    final groups = groupNoteGalleryItems(items);
    expect(groups, hasLength(4));
    expect(groups.map((group) => group.id).toSet(), {
      const SeriesId('a'),
      const SeriesId('b'),
      const DocumentId('a'),
      const DocumentId('b'),
    });
    final groupA = groups.singleWhere(
      (group) => group.id == const SeriesId('a'),
    );
    expect(groupA.title, '同名作品');
    expect(groupA.items.map((item) => item.note.id.value), ['a', 'saved-a']);
    expect(
      groupNoteGalleryItems(items.reversed.toList()).map((group) => group.id),
      groups.map((group) => group.id),
    );
    final aliases = groupNoteGalleryItems(
      items.sublist(3),
      seriesIdentityFor: (_) => const SeriesId('verified-alias'),
    );
    expect(aliases.single.id, const SeriesId('verified-alias'));
    expect(aliases.single.items, hasLength(2));
  });

  testWidgets('masonry lays out a bounded page lazily without overlaps', (
    tester,
  ) async {
    _viewport(tester, const Size(640, 420));
    final items = [for (var i = 0; i < 48; i++) _item('note-$i')];
    final built = <AnnotationId>{};
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var firstRatio = .5;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return NoteGalleryLayoutView(
                items: items,
                layout: NoteGalleryLayout.masonry,
                cardWidth: 220,
                controller: controller,
                aspectRatioFor: (item) => item.note.id.value == 'note-0'
                    ? firstRatio
                    : item.note.id.value == 'note-1'
                    ? 2
                    : 1,
                itemBuilder: (context, item, metrics) {
                  built.add(item.note.id);
                  return _tile(context, item, metrics);
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(built.length, lessThan(48));
    final gridFinder = find.byKey(const PageStorageKey('note-masonry'));
    final grid = tester.widget<GridView>(gridFinder);
    final render = tester.renderObject<RenderSliverGrid>(
      find.byType(SliverGrid),
    );
    final geometry = grid.gridDelegate.getLayout(render.constraints);
    final tiles = [
      for (var i = 0; i < items.length; i++)
        geometry.getGeometryForChildIndex(i),
    ];
    expect(tiles[3].crossAxisOffset, tiles[1].crossAxisOffset);
    expect(tiles[3].scrollOffset, tiles[1].trailingScrollOffset + 12);
    for (var a = 0; a < tiles.length; a++) {
      for (var b = a + 1; b < tiles.length; b++) {
        expect(_rect(tiles[a]).overlaps(_rect(tiles[b])), isFalse);
      }
    }
    final originalHeight = tester
        .getSize(find.byKey(const ValueKey('tile-note-0')))
        .height;
    rebuild(() => firstRatio = 2);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('tile-note-0'))).height,
      lessThan(originalHeight),
    );
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tile-note-47')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('equal-height masonry wraps different widths without clipping', (
    tester,
  ) async {
    _viewport(tester, const Size(640, 420));
    final items = [for (var i = 0; i < 48; i++) _item('note-$i')];
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteGalleryLayoutView(
            items: items,
            layout: NoteGalleryLayout.masonryHeight,
            cardWidth: 220,
            controller: controller,
            aspectRatioFor: (item) => switch (item.note.id.value) {
              'note-0' => .7,
              'note-1' => 1.8,
              'note-2' => 20,
              _ => 1,
            },
            footerExtentFor: (item, _) =>
                item.note.id.value == 'note-1' ? 140 : 100,
            itemBuilder: _tile,
          ),
        ),
      ),
    );
    final first = tester.getRect(find.byKey(const ValueKey('tile-note-0')));
    final second = tester.getRect(find.byKey(const ValueKey('tile-note-1')));
    final panorama = tester.getRect(find.byKey(const ValueKey('tile-note-2')));
    expect(first.top, second.top);
    expect(first.height, second.height);
    expect(first.height, panorama.height);
    expect(first.width, lessThan(second.width));
    expect(first.right + 12, closeTo(second.left, .01));
    expect(panorama.top, first.bottom + 12);
    expect(panorama.right, lessThanOrEqualTo(624));
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('tile-note-47')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('grid size changes columns and all views fit a narrow viewport', (
    tester,
  ) async {
    _viewport(tester, const Size(800, 600));
    final items = [for (var i = 0; i < 8; i++) _item('note-$i')];
    Future<void> mount(
      NoteGalleryLayout layout,
      double width, {
      bool groupByWork = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteGalleryLayoutView(
              items: items,
              layout: layout,
              cardWidth: width,
              groupByWork: groupByWork,
              itemBuilder: _tile,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await mount(NoteGalleryLayout.grid, 160);
    final small = tester
        .getSize(find.byKey(const ValueKey('tile-note-0')))
        .width;
    await mount(NoteGalleryLayout.grid, 360);
    final large = tester
        .getSize(find.byKey(const ValueKey('tile-note-0')))
        .width;
    expect(large, greaterThan(small));
    tester.view.physicalSize = const Size(320, 600);
    for (final layout in NoteGalleryLayout.values) {
      for (final grouped in [false, true]) {
        await mount(layout, 280, groupByWork: grouped);
        expect(tester.takeException(), isNull);
        final tile = tester.getRect(find.byKey(const ValueKey('tile-note-0')));
        expect(tile.left, greaterThanOrEqualTo(0));
        expect(tile.right, lessThanOrEqualTo(320));
        expect(find.text('本页 8 则'), grouped ? findsOneWidget : findsNothing);
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('grid cards keep their natural content height', (tester) async {
    _viewport(tester, const Size(760, 600));
    final items = [_item('short'), _item('tall')];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteGalleryLayoutView(
            items: items,
            layout: NoteGalleryLayout.grid,
            cardWidth: 300,
            itemBuilder: (context, item, metrics) => SizedBox(
              key: ValueKey('natural-${item.note.id.value}'),
              height: item.note.id.value == 'short' ? 140 : 240,
              child: ColoredBox(
                color: Colors.teal,
                child: Text(item.note.id.value),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('natural-short'))).height,
      140,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('natural-tall'))).height,
      240,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final layout in NoteGalleryLayout.values) {
    testWidgets('grouped ${layout.name} builds nearby cards only', (
      tester,
    ) async {
      _viewport(tester, const Size(640, 420));
      final items = [
        for (var i = 0; i < 48; i++)
          _item(
            'note-$i',
            seriesId: 'series-$i',
            title: '作品 ${i.toString().padLeft(2, '0')}',
          ),
      ];
      final built = <AnnotationId>{};
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteGalleryLayoutView(
              items: items,
              layout: layout,
              groupByWork: true,
              cardWidth: 160,
              controller: controller,
              itemBuilder: (context, item, metrics) {
                built.add(item.note.id);
                return _tile(context, item, metrics);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(built.length, lessThan(10));
      expect(find.text('本页 1 则').hitTestable(), findsWidgets);
      expect(find.text('作品 47').hitTestable(), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('tile-note-47')),
        520,
        maxScrolls: 60,
      );
      expect(find.text('作品 47').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

Uint8List _pngHeader(int width, int height) {
  final bytes = Uint8List(33)
    ..setRange(0, 8, [137, 80, 78, 71, 13, 10, 26, 10]);
  final data = ByteData.sublistView(bytes);
  data.setUint32(8, 13);
  data.setUint32(12, 0x49484452);
  data.setUint32(16, width);
  data.setUint32(20, height);
  return bytes;
}

NoteGalleryItem _item(
  String id, {
  String seriesId = 'series',
  String? documentId,
  String title = '作品',
  bool sourceAvailable = true,
  String? savedSeriesId,
}) {
  final document = DocumentId(documentId ?? 'document-$id');
  final series = Series(id: SeriesId(seriesId), title: title);
  return NoteGalleryItem(
    LibraryEntry(
      series: series,
      publication: Publication(
        id: PublicationId('volume-$id'),
        seriesId: series.id,
        title: '卷册',
      ),
      document: Document(
        id: document,
        format: DocumentFormat.cbz,
        pageCount: 2,
      ),
    ),
    Annotation(
      id: id,
      documentId: document,
      pageId: 'page',
      kind: AnnotationKind.pageNote,
      body: id,
      source: AnnotationSourceSnapshot(
        seriesId: savedSeriesId == null ? null : SeriesId(savedSeriesId),
        seriesTitle: title,
        publicationTitle: '卷册',
      ),
      createdAt: DateTime(2026, 11, 10),
      updatedAt: DateTime(2026, 11, 10),
    ),
    sourceAvailable: sourceAvailable,
  );
}

Widget _tile(
  BuildContext context,
  NoteGalleryItem item,
  NoteGalleryTileMetrics metrics,
) => SizedBox(
  key: ValueKey('tile-${item.note.id.value}'),
  height: metrics.isList ? metrics.height : null,
  child: ColoredBox(
    color: Colors.teal,
    child: Center(child: Text(item.note.id.value)),
  ),
);

Rect _rect(SliverGridGeometry geometry) => Rect.fromLTWH(
  geometry.crossAxisOffset,
  geometry.scrollOffset,
  geometry.crossAxisExtent,
  geometry.mainAxisExtent,
);

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}
