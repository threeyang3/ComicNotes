import 'dart:async';

import 'package:comicnotes/app/app_bootstrap.dart';
import 'package:comicnotes/app/startup_progress.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('startup errors resolve after device and library preferences', (
    tester,
  ) async {
    final previous = AppLocale.current;
    addTearDown(() => AppLocale.current = previous);
    for (final language in ['ja', 'zh']) {
      tester.platformDispatcher.localesTestValue = [Locale(language)];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      AppLocale.current = AppLanguage.zh;
      await tester.pumpWidget(
        AppBootstrap(
          initialize: (_) async {
            if (language == 'zh') AppLocale.current = AppLanguage.ja;
            throw StateError('fixture');
          },
          errorMessage: () => tr('无法打开漫笺资料库，请检查设备存储后重试。'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('再試行'), findsOneWidget);
      expect(find.text(japaneseFor('无法打开漫笺资料库，请检查设备存储后重试。')!), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('startup paints before recovery and waits for it to finish', (
    tester,
  ) async {
    final ready = Completer<Widget>();
    late ValueChanged<StartupProgress> report;
    var starts = 0;
    await tester.pumpWidget(
      AppBootstrap(
        errorMessage: () => '无法打开资料库',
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
      const StartupProgress(
        StartupStage.offline,
        offline: OfflineRecoveryProgress(
          completed: 1,
          total: 3,
          verifiedBytes: 1024 * 1024,
          fileBytes: 2 * 1024 * 1024,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('正在检查离线文件：1 / 3'), findsOneWidget);
    expect(find.text('正在校验：1.0 / 2.0 MB'), findsOneWidget);
    final indicator = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(indicator.value, .5);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('资料库已打开'), findsNothing);
    ready.complete(const MaterialApp(home: Scaffold(body: Text('资料库已打开'))));
    await tester.pumpAndSettle();
    expect(find.text('资料库已打开'), findsOneWidget);
    expect(find.text('正在打开漫笺'), findsNothing);
    expect(starts, 1);
  });

  testWidgets('upgrade shows per-operation progress and clears old counts', (
    tester,
  ) async {
    final ready = Completer<Widget>();
    late ValueChanged<StartupProgress> report;
    await tester.pumpWidget(
      AppBootstrap(
        errorMessage: () => '无法打开资料库',
        initialize: (onProgress) {
          report = onProgress;
          return ready.future;
        },
      ),
    );
    double? progress() => tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .value;
    expect(progress(), isNull);
    expect(find.textContaining('升级步骤'), findsNothing);
    report(const StartupProgress(StartupStage.checkingSource));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('已用时 00:03'), findsOneWidget);
    expect(find.text('正在检查原资料库的完整性'), findsOneWidget);
    expect(find.text('升级步骤 1 / 6 · 请保持漫笺打开'), findsOneWidget);
    expect(progress(), isNull);
    report(
      const StartupProgress(
        StartupStage.copyingSnapshot,
        completedBytes: 29 << 20,
        totalBytes: 100 << 20,
      ),
    );
    await tester.pump();
    expect(find.text('正在备份升级前的数据库'), findsOneWidget);
    expect(find.text('升级步骤 2 / 6 · 请保持漫笺打开'), findsOneWidget);
    expect(find.text('29.0 / 100.0 MiB'), findsOneWidget);
    expect(find.text('29%'), findsOneWidget);
    expect(progress(), .29);
    report(const StartupProgress(StartupStage.checkingSnapshot));
    await tester.pump();
    expect(find.text('正在检查备份的完整性'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('MiB'), findsNothing);
    expect(progress(), isNull);
    report(
      const StartupProgress(
        StartupStage.hashingSnapshot,
        completedBytes: 999,
        totalBytes: 1000,
      ),
    );
    await tester.pump();
    expect(find.text('正在计算备份校验值'), findsOneWidget);
    expect(find.text('999 / 1000 B'), findsOneWidget);
    expect(find.text('99%'), findsOneWidget);
    expect(progress(), .999);
    report(
      const StartupProgress(
        StartupStage.migrating,
        fromVersion: 45,
        toVersion: 46,
      ),
    );
    await tester.pump();
    expect(find.text('正在升级资料库'), findsOneWidget);
    expect(find.text('数据库版本 45 → 46'), findsOneWidget);
    expect(progress(), isNull);
    report(const StartupProgress(StartupStage.checkingUpgrade));
    await tester.pump();
    expect(find.text('升级步骤 6 / 6 · 请保持漫笺打开'), findsOneWidget);
    expect(find.text('正在校验升级后的资料库'), findsOneWidget);
    report(const StartupProgress(StartupStage.openingHome));
    await tester.pump();
    expect(find.text('正在打开主页'), findsOneWidget);
    expect(find.textContaining('升级步骤'), findsNothing);
    ready.complete(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('large text fits narrow screens with Japanese progress', (
    tester,
  ) async {
    final locale = AppLocale.current;
    addTearDown(() => AppLocale.current = locale);
    tester.platformDispatcher.localesTestValue = [const Locale('ja')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(280, 320);
    addTearDown(tester.view.resetPhysicalSize);
    final ready = Completer<Widget>();
    await tester.pumpWidget(
      AppBootstrap(
        errorMessage: () => '无法打开资料库',
        initialize: (report) {
          report(
            const StartupProgress(
              StartupStage.copyingSnapshot,
              completedBytes: 1 << 30,
              totalBytes: 2 << 30,
            ),
          );
          return ready.future;
        },
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('更新前のデータベースをバックアップ中'), findsOneWidget);
    expect(find.text('経過時間 00:01'), findsOneWidget);
    expect(find.text('1.0 / 2.0 GiB'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ready.complete(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('retry and cancelling a pending restore start cleanly', (
    tester,
  ) async {
    final starts = <ValueChanged<StartupProgress>>[];
    var ready = Completer<Widget>();
    var cancelled = false;
    await tester.pumpWidget(
      AppBootstrap(
        errorMessage: () => '无法打开资料库',
        initialize: (onProgress) {
          starts.add(onProgress);
          return ready.future;
        },
        canCancelPendingRestore: () async => true,
        cancelPendingRestore: () async {
          cancelled = true;
        },
      ),
    );
    const copying = StartupProgress(
      StartupStage.copyingSnapshot,
      completedBytes: 3,
      totalBytes: 4,
    );
    starts.single(copying);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('75%'), findsOneWidget);
    ready.completeError(StateError('storage unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('75%'), findsNothing);
    ready = Completer<Widget>();
    await tester.tap(find.text('重新尝试'));
    await tester.pump();
    starts.first(copying);
    await tester.pump();
    expect(starts, hasLength(2));
    expect(find.text('正在准备资料库…'), findsOneWidget);
    expect(find.textContaining('已用时'), findsNothing);
    expect(find.text('75%'), findsNothing);
    starts.last(const StartupProgress(StartupStage.restoring));
    await tester.pump();
    expect(find.text('正在从备份恢复资料库'), findsOneWidget);
    ready.completeError(StateError('restore unavailable'));
    await tester.pumpAndSettle();
    ready = Completer<Widget>();
    await tester.tap(find.text('取消待执行恢复并保留原资料'));
    await tester.pump();
    expect(cancelled, isTrue);
    expect(starts, hasLength(3));
    expect(find.text('正在准备资料库…'), findsOneWidget);
    ready.complete(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('startup failure remains visible after initialization fails', (
    tester,
  ) async {
    final ready = Completer<Widget>();
    await tester.pumpWidget(
      AppBootstrap(
        errorMessage: () => '无法打开资料库',
        initialize: (_) => ready.future,
      ),
    );
    ready.completeError(StateError('storage unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('无法打开资料库'), findsOneWidget);
    expect(find.byType(CheckedModeBanner), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
