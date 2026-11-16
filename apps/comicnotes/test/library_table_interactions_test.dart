import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:comicnotes/features/library/library_columns.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes/features/library/library_table.dart';
import 'package:comicnotes/features/library/library_table_filters.dart';
import 'package:flutter/gestures.dart'
    show kDoubleTapTimeout, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  ValueChanged<_Book>? onOpen,
  ValueChanged<_Book>? onEditMetadata,
  Map<String, double> widths = const {},
  ValueChanged<Map<String, double>>? onWidthsChanged,
  ValueChanged<double>? onPreviewWidthChanged,
  double previewWidth = 0,
  String? previewOriginalTitle,
  GlobalKey<LibraryTableState<_Book>>? tableKey,
  List<LibraryTableFilter> filters = const [],
}) => MaterialApp(
  home: Scaffold(
    body: LibraryTable<_Book>(
      key: tableKey,
      filters: filters,

      items: _books,
      itemId: (book) => book.id,
      title: (book) => book.title,
      columnWidths: widths,
      onColumnWidthsChanged: onWidthsChanged,
      sortResetKey: sortResetKey,
      onPreviewWidthChanged: onPreviewWidthChanged,
      previewWidth: previewWidth,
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
        originalTitle: previewOriginalTitle,
        facts: const [],
        actions: const [],
        relatedLinks: const Text('Bangumi 相关链接'),
      ),
      onOpen: onOpen ?? (_) {},
      onEditMetadata: onEditMetadata,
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

  testWidgets(
    'macOS list can select and open a row with the keyboard',
    (tester) async {
      final opened = <String>[];
      final edited = <String>[];
      await tester.pumpWidget(
        _app(
          onOpen: (book) => opened.add(book.id),
          onEditMetadata: (book) => edited.add(book.id),
        ),
      );

      final firstRow = find.byKey(const ValueKey<Object>('ten'));
      final rowText = find.descendant(
        of: firstRow,
        matching: find.text('卷 10'),
      );

      for (
        var i = 0;
        i < 10 && !Focus.of(tester.element(rowText)).hasPrimaryFocus;
        i++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(Focus.of(tester.element(rowText)).hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('预览 卷 10'), findsOneWidget);
      expect(opened, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      expect(edited, ['ten']);
      expect(opened, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, ['ten']);

      await tester.tap(find.text('卷 2'), kind: PointerDeviceKind.mouse);
      await tester.pump(kDoubleTapTimeout);
      expect(find.text('预览 卷 2'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      expect(edited, ['ten', 'two']);
      expect(opened, ['ten']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('conditions combine and clearing them restores the rows', (
    tester,
  ) async {
    final key = GlobalKey<LibraryTableState<_Book>>();
    var filters = <LibraryTableFilter>[];
    Future<void> rebuild() =>
        tester.pumpWidget(_app(tableKey: key, filters: filters));
    Future<void> open() async {
      final result = await showLibraryFilters(
        key.currentContext!,
        initialQuick: emptyLibraryQuickFilters,
        authors: const [],
        columns: key.currentState!.filterColumns(),
        filters: filters,
      );
      if (result != null) filters = result.fields;
    }

    await rebuild();
    unawaited(open());
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加条件'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '卷');
    await tester.tap(find.text('添加条件'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(CNDropdownButtonFormField<LibraryListColumn>).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('进度').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('包含').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('大于或等于').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '9');
    await tester.pump();
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    await rebuild();
    await tester.pumpAndSettle();
    expect(find.text('卷 10'), findsOneWidget);
    expect(find.text('卷 2'), findsNothing);
    unawaited(open());
    await tester.pumpAndSettle();
    final remainingField = find.byType(EditableText).last;
    final remainingState = tester.state<EditableTextState>(remainingField);
    await tester.tap(find.byTooltip('移除此条件').first);
    await tester.pumpAndSettle();
    expect(
      tester.state<EditableTextState>(remainingField),
      same(remainingState),
    );
    expect(tester.widget<EditableText>(remainingField).controller.text, '9');
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    unawaited(open());
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    await rebuild();
    await tester.pumpAndSettle();
    expect(find.text('卷 2'), findsOneWidget);
  });

  testWidgets(
    'the details divider resizes the pane without closing its links',
    (tester) async {
      final changes = <double>[];
      await tester.pumpWidget(_app(onPreviewWidthChanged: changes.add));
      await tester.tap(find.text('卷 10'));
      await tester.pumpAndSettle();
      final pane = find.byKey(const ValueKey('library-table-preview'));
      final handle = find.byKey(const ValueKey('library-preview-resize'));
      final width = tester.getSize(pane).width;
      await tester.drag(
        handle,
        const Offset(-75, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(pane).width, greaterThan(width + 35));
      expect(changes.single, tester.getSize(pane).width);
      expect(find.text('Bangumi 相关链接'), findsOneWidget);
    },
  );

  testWidgets('preview titles center on separate lines when space runs out', (
    tester,
  ) async {
    const original = 'チェンソーマン';
    await tester.pumpWidget(
      _app(previewWidth: 160, previewOriginalTitle: original),
    );
    await tester.tap(find.text('卷 2'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    final title = find.text('预览 卷 2');
    final subtitle = find.text(original);
    final pane = find.byKey(const ValueKey('library-table-preview'));
    expect(tester.getCenter(title).dx, tester.getCenter(pane).dx);
    expect(tester.getCenter(subtitle).dx, tester.getCenter(pane).dx);
    expect(
      tester.getTopLeft(subtitle).dy,
      greaterThan(tester.getBottomLeft(title).dy),
    );

    await tester.drag(
      find.byKey(const ValueKey('library-preview-resize')),
      const Offset(-140, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(subtitle).dx,
      greaterThan(tester.getTopRight(title).dx),
    );
    expect(
      tester.getCenter(subtitle).dy,
      closeTo(tester.getCenter(title).dy, 1),
    );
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
