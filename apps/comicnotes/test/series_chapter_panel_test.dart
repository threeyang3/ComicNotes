import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'series detail reads a single volume or an ordered chapter list',
    (tester) async {
      tester.view.physicalSize = const Size(1320, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const seriesId = SeriesId('chapter-series');
      const seriesTitle = '目录测试系列';
      final progress = DocumentProgress(
        documentId: const DocumentId('volume-1'),
        pageIndex: 7,
        updatedAt: DateTime.utc(2026),
      );
      final catalog = MemoryLibraryCatalog([
        for (final number in [3, 1, 2])
          LibraryEntry(
            series: Series(id: seriesId, title: seriesTitle),
            publication: Publication(
              id: PublicationId('publication-$number'),
              seriesId: seriesId,
              number: number,
              title: '第 $number 卷',
            ),
            document: Document(
              id: DocumentId('volume-$number'),
              format: DocumentFormat.cbz,
              pageCount: 20,
            ),
            progress: number == 1 ? progress : null,
          ),
      ]);

      final requested = <DocumentId>[];
      final closed = <DocumentId>[];
      var volumeTwoMissing = true;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          openDocument: (id) async {
            requested.add(id);
            if (id.value == 'volume-2' && volumeTwoMissing) {
              throw const ComicDocumentException('Missing fixture');
            }
            final number = int.parse(id.value.split('-').last);
            return _DirectoryDocument(
              id,
              ComicChapter(title: '第 $number 话开头', pageIndex: number * 4),
              () => closed.add(id),
            );
          },
        ),
      );
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(seriesTitle).first);
      await tester.pumpAndSettle();
      expect(requested, isEmpty);

      await tester.tap(
        find.text('第 1 卷'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看本卷目录…'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));
      const first = DocumentId('volume-1');
      const second = DocumentId('volume-2');
      const third = DocumentId('volume-3');
      expect(requested, [first]);
      expect(closed, [first]);
      expect(inDialog('第 1 话开头'), findsOneWidget);
      expect(inDialog('第 5 页'), findsOneWidget);
      expect(inDialog('第 3 话开头'), findsNothing);

      await tester.tap(inDialog('全部卷册'));
      await tester.pumpAndSettle();
      expect(requested, [first, second, third]);
      expect(closed, [first, third]);
      expect(inDialog('重试'), findsOneWidget);
      expect(inDialog('第 3 话开头'), findsOneWidget);
      expect(inDialog('第 13 页'), findsOneWidget);
      expect(
        tester.getTopLeft(inDialog('第 1 话开头')).dy,
        lessThan(tester.getTopLeft(inDialog('第 3 话开头')).dy),
      );

      volumeTwoMissing = false;
      await tester.tap(inDialog('重试'));
      await tester.pumpAndSettle();
      expect(requested, [first, second, third, second]);
      expect(inDialog('第 2 话开头'), findsOneWidget);
      expect(inDialog('第 9 页'), findsOneWidget);
      expect(
        tester.getTopLeft(inDialog('第 2 话开头')).dy,
        lessThan(tester.getTopLeft(inDialog('第 3 话开头')).dy),
      );
      expect(inDialog('重试'), findsNothing);
      await tester.tap(find.byTooltip('关闭聚合目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '聚合目录'));
      await tester.pumpAndSettle();
      expect(requested, [first, second, third, second]);
      for (final number in [1, 2, 3]) {
        expect(inDialog('第 $number 话开头'), findsOneWidget);
      }
      expect(
        catalog.entries.singleWhere((e) => e.document.id == first).progress,
        same(progress),
      );
      expect(catalog.entries.where((e) => e.progress != null), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _DirectoryDocument extends ComicDocument implements ComicInfoDocument {
  _DirectoryDocument(this.id, ComicChapter chapter, this.onClose)
    : embeddedComicInfo = ComicInfo(chapters: [chapter]);

  @override
  final DocumentId id;
  @override
  final ComicInfo embeddedComicInfo;
  final VoidCallback onClose;

  @override
  String get fingerprint => 'fixture-${id.value}';
  @override
  List<ComicPage> get pages => throw StateError('Chapter view requested pages');
  @override
  List<DocumentPage> get documentPages =>
      throw StateError('Chapter view requested page mappings');
  @override
  Future<Uint8List> readPage(int index) async =>
      throw StateError('Chapter view requested page $index');
  @override
  void close() => onClose();
}
