import 'package:comicnotes/features/library/series_resource_overview.dart';
import 'package:comicnotes/features/library/series_resource_overview_panel.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('resource bar scopes file counts and discloses internal gaps', (
    tester,
  ) async {
    const longFilename = '台湾版珍藏特刊与附录附赠插画以及未收入单行本的加笔故事.cbz';
    final taiwanOne = _entry('tw-one', number: 1, edition: '台版', readAt: 1);
    final taiwanThree = _entry('tw-three', number: 3, edition: '台版');
    final japanese = _entry('jp-two', number: 2, edition: '日版');
    final special = _entry(
      'tw-special',
      title: '番外篇',
      fileTitle: longFilename,
      edition: '台版',
      type: PublicationType.special,
    );
    Future<void> showFiles(List<LibraryEntry> entries, String edition) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SeriesResourceOverviewPanel(
              scope: SeriesResourceEdition.fromEntries(edition, entries, {
                japanese.document.id,
              }),
              scopeLabel: edition,
            ),
          ),
        ),
      );
      await tester.tap(find.text('查看文件'));
      await tester.pumpAndSettle();
    }

    await showFiles([special, taiwanThree, taiwanOne], '台版');
    expect(find.text('台版 · 3 个文件'), findsOneWidget);
    expect(find.text('第 2 卷未登记'), findsOneWidget);
    final first = find.text('第 1 卷');
    final third = find.text('第 3 卷');
    final review = find.text('特殊或待核对（1）');
    final filename = find.byTooltip(longFilename);
    final missing = find.text('无本机副本');
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(third).dy));
    expect(tester.getTopLeft(third).dy, lessThan(tester.getTopLeft(review).dy));
    expect(
      tester.getTopLeft(review).dy,
      lessThan(tester.getTopLeft(filename).dy),
    );
    expect(missing, findsNWidgets(3));
    expect(
      tester.getTopLeft(missing.first).dx,
      greaterThan(tester.getTopLeft(first).dx),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(288, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(missing.first).dy,
      greaterThan(tester.getBottomLeft(first).dy),
    );
    expect(tester.getRect(filename).right, lessThan(288));
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('文件清单'), findsNothing);
    await showFiles([japanese], '日版');
    expect(find.text('日版 · 1 个文件'), findsOneWidget);
    expect(find.text('有本机副本'), findsOneWidget);
    expect(review, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a long inventory builds visible rows and reaches the last file',
    (tester) async {
      final entries = [
        for (var number = 1; number <= 220; number++)
          _entry('file-$number', number: number, edition: '东立'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SeriesResourceOverviewPanel(
              scope: SeriesResourceEdition.fromEntries('东立', entries, {}),
              scopeLabel: '东立',
            ),
          ),
        ),
      );
      await tester.tap(find.text('查看文件'));
      await tester.pumpAndSettle();
      expect(find.text('东立 · 220 个文件'), findsOneWidget);
      expect(find.text('第 220 卷'), findsNothing);
      expect(find.text('无本机副本').evaluate().length, lessThan(40));
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('第 220 卷').hitTestable(), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('查看文件').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'groups distinct documents and counts each numbered edition slot once',
    () {
      final taiwanOne = _entry('tw-one', number: 1, edition: '臺版');
      final taiwanScan = _entry('tw-one-other', number: 1, edition: '台版');
      final taiwanThree = _entry('tw-three', number: 3, edition: '台版');
      final japaneseTwo = _entry('jp-two', number: 2, edition: '日版');
      final unknownOne = _entry('unknown-one', number: 1, title: '日版 第1卷');
      final unknownFour = _entry('unknown-four', number: 4);
      final overview = SeriesResourceOverview(
        [
          taiwanOne,
          taiwanOne,
          taiwanScan,
          taiwanThree,
          japaneseTwo,
          unknownOne,
          unknownFour,
        ],
        availableLocalDocuments: {
          taiwanScan.document.id,
          japaneseTwo.document.id,
          const DocumentId('unrelated'),
        },
      );
      final taiwan = overview.editions.singleWhere(
        (item) => item.edition == '台版',
      );
      final japanese = overview.editions.singleWhere(
        (item) => item.edition == '日版',
      );
      final unknown = overview.editions.singleWhere(
        (item) => item.edition == null,
      );

      expect(overview.fileCount, 6);
      expect(overview.localFileCount, 2);
      expect(taiwan.fileCount, 3);
      expect(taiwan.registeredVolumes, [1, 3]);
      expect(taiwan.localVolumes, [1]);
      expect(taiwan.localFileCount, 1);
      expect(taiwan.availableLocalDocuments, {taiwanScan.document.id});
      expect(taiwan.gaps, [(first: 2, last: 2)]);
      expect(japanese.registeredVolumes, [2]);
      expect(japanese.localVolumes, [2]);
      expect(japanese.gaps, isEmpty);
      expect(unknown.registeredVolumes, [1, 4]);
      expect(unknown.gaps, isEmpty);
    },
  );

  test('keeps parts, combined books and unconfirmed numbers separate', () {
    final normalTwo = _entry('ordinary-two', number: 2, edition: '台版');
    final normalSix = _entry('ordinary-six', number: 6, edition: '台版');
    final special = _entry(
      'special',
      number: 3,
      edition: '台版',
      type: PublicationType.special,
    );
    final combined = _entry(
      'combined',
      number: 4,
      edition: '台版',
      fileTitle: '合訂本 第4卷',
    );
    final part = _entry('part', number: 5, edition: '台版', title: '第5卷（上）');
    final unconfirmed = _entry('legacy', edition: '台版', title: '第 8 卷');
    final overview = SeriesResourceOverview(
      [normalTwo, normalSix, special, combined, part, unconfirmed],
      availableLocalDocuments: {part.document.id},
    );
    final edition = overview.editions.single;

    expect(edition.registeredVolumes, [2, 6]);
    expect(edition.otherEntries, [special, combined, part, unconfirmed]);
    expect(edition.localVolumes, isEmpty);
    expect(edition.localFileCount, 1);
    expect(edition.canCompareNumbering, isFalse);
    expect(edition.gaps, isEmpty);
  });

  test(
    'compacts internal gaps without inferring missing leading or tail volumes',
    () {
      final overview = SeriesResourceOverview([
        _entry('five', number: 5, edition: '台版'),
        _entry('six', number: 6, edition: '台版'),
        _entry('eight', number: 8, edition: '台版'),
        _entry('far', number: 9000000000000000, edition: '台版'),
      ], availableLocalDocuments: const {});

      expect(overview.editions.single.gaps, [
        (first: 7, last: 7),
        (first: 9, last: 8999999999999999),
      ]);
    },
  );

  test(
    'uses completion flags and latest progress without inferring earlier reading',
    () {
      final completed = _entry(
        'done',
        number: 2,
        edition: '台版',
        readAt: 1,
        completed: true,
      );
      final stale = _entry(
        'continued',
        number: 6,
        edition: '台版',
        readAt: 2,
        completed: true,
      );
      final latest = _entry('continued', number: 6, edition: '台版', readAt: 3);
      final special = _entry(
        'special',
        edition: '日版',
        type: PublicationType.special,
        readAt: 4,
        completed: true,
      );
      final overview = SeriesResourceOverview([
        completed,
        stale,
        latest,
        special,
      ], availableLocalDocuments: const {});
      final taiwan = overview.editions.singleWhere(
        (item) => item.edition == '台版',
      );
      final japanese = overview.editions.singleWhere(
        (item) => item.edition == '日版',
      );

      expect(overview.fileCount, 3);
      expect(overview.lastRead, special);
      expect(taiwan.lastRead, latest);
      expect(taiwan.completedVolumes, [2]);
      expect(taiwan.completedFileCount, 1);
      expect(japanese.completedVolumes, isEmpty);
      expect(japanese.completedFileCount, 1);
      final primary = overview.primaryReadingEditions.single;
      expect(primary.edition, '台版');
      expect(primary.entries, [completed, latest]);
      expect(primary.completedFileCount, 1);
      expect(primary.lastRead, latest);
    },
  );
}

final _series = Series(id: const SeriesId('series'), title: '漫画');

LibraryEntry _entry(
  String id, {
  int? number,
  String? edition,
  String? title,
  String? fileTitle,
  PublicationType type = PublicationType.volume,
  int? readAt,
  bool completed = false,
}) {
  final documentId = DocumentId(id);
  return LibraryEntry(
    series: _series,
    publication: Publication(
      id: PublicationId(id),
      seriesId: _series.id,
      title: title ?? id,
      type: type,
      number: number,
    ),
    document: Document(
      id: documentId,
      title: fileTitle,
      format: DocumentFormat.cbz,
      pageCount: 12,
    ),
    edition: edition,
    progress: readAt == null
        ? null
        : DocumentProgress(
            documentId: documentId,
            pageIndex: 11,
            updatedAt: DateTime.utc(2026, 11, readAt),
            completed: completed,
          ),
  );
}
