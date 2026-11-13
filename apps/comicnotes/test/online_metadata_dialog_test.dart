import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_dialog.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

class _StubSearcher implements OnlineMetadataSearcher {
  int calls = 0;
  @override
  Future<List<OnlineMetadataCandidate>> search(
    OnlineMetadataSource source,
    String query, {
    bool refresh = false,
    int? volume,
  }) async {
    calls++;
    expect(source, OnlineMetadataSource.ndl);
    expect(query.trim(), isNotEmpty);
    return const [
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.ndl,
        id: 'test-record',
        title: 'テスト漫画 第1巻',
        volume: '1',
        language: 'ja',
        author: '来源作者',
        publisher: '日本出版社',
        publicationDate: '2024-09-03',
        isbn: '9780306406157',
        url: 'https://ndlsearch.ndl.go.jp/books/test',
      ),
    ];
  }

  @override
  void close() {}
}

void main() {
  for (final size in [const Size(1000, 850), const Size(390, 844)]) {
    testWidgets('online review is draft-only at ${size.width.toInt()}px', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = EditorialSession(
        catalog: fixture.catalog,
        document: fixture.document,
        native: EditorialTestNative(),
        localPath: null,
      );
      // A deliberate user clear is not an empty unprotected field.
      session.setField(EditorialField.japanesePublisher, null);
      final stub = _StubSearcher();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (context) => OnlineMetadataReviewDialog(
                    session: session,
                    searcher: stub,
                  ),
                ),
                child: const Text('打开在线整理'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开在线整理'));
      await tester.pumpAndSettle();
      expect(find.text('在线匹配单本资料'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('检索'));
      await tester.pumpAndSettle();
      expect(stub.calls, 1);
      final candidate = find.widgetWithText(ListTile, 'テスト漫画 第1巻');
      expect(candidate, findsOneWidget);
      await tester.ensureVisible(candidate);
      await tester.tap(candidate);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('日版出版社'),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('online-metadata-review')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.textContaining('已人工编辑或明确清空'), findsWidgets);
      expect(find.textContaining('采用 2 项到草稿'), findsOneWidget);

      await tester.ensureVisible(find.textContaining('采用 2 项到草稿'));
      await tester.tap(find.textContaining('采用 2 项到草稿'));
      await tester.pumpAndSettle();
      expect(
        session.history.current.metadata[EditorialField.japaneseIsbn],
        '9780306406157',
      );
      expect(
        session.history.current.metadata[EditorialField.japaneseReleaseDate],
        '2024-09-03',
      );
      expect(
        session.history.current.metadata.containsKey(
          EditorialField.japanesePublisher,
        ),
        isTrue,
      );
      expect(
        session.history.current.metadata[EditorialField.japanesePublisher],
        isNull,
      );
      expect(session.displayedFields[EditorialField.writer], '手工作者');
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
