import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder libraryDestination(String label) =>
    find.byKey(ValueKey('library-destination-$label'));

Finder librarySidebarItem(String label) =>
    find.widgetWithText(CNSidebarItem, label);

Finder seriesDetailTitle(String title) => find.descendant(
  of: find.byType(SeriesDetailHeader),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        (widget.data ??
                widget.textSpan?.toPlainText(includePlaceholders: false)) ==
            title,
    description: 'series detail title "$title"',
  ),
);

Future<void> tapLibraryDestination(WidgetTester tester, String label) async {
  switch (label) {
    case '已下载':
    case '本地导入':
      final tab = find.byKey(
        ValueKey(
          label == '已下载'
              ? 'library-files-downloaded'
              : 'library-files-imported',
        ),
      );
      if (tab.hitTestable().evaluate().isEmpty) {
        await tapLibrarySidebar(tester, '文件');
        await tester.pumpAndSettle();
      }
      await tester.tap(tab);
    case '媒体库':
    case '题材标签':
    case '阅读统计':
    case '网盘来源':
      final toolbarItem = libraryDestination(label);
      if (toolbarItem.evaluate().isEmpty) {
        await tapLibrarySidebar(tester, label);
      } else {
        await tester.tap(toolbarItem);
      }
    default:
      await tapLibrarySidebar(tester, label);
  }
}

Future<void> tapLibrarySidebar(WidgetTester tester, String label) async {
  final row = librarySidebarItem(label);
  final drawer = find.byTooltip('打开导航').hitTestable();
  if (row.evaluate().isEmpty && drawer.evaluate().isNotEmpty) {
    await tester.tap(drawer);
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(row);
  await tester.tap(row);
}

final librarySectionManagement = find.byKey(
  const ValueKey('library-section-management'),
);

Future<void> tapLibraryManagement(
  WidgetTester tester, [
  String label = '漫画',
]) async {
  await tapLibrarySidebar(tester, label);
  await tester.pumpAndSettle();
  await tester.tap(librarySectionManagement);
}
