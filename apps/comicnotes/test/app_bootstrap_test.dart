import 'dart:async';

import 'package:comicnotes/app/app_bootstrap.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('startup paints before recovery and waits for it to finish', (
    tester,
  ) async {
    final ready = Completer<Widget>();
    late ValueChanged<OfflineRecoveryProgress> report;
    var starts = 0;
    await tester.pumpWidget(
      AppBootstrap(
        errorMessage: '无法打开资料库',
        initialize: (onProgress) {
          // Initialization starts after the first startup frame was built.
          expect(find.text('正在打开漫笺'), findsOneWidget);
          starts++;
          report = onProgress;
          return ready.future;
        },
      ),
    );
    expect(starts, 1);
    expect(find.byType(CheckedModeBanner), findsNothing);
    expect(find.text('资料库已打开'), findsNothing);
    report(
      const OfflineRecoveryProgress(
        completed: 1,
        total: 3,
        verifiedBytes: 1024 * 1024,
        fileBytes: 2 * 1024 * 1024,
      ),
    );
    await tester.pump();
    expect(find.text('正在检查离线文件：1 / 3'), findsOneWidget);
    expect(find.text('正在校验：1.0 / 2.0 MB'), findsOneWidget);
    final indicator = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(indicator.value, .5);
    expect(find.text('资料库已打开'), findsNothing);
    ready.complete(const MaterialApp(home: Scaffold(body: Text('资料库已打开'))));
    await tester.pumpAndSettle();
    expect(find.text('资料库已打开'), findsOneWidget);
    expect(find.text('正在打开漫笺'), findsNothing);
    expect(starts, 1);
  });

  testWidgets('startup failure remains visible after initialization fails', (
    tester,
  ) async {
    final ready = Completer<Widget>();
    await tester.pumpWidget(
      AppBootstrap(errorMessage: '无法打开资料库', initialize: (_) => ready.future),
    );
    ready.completeError(StateError('storage unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('无法打开资料库'), findsOneWidget);
    expect(find.byType(CheckedModeBanner), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
