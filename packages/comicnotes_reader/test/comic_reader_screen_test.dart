import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('double page mode keeps the cover alone and pairs later pages', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();

    await _choose(tester, 'Double page');
    expect(find.text('1 / 4'), findsOneWidget);

    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 4'), findsOneWidget);
    expect(document.readPages, containsAll([0, 1, 2]));
  });

  testWidgets('right-to-left mode reverses visual pages and next control', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();

    await _choose(tester, 'Double page');
    await _choose(tester, 'Right to left');

    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 4'), findsOneWidget);
  });

  testWidgets('supports vertical paging and toggling wide page split', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(3);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();
    await _choose(tester, 'Vertical paging');

    await tester.drag(find.byType(PageView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    await _choose(tester, 'Split wide pages');
  });

  testWidgets('supports a lazy vertical continuous stream', (tester) async {
    await _setViewport(tester);
    final document = _TestDocument(5);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();
    await _choose(tester, 'Vertical continuous');

    expect(find.byType(ListView), findsOneWidget);
    expect(document.readPages, contains(0));
  });
}

Future<void> _choose(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('Reading layout'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label), warnIfMissed: false);
  await tester.pumpAndSettle();
}

Future<void> _setViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _TestDocument implements ComicDocument {
  _TestDocument(int count)
    : pages = List.generate(
        count,
        (index) =>
            ComicPage(index: index, name: 'page${index + 1}.png', size: 68),
      );

  static final _png = Uint8List.fromList(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p3sAAAAASUVORK5CYII=',
    ),
  );
  final List<int> readPages = [];

  @override
  String get path => 'memory.cbz';

  @override
  final List<ComicPage> pages;

  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    return _png;
  }

  @override
  void close() {}
}
