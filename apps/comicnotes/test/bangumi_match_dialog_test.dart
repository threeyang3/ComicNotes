import 'dart:async';

import 'package:comicnotes/features/discovery/bangumi_match_dialog.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/bangumi_subjects.dart';

void main() {
  testWidgets('a standalone manga can be selected without a series label', (
    tester,
  ) async {
    SeriesMetadata? applied;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                applied = await showBangumiMatchDialog(
                  context,
                  title: '再见绘梨',
                  search: (_) async => [
                    SeriesMetadata.parse(bangumiGoodbyeEri),
                  ],
                );
              },
              child: const Text('打开匹配'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开匹配'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '搜索'));
    await tester.pumpAndSettle();
    expect(find.text('漫画单行本'), findsOneWidget);
    expect(find.text('漫画系列'), findsNothing);
    expect(find.text('连载已完结'), findsNothing);
    await tester.tap(find.byType(BangumiCandidateRow));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '匹配此作品'));
    await tester.pumpAndSettle();
    expect(applied?.id, 377599);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing a search cannot apply a stale Bangumi candidate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(440, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final initial = Completer<List<SeriesMetadata>>();
    const originalTitle = '架空原題がとても長い漫画シリーズの名前で、別の作品と比較したいときの長い原題';
    final current = SeriesMetadata.parse({
      'id': 31,
      'type': 1,
      'series': true,
      'platform': '漫画',
      'name': originalTitle,
      'name_cn': '新候选',
      'infobox': [
        {'key': '出版社', 'value': '示例出版'},
      ],
    });
    final stale = SeriesMetadata({'id': 30, 'name': '过期候选'});
    final queries = <String>[];
    var retries = 0;
    SeriesMetadata? applied;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                applied = await showBangumiMatchDialog(
                  context,
                  title: '初始系列名',
                  search: (query) {
                    queries.add(query);
                    return switch (query) {
                      '初始系列名' => initial.future,
                      '无结果' => Future.value([]),
                      _ when retries++ == 0 => Future.error(
                        const FormatException('请选择漫画系列条目。'),
                      ),
                      _ => Future.value([current]),
                    };
                  },
                );
              },
              child: const Text('打开匹配'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开匹配'));
    await tester.pumpAndSettle();
    expect(queries, isEmpty);
    await tester.tap(find.widgetWithText(OutlinedButton, '搜索'));
    await tester.pump();
    expect(queries, ['初始系列名']);
    expect(find.text('正在搜索 Bangumi'), findsOneWidget);

    final search = find.byKey(const ValueKey('bangumi-match-search'));
    await tester.enterText(search, '无结果');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('未找到漫画条目'), findsOneWidget);
    expect(find.text('无结果'), findsOneWidget);

    await tester.enterText(search, '修正后的标题');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('请选择漫画系列条目。'), findsOneWidget);
    expect(find.text('修正后的标题'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '搜索'));
    await tester.pumpAndSettle();
    expect(queries, ['初始系列名', '无结果', '修正后的标题', '修正后的标题']);
    expect(find.text('新候选'), findsOneWidget);
    final original = tester.widget<Text>(find.text(originalTitle));
    expect(original.maxLines, 1);
    expect(original.overflow, TextOverflow.ellipsis);
    expect(find.text('漫画系列'), findsOneWidget);
    expect(find.text('示例出版'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, '匹配此作品');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tester.tap(find.text('新候选'));
    initial.complete([stale]);
    await tester.pumpAndSettle();
    expect(find.text('过期候选'), findsNothing);
    expect(applied, isNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(applied?.id, current.id);
    expect(tester.takeException(), isNull);
  });
}
