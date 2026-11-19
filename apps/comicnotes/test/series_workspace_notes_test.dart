import 'package:comicnotes/features/library/series_workspace_notes.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _work = DocumentId('current-work');
const _other = DocumentId('other-work');

void main() {
  testWidgets('recent notes stay scoped and open the original annotation', (
    tester,
  ) async {
    final notes = [for (var i = 0; i < 6; i++) _note('note-$i', order: i)];
    final store = _CountingStore([
      ...notes,
      _note('foreign', documentId: _other, order: 100),
      _note('deleted', deleted: true, order: 101),
      _note('bookmark', kind: AnnotationKind.bookmark, order: 102),
    ]);
    _disposeAfter(tester, store);
    Annotation? opened;
    var showedAll = 0;
    await tester.pumpWidget(
      _host(
        store: store,
        compact: true,
        onOpen: (note) => opened = note,
        onShowAll: () => showedAll++,
      ),
    );

    expect(store.queries, hasLength(1));
    expect(store.queries.single.limit, 3);
    expect(store.queries.single.documentIds, {_work});
    expect(store.queries.single.offset, 0);
    for (final id in ['note-5', 'note-4', 'note-3']) {
      expect(_row(id), findsOneWidget);
    }
    for (final id in ['note-2', 'foreign', 'deleted', 'bookmark']) {
      expect(_row(id), findsNothing);
    }
    await tester.tap(_row('note-5'));
    expect(identical(opened, notes.last), isTrue);
    await tester.tap(find.byKey(const ValueKey('series-notes-show-all')));
    expect(showedAll, 1);
    expect(find.byType(Image), findsNothing);
    _expectBounded(store);
  });

  testWidgets('empty work and ordinary parent rebuilds avoid store reads', (
    tester,
  ) async {
    final store = _CountingStore([
      _note('first'),
      _note('other', documentId: _other),
    ]);
    _disposeAfter(tester, store);
    await tester.pumpWidget(_host(store: store, documentIds: const []));
    expect(store.queries, isEmpty);
    await tester.tap(find.byKey(const ValueKey('series-notes-refresh')));
    expect(store.queries, isEmpty);

    final ids = <DocumentId>[_work];
    await tester.pumpWidget(_host(store: store, documentIds: ids));
    expect(store.queries, hasLength(1));
    await tester.pumpWidget(_host(store: store, documentIds: [_work]));
    expect(store.queries, hasLength(1));
    await tester.pumpWidget(_host(store: store, documentIds: ids));
    ids[0] = _other;
    await tester.pumpWidget(_host(store: store, documentIds: ids));
    expect(store.queries, hasLength(2));
    expect(store.queries.last.documentIds, {_other});
    expect(_row('first'), findsNothing);
    expect(_row('other'), findsOneWidget);

    await tester.pumpWidget(_host(store: store, documentIds: const []));
    expect(store.queries, hasLength(2));
    expect(_row('other'), findsNothing);
    _expectBounded(store);
  });

  testWidgets('iPad note actions and paging have 44-point tap targets', (
    tester,
  ) async {
    final store = _CountingStore([
      for (var i = 0; i < 31; i++) _note('note-$i', order: i),
    ]);
    _disposeAfter(tester, store);
    await tester.pumpWidget(_host(store: store, platform: TargetPlatform.iOS));
    for (final key in [
      'series-notes-refresh',
      'series-notes-previous',
      'series-notes-next',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, greaterThanOrEqualTo(44), reason: key);
      expect(size.height, greaterThanOrEqualTo(44), reason: key);
    }
  });

  testWidgets('full page reads thirty notes at a time without counting', (
    tester,
  ) async {
    final store = _CountingStore([
      for (var i = 0; i < 65; i++) _note('note-$i', order: i),
    ]);
    _disposeAfter(tester, store);
    await tester.pumpWidget(_host(store: store));
    expect(store.queries.single.limit, 31);
    expect(_row('note-64'), findsOneWidget);
    expect(_row('note-35'), findsOneWidget);
    expect(_row('note-34'), findsNothing);

    await _tap(tester, 'series-notes-next');
    expect(store.queries.last.offset, 30);
    expect(_row('note-34'), findsOneWidget);
    expect(_row('note-5'), findsOneWidget);
    expect(_row('note-4'), findsNothing);
    await _tap(tester, 'series-notes-next');
    expect(store.queries.last.offset, 60);
    expect(_row('note-4'), findsOneWidget);
    expect(_row('note-0'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('series-notes-next')))
          .onPressed,
      isNull,
    );
    await _tap(tester, 'series-notes-previous');
    expect(store.queries.last.offset, 30);
    expect(store.queries, hasLength(4));
    expect(
      store.queries.every((query) => query.documentIds!.contains(_work)),
      isTrue,
    );
    _expectBounded(store);
  });

  testWidgets('search is debounced and combines with the bookmark filter', (
    tester,
  ) async {
    final store = _CountingStore([
      _note('note', body: '海边的记忆'),
      _note('unmatched', body: '山间的风'),
      _note('tagged', tags: const ['海边']),
      _note('bookmark', kind: AnnotationKind.bookmark, body: '海边的书签'),
      _note('foreign', documentId: _other, body: '海边'),
      _note('deleted', deleted: true, body: '海边'),
    ]);
    _disposeAfter(tester, store);
    await tester.pumpWidget(_host(store: store));
    final search = find.byKey(const ValueKey('series-notes-search'));
    await tester.enterText(search, '海');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(search, '海边');
    await tester.pump(const Duration(milliseconds: 100));
    expect(store.queries, hasLength(1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(store.queries, hasLength(2));
    expect(store.queries.last.text, '海边');
    expect(_row('note'), findsOneWidget);
    expect(_row('tagged'), findsOneWidget);
    for (final id in ['unmatched', 'bookmark', 'foreign', 'deleted']) {
      expect(_row(id), findsNothing);
    }

    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    expect(store.queries.last.kinds, {AnnotationKind.bookmark});
    expect(store.queries.last.text, '海边');
    expect(_row('bookmark'), findsOneWidget);
    expect(_row('note'), findsNothing);
    expect(_row('tagged'), findsNothing);
    final reads = store.queries.length;
    await tester.enterText(search, '  海边  ');
    await tester.pump(const Duration(milliseconds: 200));
    expect(store.queries, hasLength(reads));
    _expectBounded(store);
  });

  testWidgets(
    'deleting the last page refreshes within a bounded query budget',
    (tester) async {
      final store = _CountingStore([
        for (var i = 0; i < 35; i++) _note('note-$i', order: i),
      ]);
      _disposeAfter(tester, store);
      await tester.pumpWidget(_host(store: store));
      await _tap(tester, 'series-notes-next');
      expect(_row('note-0'), findsOneWidget);
      final beforeDeletion = store.queries.length;
      store.deleteAll([for (var i = 0; i < 5; i++) 'note-$i']);
      await _flushStoreChanges(tester);
      expect(store.queries.length - beforeDeletion, 2);
      expect(store.queries.last.offset, 0);
      expect(_row('note-0'), findsNothing);
      expect(_row('note-34'), findsOneWidget);

      final beforeUpdates = store.queries.length;
      store.save(_note('fresh', order: 100));
      store.save(_note('foreign', documentId: _other, order: 101));
      await _flushStoreChanges(tester);
      expect(store.queries.length - beforeUpdates, 1);
      expect(_row('fresh'), findsOneWidget);
      expect(_row('foreign'), findsNothing);
      store.save(_note('fresh', order: 102, deleted: true));
      await _flushStoreChanges(tester);
      expect(_row('fresh'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      final beforeUnmountedSave = store.queries.length;
      store.save(_note('after-unmount', order: 103));
      await tester.pump();
      expect(store.queries, hasLength(beforeUnmountedSave));
      _expectBounded(store);
    },
  );

  testWidgets('mode and work switches reset filters and detach the old store', (
    tester,
  ) async {
    final store = _CountingStore([
      _note('first'),
      _note('bookmark', kind: AnnotationKind.bookmark),
      _note('other', documentId: _other),
    ]);
    final replacement = _CountingStore([
      _note('replacement', documentId: _other),
    ]);
    _disposeAfter(tester, store);
    _disposeAfter(tester, replacement);
    await tester.pumpWidget(_host(store: store, compact: true));
    expect(store.queries.single.limit, 3);
    await tester.pumpWidget(_host(store: store));
    expect(store.queries.last.limit, 31);
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('series-notes-search')),
      'unmatched',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpWidget(_host(store: store, documentIds: const [_other]));
    expect(store.queries.last.text, isEmpty);
    expect(store.queries.last.kinds, {
      AnnotationKind.pageNote,
      AnnotationKind.region,
    });
    expect(_row('other'), findsOneWidget);
    expect(_row('bookmark'), findsNothing);

    await tester.pumpWidget(
      _host(store: replacement, documentIds: const [_other]),
    );
    final oldReads = store.queries.length;
    store.save(_note('detached'));
    await tester.pump();
    expect(store.queries, hasLength(oldReads));
    expect(replacement.queries, hasLength(1));
    expect(_row('replacement'), findsOneWidget);
    replacement.save(_note('current', documentId: _other, order: 100));
    await _flushStoreChanges(tester);
    expect(_row('current'), findsOneWidget);
    expect(replacement.queries, hasLength(2));
    _expectBounded(store);
    _expectBounded(replacement);
  });

  testWidgets(
    'host notifications and revisions refresh non-listenable stores',
    (tester) async {
      final store = MemoryAnnotationStore([_note('first')]);
      final changes = ValueNotifier(0);
      final replacementChanges = ValueNotifier(0);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        changes.dispose();
        replacementChanges.dispose();
      });
      await tester.pumpWidget(_host(store: store, changes: changes));
      store.save(_note('second', order: 2));
      changes.value++;
      await _flushStoreChanges(tester);
      expect(_row('second'), findsOneWidget);

      await tester.pumpWidget(_host(store: store, changes: replacementChanges));
      store.save(_note('third', order: 3));
      changes.value++;
      await tester.pump();
      expect(_row('third'), findsNothing);
      replacementChanges.value++;
      await _flushStoreChanges(tester);
      expect(_row('third'), findsOneWidget);
      store.delete('second');
      await tester.pumpWidget(
        _host(store: store, changes: replacementChanges, revision: 1),
      );
      expect(_row('second'), findsNothing);
    },
  );
}

Finder _row(String id) => find.byKey(ValueKey('series-note-$id'));

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _flushStoreChanges(WidgetTester tester) async {
  // A coalesced notification first schedules a frame. With no frame pending,
  // the first pump flushes that microtask and the second paints its result.
  await tester.pump();
  await tester.pump();
}

void _disposeAfter(WidgetTester tester, _CountingStore store) {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
}

void _expectBounded(_CountingStore store) {
  expect(store.unboundedReads, 0);
  expect(
    store.queries.every(
      (query) =>
          query.documentIds != null &&
          query.documentIds!.isNotEmpty &&
          query.limit <= 31 &&
          query.deletion == AnnotationDeletion.active,
    ),
    isTrue,
  );
}

Widget _host({
  required AnnotationStore store,
  Iterable<DocumentId> documentIds = const [_work],
  bool compact = false,
  ValueChanged<Annotation>? onOpen,
  VoidCallback? onShowAll,
  Listenable? changes,
  int revision = 0,
  TargetPlatform platform = TargetPlatform.macOS,
}) => MaterialApp(
  theme: CNTheme.light().copyWith(platform: platform),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SeriesWorkspaceNotes(
        store: store,
        documentIds: documentIds,
        compact: compact,
        onOpen: onOpen ?? (_) {},
        onShowAll: onShowAll,
        changes: changes,
        revision: revision,
      ),
    ),
  ),
);

Annotation _note(
  String id, {
  DocumentId documentId = _work,
  AnnotationKind kind = AnnotationKind.pageNote,
  int order = 0,
  String? body,
  bool deleted = false,
  List<String> tags = const [],
}) => Annotation(
  id: id,
  documentId: documentId,
  pageId: 'page-$id',
  pageIndex: order,
  kind: kind,
  body: body ?? '记录 $id',
  tags: tags,
  source: const AnnotationSourceSnapshot(
    seriesTitle: '这部作品',
    publicationTitle: '第 1 卷',
  ),
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: order)),
  deletedAt: deleted ? DateTime.utc(2026, 2, 1) : null,
);

class _CountingStore extends MemoryAnnotationStore with ChangeNotifier {
  _CountingStore([super.seed]);

  final queries = <AnnotationQuery>[];
  int unboundedReads = 0;

  @override
  List<Annotation> query(AnnotationQuery query) {
    queries.add(query);
    return super.query(query);
  }

  @override
  List<Annotation> forDocument(Object documentId) {
    unboundedReads++;
    throw StateError('The workspace must use a bounded query.');
  }

  @override
  List<Annotation> sourceRepresentatives({
    Iterable<AnnotationKind> kinds = const [],
  }) {
    unboundedReads++;
    throw StateError('The workspace must not scan the source directory.');
  }

  @override
  int count(AnnotationQuery query) {
    unboundedReads++;
    throw StateError('Pagination must not count all notes.');
  }

  @override
  void save(Annotation annotation) {
    super.save(annotation);
    notifyListeners();
  }

  @override
  void saveAll(Iterable<Annotation> annotations) {
    super.saveAll(annotations);
    notifyListeners();
  }

  @override
  void deleteAll(Iterable<Object> annotationIds) {
    super.deleteAll(annotationIds);
    notifyListeners();
  }
}
