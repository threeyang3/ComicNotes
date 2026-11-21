import 'package:comicnotes/features/library/publication_editor.dart';
import 'package:comicnotes/features/library/publication_names.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'manual volume title is validated, saved and visible with its number',
    (tester) async {
      final entry = _book();
      final catalog = MemoryLibraryCatalog([entry]);
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await editPublicationTitle(context, catalog, entry);
                },
                child: const Text('修改'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('修改'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('publication-title-field'));
      final fullName = find.byKey(
        const ValueKey('publication-full-title-field'),
      );
      expect(publicationFullName(entry), '风之谷 第03卷 - 王虫的森林.cbz');
      await tester.tap(find.text('按文件名生成'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(field).controller!.text,
        '第 3 卷 · 王虫的森林',
      );
      expect(catalog.entries.single.publication.title, '第 3 卷');
      await tester.enterText(field, '  ');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请输入卷名'), findsOneWidget);
      expect(catalog.entries.single.publication.title, '第 3 卷');
      await tester.enterText(field, '王虫的森林');
      await tester.enterText(fullName, '风之谷第 3 卷收藏版');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(
        volumeDisplayName(
          catalog.entries.single,
          includeSeries: true,
          includeVolumeTitle: true,
        ),
        '风之谷 · 王虫的森林',
      );
      expect(catalog.entries.single.document.title, 'original.cbz');
      expect(publicationFullName(catalog.entries.single), '风之谷第 3 卷收藏版');
      expect(
        originalVolumeFilename(catalog.entries.single),
        '风之谷 第03卷 - 王虫的森林.cbz',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel leaves the original volume title intact', (tester) async {
    final entry = _book();
    final catalog = MemoryLibraryCatalog([entry]);
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await editPublicationTitle(context, catalog, entry);
              },
              child: const Text('修改'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('publication-title-field')),
      '未保存标题',
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(catalog.entries.single.publication.title, '第 3 卷');
  });

  testWidgets(
    'content type is saved for all formats of one stored publication',
    (tester) async {
      final original = _book();
      final variant = LibraryEntry(
        series: original.series,
        publication: original.publication,
        document: Document(
          id: const DocumentId('pdf-variant'),
          format: DocumentFormat.pdf,
          pageCount: 21,
        ),
        edition: '扫描版',
      );
      final database = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      catalog.add(original);
      catalog.add(variant);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    editPublicationTitle(context, catalog, original),
                child: const Text('调整'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('调整'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('publication-title-field')),
        '制作原画选',
      );
      await tester.tap(find.text('画集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final stored = catalog.browseEntries;
      expect(
        stored.map((entry) => entry.document.id),
        unorderedEquals([original.document.id, variant.document.id]),
      );
      expect(stored.map((entry) => entry.publication.id).toSet(), {
        original.publication.id,
      });
      expect(stored.map((entry) => entry.publication.type).toSet(), {
        PublicationType.artbook,
      });
      expect(stored.map(volumeNumber), [null, null]);
      expect(stored.map(volumeDisplayName), ['制作原画选', '制作原画选']);
      expect(catalog.browseDocument(variant.document.id)?.edition, '扫描版');
      expect(tester.takeException(), isNull);
    },
  );
}

LibraryEntry _book() => LibraryEntry(
  series: Series(id: const SeriesId('series'), title: '风之谷'),
  publication: const Publication(
    id: PublicationId('volume'),
    seriesId: SeriesId('series'),
    title: '第 3 卷',
    number: 3,
  ),
  originLocations: const ['/漫画/风之谷 第03卷 - 王虫的森林.cbz'],
  document: Document(
    id: const DocumentId('document'),
    format: DocumentFormat.cbz,
    title: 'original.cbz',
    pageCount: 10,
  ),
);
