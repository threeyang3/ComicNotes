import 'dart:ui' show PointerDeviceKind;

import 'package:comicnotes/features/library/library_columns.dart';
import 'package:comicnotes/features/library/library_table.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Book = ({String id, String title, double? progress});

const _books = <_Book>[
  (id: 'ten', title: '卷 10', progress: .10),
  (id: 'two', title: '卷 2', progress: .02),
  (id: 'one', title: '卷 1', progress: .02),
  (id: 'unread', title: '卷 3', progress: null),
];

const _titleHeader = ValueKey('library-column-header-title');
const _progressHeader = ValueKey('library-column-header-progress');
const _progressDivider = ValueKey('library-column-resize-progress');

Widget _app({
  Object? sortResetKey,
  Map<String, double> widths = const {},
  ValueChanged<Map<String, double>>? onWidthsChanged,
}) => MaterialApp(
  home: Scaffold(
    body: LibraryTable<_Book>(
      items: _books,
      itemId: (book) => book.id,
      title: (book) => book.title,
      columnWidths: widths,
      onColumnWidthsChanged: onWidthsChanged,
      sortResetKey: sortResetKey,
      columns: [
        LibraryTableColumn(
          column: LibraryListColumn.progress,
          width: 68,
          value: (book) => book.progress == null
              ? '未读'
              : '已到 ${(book.progress! * 100).round()}%',
          sortValue: (book) => book.progress,
        ),
        LibraryTableColumn(
          column: LibraryListColumn.edition,
          width: 110,
          value: (_) => '台版',
        ),
      ],
      menu: (_, _) => const SizedBox.shrink(),
      preview: (book) => LibraryTablePreviewData(
        cover: const SizedBox(),
        title: '预览 ${book.title}',
        facts: const [],
        actions: const [],
      ),
      onOpen: (_) {},
    ),
  ),
);

void main() {
  testWidgets('headers sort typed progress and natural titles stably', (
    tester,
  ) async {
    await tester.pumpWidget(_app(sortResetKey: 0));

    List<String> rowOrder() {
      final ids = [for (final book in _books) book.id];
      double y(String id) =>
          tester.getTopLeft(find.byKey(ValueKey<Object>(id))).dy;
      ids.sort((a, b) => y(a).compareTo(y(b)));
      return ids;
    }

    expect(rowOrder(), ['ten', 'two', 'one', 'unread']);
    await tester.tap(find.text('卷 10'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_progressHeader));
    await tester.pumpAndSettle();
    expect(rowOrder(), ['two', 'one', 'ten', 'unread']);
    expect(find.text('预览 卷 10'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-column-sort-direction')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(_progressHeader));
    await tester.pumpAndSettle();
    expect(rowOrder(), ['ten', 'two', 'one', 'unread']);
    await tester.tap(find.byKey(_titleHeader));
    await tester.pumpAndSettle();
    expect(rowOrder(), ['one', 'two', 'unread', 'ten']);

    await tester.pumpWidget(_app(sortResetKey: 1));
    await tester.pumpAndSettle();
    expect(rowOrder(), ['ten', 'two', 'one', 'unread']);
    expect(find.text('预览 卷 10'), findsOneWidget);
  });

  testWidgets('drag and fit resize the header without changing sort', (
    tester,
  ) async {
    final saved = <Map<String, double>>[];
    await tester.pumpWidget(_app(onWidthsChanged: saved.add));
    final header = find.byKey(_progressHeader);
    final divider = find.byKey(_progressDivider);
    final initial = tester.getSize(header).width;
    final gesture = await tester.startGesture(
      tester.getCenter(divider),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(24, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(55, 0));
    await tester.pump();
    expect(saved, isEmpty);
    final expanded = tester.getSize(header).width;
    expect(expanded, greaterThan(initial + 40));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(saved, hasLength(1));
    expect(saved.single['progress'], greaterThan(100));

    await tester.tap(divider, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(divider, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(saved, hasLength(2));
    expect(tester.getSize(header).width, lessThan(expanded));
    expect(
      find.byKey(const ValueKey('library-column-sort-direction')),
      findsNothing,
    );

    await tester.tap(
      divider,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('适应内容宽度'), findsOneWidget);
    await tester.tap(find.text('恢复默认列宽'));
    await tester.pumpAndSettle();
    expect(tester.getSize(header).width, initial);
    expect(saved.last.containsKey('progress'), isFalse);
  });
}
