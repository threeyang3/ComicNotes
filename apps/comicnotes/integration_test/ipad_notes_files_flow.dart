import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// XCUITest drives the system Files picker while Flutter drives the workspace.
Future<void> exerciseIPadNotesFiles(WidgetTester tester, Directory run) async {
  final enabledExport = find.byWidgetPredicate(
    (widget) =>
        widget is CNPopupMenuButton &&
        widget.key == const ValueKey('notes-export-menu') &&
        widget.enabled,
  );

  Set<String> stages() => {
    for (final file in Directory.systemTemp.listSync())
      if (p.basename(file.path).startsWith('manjian-notes-export-')) file.path,
  };

  final initialStages = stages();
  expect(enabledExport, findsOneWidget);
  await File(
    p.join(run.path, 'files-ready'),
  ).writeAsString('$pid', flush: true);

  Future<void> export(String format, String outcome) async {
    await tester.tap(enabledExport);
    await tester.pumpAndSettle();
    await tester.tap(find.text(format));
    final notice = find.byWidgetPredicate(
      (widget) => widget is CNNotice && widget.title == outcome,
    );
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while ((enabledExport.evaluate().isEmpty || notice.evaluate().isEmpty) &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(notice, findsOneWidget, reason: 'Expected $outcome after $format');
    expect(enabledExport, findsOneWidget);
    expect(stages(), initialStages);
    stdout.writeln('iPad Files $format $outcome');
  }

  await export('导出 Markdown 与原图快照…', '已取消导出');
  await export('导出 Markdown 与原图快照…', '已导出 1 则笔记');
  // Both success notices have the same text. Dismiss the earlier notice
  // before waiting for the HTML export to report its own success.
  final oldNotice = find.byWidgetPredicate(
    (widget) => widget is CNNotice && widget.title == '已导出 1 则笔记',
  );
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (oldNotice.evaluate().isNotEmpty && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(oldNotice, findsNothing);
  await export('导出 HTML 图文快照…', '已导出 1 则笔记');
}
