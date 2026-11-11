import 'package:comicnotes/features/companions/companion_dialog.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'companion_fixture.dart';
import 'editorial_fixture.dart';

void main() {
  for (final width in [1000.0, 390.0]) {
    testWidgets(
      'companion target UI fits ${width.toInt()}px without network on open',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final f = (await tester.runAsync(CompanionFixture.create))!;
        addTearDown(() => tester.runAsync(f.close));
        f.session.setField(EditorialField.publisher, 'unsaved');
        final requests = f.remote.requestCount;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) =>
                        CompanionDialog(session: f.session, environment: f.env),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('外挂资料与文件位置'), findsOneWidget);
        expect(find.textContaining('有未保存草稿'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.ancestor(
                  of: find.text('写入所选位置'),
                  matching: find.byWidgetPredicate(
                    (widget) => widget is FilledButton,
                  ),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(f.remote.requestCount, requests);
        expect(f.storage.creates, 0);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('返回编辑器'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'isolated editor without composition does not invent a writable cloud target',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = EditorialSession(
        catalog: fixture.catalog,
        document: fixture.document,
        native: EditorialTestNative(),
        localPath: null,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCompanionDialog(context, session),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('没有装配文件来源服务'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
