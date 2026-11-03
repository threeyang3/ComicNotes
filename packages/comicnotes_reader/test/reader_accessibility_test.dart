import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = _RecordingSemanticsBinding();

  testWidgets(
    'reader route sends reachable semantics and the scrubber can turn pages',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('书库')),
          theme: ThemeData(
            sliderTheme: const SliderThemeData(
              showValueIndicator: ShowValueIndicator.onDrag,
            ),
          ),
        ),
      );
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) =>
                ComicReaderScreen(document: _Document(), lookupOnly: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scrubber = find.semantics.byPredicate(
        (node) => node.getSemanticsData().flagsCollection.isSlider,
      );
      expect(scrubber, findsOneWidget);
      tester.semantics.performAction(scrubber, ui.SemanticsAction.increase);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      tester.semantics.performAction(scrubber, ui.SemanticsAction.decrease);
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);

      final track = tester.getRect(find.byType(CNPreviewSlider));
      final pointer = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(track.center);
      await tester.pump();
      expect(find.text('第 2 / 3 页'), findsOneWidget);

      await pointer.down(track.center);
      await pointer.moveTo(Offset(track.right - 24, track.center.dy));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第 3 / 3 页'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await pointer.up();
      await pointer.removePointer();
      expect(find.text('书库'), findsOneWidget);
      expect(binding.orphans, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );
}

class _RecordingSemanticsBinding extends AutomatedTestWidgetsFlutterBinding {
  final _tree = <int, List<int>>{};
  final orphans = <String>[];

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() =>
      _RecordingSemanticsUpdateBuilder(
        super.createSemanticsUpdateBuilder(),
        _record,
      );

  void _record(Map<int, List<int>> updates) {
    _tree.addAll(updates);
    final reachable = <int>{};
    void visit(int id) {
      if (!reachable.add(id)) return;
      _tree[id]?.forEach(visit);
    }

    visit(0);
    final unreachableUpdates = updates.keys.where(
      (id) => !reachable.contains(id),
    );
    if (unreachableUpdates.isNotEmpty) {
      orphans.add(
        'Unreachable semantics nodes $unreachableUpdates in $updates',
      );
    }
    _tree.removeWhere((id, _) => !reachable.contains(id));
  }
}

class _RecordingSemanticsUpdateBuilder implements ui.SemanticsUpdateBuilder {
  _RecordingSemanticsUpdateBuilder(this._delegate, this._record);

  final ui.SemanticsUpdateBuilder _delegate;
  final void Function(Map<int, List<int>>) _record;
  final _updates = <int, List<int>>{};

  @override
  ui.SemanticsUpdate build() {
    _record(_updates);
    return _delegate.build();
  }

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) {
    _delegate.updateCustomAction(
      id: id,
      label: label,
      hint: hint,
      overrideId: overrideId,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) {
    // Forward every node property to the engine builder, while recording the
    // traversal graph used by the desktop accessibility bridge.
    if (invocation.memberName == #updateNode) {
      final args = invocation.namedArguments;
      _updates[args[#id] as int] =
          (args[#childrenInTraversalOrder] as Int32List).toList();
      return Function.apply(
        _delegate.updateNode,
        invocation.positionalArguments,
        args,
      );
    }
    return super.noSuchMethod(invocation);
  }
}

class _Document extends ComicDocument {
  static final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a0dQAAAAASUVORK5CYII=',
  );

  @override
  DocumentId get id => const DocumentId('accessibility-fixture');

  @override
  String get fingerprint => id.value;

  @override
  final pages = [
    for (var index = 0; index < 3; index++)
      ComicPage(
        id: PageId('page-${index + 1}'),
        index: index,
        name: 'page-${index + 1}.png',
        size: _png.length,
        locator: SourcePageLocator(
          entryName: 'page-${index + 1}.png',
          entryOccurrence: 0,
          archiveOrder: index,
          uncompressedSize: _png.length,
          crc32: 0,
        ),
      ),
  ];

  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async => _png;

  @override
  void close() {}
}
