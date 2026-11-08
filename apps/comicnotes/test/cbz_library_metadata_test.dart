import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:archive/archive.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes/main.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('volume labels only append distinct titles for the same volume', () {
    const seriesId = SeriesId('test-series');
    String label(String title, {String? filename}) => volumeDisplayName(
      LibraryEntry(
        series: Series(id: seriesId, title: '测试作品'),
        publication: Publication(
          id: const PublicationId('test-volume'),
          seriesId: seriesId,
          number: 2,
          title: title,
        ),
        document: Document(
          id: const DocumentId('test-document'),
          format: DocumentFormat.cbz,
          pageCount: 12,
          title: filename,
        ),
      ),
      includeVolumeTitle: true,
    );

    expect(label('测试作品（０２）'), '第 2 卷');
    expect(label('台版 · 第 2 卷'), '第 2 卷');
    expect(label('第 2 卷 · 追逐星星'), '第 2 卷 · 追逐星星');
    expect(label('第 2 卷', filename: '测试作品 第02卷 - 追逐星星'), '第 2 卷 · 追逐星星');
    expect(label('第 2 卷', filename: '测试作品 第03卷 - 追逐星星'), '第 2 卷');
    expect(label('手工卷名', filename: '测试作品 第02卷 - 追逐星星'), '第 2 卷 · 手工卷名');
  });

  testWidgets(
    'real local CBZ imports metadata and refreshes its saved directory',
    (tester) async {
      tester.view.physicalSize = const Size(1350, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final root = Directory.systemTemp.createTempSync('comicinfo-library-');
      addTearDown(() => root.deleteSync(recursive: true));
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = SqliteLibraryCatalog(database);
      final source = File('${root.path}/文件名备用（台版）第99卷.cbz');
      final contents = ZipEncoder().encode(
        Archive()
          ..addFile(
            ArchiveFile.bytes(
              '0001.png',
              img.encodePng(img.Image(width: 32, height: 64)),
            ),
          )
          ..addFile(
            ArchiveFile.bytes(
              'ComicInfo.xml',
              utf8.encode('''
<ComicInfo>
  <Title>内嵌卷册标题</Title>
  <Series>内嵌漫画系列</Series>
  <Number>17</Number>
  <Writer>测试作者</Writer>
  <Penciller>测试绘者</Penciller>
  <Translator>测试译者</Translator>
  <Publisher>测试出版社</Publisher>
  <Year>2026</Year><Month>4</Month><Day>16</Day>
  <LanguageISO>zh</LanguageISO>
  <GTIN>9786260274078</GTIN>
  <Summary>卷册专属简介</Summary>
</ComicInfo>
'''),
            ),
          ),
      );
      source.writeAsBytesSync(contents);
      String sidecar(String chapterTitle) => jsonEncode({
        'version': 1,
        'format': 'cbz',
        'sha256': sha256.convert(contents).toString(),
        'fields': {
          'title': {'value': '不覆盖内嵌标题'},
          'original_title': {'value': '外掛の原題'},
          'original_language': {'value': 'ja'},
        },
        'chapters': [
          {
            'title': chapterTitle,
            'start': {'index': 0, 'resource': '0001.png'},
          },
        ],
      });
      File('${source.path}.mangatag.json').writeAsStringSync(sidecar('第一話'));
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          documentsDirectory: '${root.path}/managed',
          selectCbzPath: () async => source.path,
        ),
      );
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();

      await tester.runAsync(
        () => tester.tap(find.widgetWithText(FilledButton, '导入漫画')),
      );
      await _pumpUntil(tester, () => catalog.entries.isNotEmpty);
      await tester.pumpAndSettle();
      final entry = catalog.entries.single;
      expect(entry.series.title, '内嵌漫画系列');
      expect(entry.series.author, '测试作者');
      expect(entry.series.originalTitle, '外掛の原題');
      expect(entry.series.description, isNull);
      expect(entry.publication.title, '内嵌卷册标题');
      expect(entry.publication.number, 17);
      expect(entry.publication.releaseDate, DateTime.utc(2026, 4, 16));
      expect(entry.document.title, '内嵌卷册标题');
      expect(entry.edition, '台版');
      expect(entry.editionIsManual, isFalse);
      final documentId = entry.document.id;
      final importedChapters = catalog.chapterCache(documentId)!;
      expect(importedChapters.sourceVersion, isNotEmpty);
      expect(importedChapters.chapters, [(title: '第一話', pageIndex: 0)]);

      catalog.saveSeries(
        Series(id: entry.series.id, title: entry.series.title, author: '手工作者'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('内嵌漫画系列').first);
      await tester.pumpAndSettle();
      final volumeTitle = find.text('第 17 卷 · 内嵌卷册标题');
      expect(volumeTitle, findsOneWidget);
      final metadata = find.byTooltip('查看书目信息');
      expect(metadata, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(volumeTitle));
      await tester.pump();
      expect(metadata, findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(metadata);
        await tester.pump();
      });
      await mouse.removePointer();
      final dialog = find.byType(Dialog);
      Finder inDialog(String value) =>
          find.descendant(of: dialog, matching: find.text(value));
      await _pumpUntil(tester, () => inDialog('测试出版社').evaluate().isNotEmpty);
      expect(inDialog('内嵌卷册标题'), findsOneWidget);
      expect(inDialog('手工作者'), findsOneWidget);
      expect(inDialog('测试绘者'), findsOneWidget);
      expect(inDialog('测试译者'), findsOneWidget);
      expect(inDialog('9786260274078'), findsOneWidget);
      expect(inDialog('2026-04-16'), findsOneWidget);
      expect(inDialog('卷册专属简介'), findsOneWidget);
      expect(inDialog('外掛の原題'), findsOneWidget);

      await tester.tap(inDialog('完成'));
      await tester.pumpAndSettle();
      Future<void> openDirectory() => tester.runAsync(() async {
        await tester.tap(find.widgetWithText(TextButton, '聚合目录'));
        await tester.pumpAndSettle();
      });
      await openDirectory();
      expect(inDialog('第一話'), findsOneWidget);
      expect(
        catalog.chapterCache(documentId)?.sourceVersion,
        importedChapters.sourceVersion,
      );
      await tester.tap(find.byTooltip('关闭聚合目录'));
      await tester.pumpAndSettle();

      final managedPath = entry.replica!.locator.value;
      File('$managedPath.mangatag.json').writeAsStringSync(sidecar('更新後の第一話'));
      await openDirectory();
      await _pumpUntil(tester, () => inDialog('更新後の第一話').evaluate().isNotEmpty);
      expect(inDialog('第一話'), findsNothing);
      expect(inDialog('第 1 页'), findsOneWidget);
      final refreshed = catalog.chapterCache(documentId)!;
      expect(refreshed.sourceVersion, isNot(importedChapters.sourceVersion));
      expect(refreshed.chapters, [(title: '更新後の第一話', pageIndex: 0)]);
      expect(catalog.entries.single.progress, isNull);
      expect(source.readAsBytesSync(), contents);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  }
  expect(ready(), isTrue);
}
