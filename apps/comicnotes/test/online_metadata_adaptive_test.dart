import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_dialog.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets(
      'narrow matching uses shared controls and a full detail pane, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(390, 820);
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: 250);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final fixture = EditorialFixture();
        addTearDown(fixture.close);
        final session = EditorialSession(
          catalog: fixture.catalog,
          document: fixture.document,
          native: EditorialTestNative(),
          localPath: null,
        );
        session.setField(EditorialField.japanesePublisher, null);
        final search = _Search();
        await _mount(tester, session, search, dark: dark, scale: 1.2);
        expect(search.calls, 0);
        expect(
          find.byType(CNDropdownButtonFormField<OnlineMetadataSource>),
          findsOneWidget,
        );
        expect(
          find.byType(CNDropdownButtonFormField<OnlineEditionScope>),
          findsOneWidget,
        );
        await tester.tap(find.text('检索'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, '测试系列 第1卷'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('online-back-to-candidates')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('online-metadata-review')),
          findsOneWidget,
        );
        expect(find.widgetWithText(ListTile, '测试系列 第1卷'), findsNothing);
        final reviewScrollable = find
            .descendant(
              of: find.byKey(const ValueKey('online-metadata-review')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('online-field-japanesePublisher')),
          100,
          scrollable: reviewScrollable,
        );
        final field = tester.widget<CNCheckboxListTile>(
          find.byKey(const ValueKey('online-field-japanesePublisher')),
        );
        expect(field.value, isFalse);
        expect(tester.getRect(find.text('取消')).bottom, lessThanOrEqualTo(570));
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.byKey(const ValueKey('online-back-to-candidates')),
        );
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ListTile, '测试系列 第1卷'), findsOneWidget);
        expect(search.calls, 1);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(fixture.catalog.editorialContent(editorialBook), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'empty search is a neutral status; request failure remains an error',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = EditorialSession(
        catalog: fixture.catalog,
        document: fixture.document,
        native: EditorialTestNative(),
        localPath: null,
      );
      final search = _Search()..empty = true;
      await _mount(tester, session, search);
      await tester.tap(find.text('检索'));
      await tester.pumpAndSettle();
      final empty = tester.widget<Text>(find.textContaining('没有检索到候选'));
      final context = tester.element(find.byType(OnlineMetadataReviewDialog));
      expect(empty.style?.color, CNPalette.of(context).textSecondary);
      search.fail = true;
      await tester.tap(find.text('检索'));
      await tester.pumpAndSettle();
      final failure = tester.widget<Text>(find.textContaining('检索失败：'));
      expect(failure.style?.color, Theme.of(context).colorScheme.error);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _mount(
  WidgetTester tester,
  EditorialSession session,
  _Search search, {
  bool dark = false,
  double scale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
        platform: TargetPlatform.macOS,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<bool>(
              context: context,
              builder: (_) => OnlineMetadataReviewDialog(
                session: session,
                searcher: search,
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

class _Search implements OnlineMetadataSearcher {
  int calls = 0;
  bool empty = false;
  bool fail = false;
  @override
  Future<List<OnlineMetadataCandidate>> search(
    OnlineMetadataSource source,
    String query, {
    bool refresh = false,
    int? volume,
  }) async {
    calls++;
    if (fail) throw StateError('Synthetic source error');
    if (empty) return const [];
    return const [
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.ndl,
        id: 'fixture',
        title: '测试系列 第1卷',
        volume: '1',
        language: 'ja',
        author: '来源作者',
        publisher: '日本出版社',
        isbn: '9780306406157',
        publicationDate: '2024-09-03',
      ),
    ];
  }

  @override
  void close() {}
}
