import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:test/test.dart';

void main() {
  late MemoryAnnotationStore store;
  late NoteService service;
  final created = DateTime.utc(2026, 11, 2, 10);
  final edited = DateTime.utc(2026, 11, 2, 11);

  Annotation note({String body = ''}) => Annotation(
    id: 'note',
    documentId: 'doc',
    pageId: 'page',
    publicationId: 'volume',
    pageIndex: 7,
    kind: AnnotationKind.region,
    body: body,
    region: NormalizedRect(.1, .2, .7, .8),
    tags: ['表情'],
    createdAt: created,
    updatedAt: created,
  );

  setUp(() {
    store = MemoryAnnotationStore();
    service = NoteService(store, now: () => edited);
  });

  test(
    'image-only collection appears only after attachment preparation',
    () async {
      final original = note();
      var prepared = false;
      final saved = await service.save(
        original,
        prepareAttachment: (value) async {
          expect(identical(value, original), isTrue);
          expect(store.forDocument('doc'), isEmpty);
          prepared = true;
        },
      );
      expect(prepared, isTrue);
      expect(saved.body, isEmpty);
      expect(saved.kind, AnnotationKind.region);
      expect(store.forPage('doc', 'page').single.toJson(), original.toJson());
    },
  );

  test(
    'failed attachment preparation leaves the note unsaved for retry',
    () async {
      final draft = note(body: '保留这段输入');
      await expectLater(
        service.save(
          draft,
          prepareAttachment: (_) async => throw StateError('disk full'),
        ),
        throwsStateError,
      );
      expect(store.forDocument('doc'), isEmpty);
      expect(draft.body, '保留这段输入');
      await service.save(draft, prepareAttachment: (_) async {});
      expect(store.forDocument('doc').single.id, draft.id);
    },
  );

  test('content edits preserve source, geometry, and creation time', () async {
    final original = note();
    await service.save(original);
    final updated = service.update(
      original,
      body: '  新感想  ',
      tags: [' 构图 ', '表情', '构图'],
    );
    expect(updated.body, '新感想');
    expect(updated.tags, ['构图', '表情']);
    expect(updated.updatedAt, edited);
    expect({
      ...updated.toJson(),
      'body': original.body,
      'tags': original.tags,
      'updatedAt': original.updatedAt.toIso8601String(),
    }, original.toJson());
    expect(store.forDocument('doc').single.toJson(), updated.toJson());
  });

  test('delete and restore preserve the full note', () async {
    final original = note(body: '随记');
    await service.save(original);
    service.delete(original);
    expect(store.forDocument('doc'), isEmpty);
    service.restore(original);
    expect(store.forDocument('doc').single.toJson(), original.toJson());
  });

  test('invalid content edits leave the existing note intact', () async {
    final original = note();
    await service.save(original);
    expect(
      () => service.update(
        original,
        body: 'changed',
        tags: List.generate(33, (index) => 'tag-$index'),
      ),
      throwsArgumentError,
    );
    expect(store.forDocument('doc').single.toJson(), original.toJson());
  });

  test(
    'batch add/remove preserve unrelated tags and skip unchanged updates',
    () async {
      final original = note();
      final second = Annotation.fromJson({
        ...original.toJson(),
        'id': 'second',
        'tags': ['人物'],
      });
      store.saveAll([original, second]);
      final changed = service.changeTags(
        [original, second],
        ['构图'],
        operation: NoteTagOperation.add,
      );
      expect(changed.map((n) => n.tags).toList(), [
        ['构图', '表情'],
        ['人物', '构图'],
      ]);
      final later = NoteService(
        store,
        now: () => edited.add(const Duration(hours: 1)),
      );
      final noChange = later.changeTags(changed, [
        '构图',
      ], operation: NoteTagOperation.add);
      expect(noChange.map((n) => n.updatedAt), everyElement(edited));
      final removed = service.changeTags(changed, [
        '构图',
      ], operation: NoteTagOperation.remove);
      expect(removed.map((n) => n.tags).toList(), [
        ['表情'],
        ['人物'],
      ]);
      final replaced = service.changeTags(removed, [
        '伏笔',
      ], operation: NoteTagOperation.replace);
      expect(replaced.map((n) => n.tags), everyElement(['伏笔']));
    },
  );

  test(
    'batch validates the full selection before writing any changes',
    () async {
      final original = note();
      final full = Annotation.fromJson({
        ...original.toJson(),
        'id': 'z-full',
        'tags': List.generate(32, (i) => 'tag-$i'),
      });
      store.saveAll([original, full]);
      expect(
        () => service.changeTags(
          [original, full],
          ['overflow'],
          operation: NoteTagOperation.add,
        ),
        throwsArgumentError,
      );
      expect(store.forDocument('doc').map((n) => n.toJson()).toList(), [
        original.toJson(),
        full.toJson(),
      ]);
    },
  );

  test(
    'batch tag changes reload current content instead of reverting edits',
    () async {
      final original = note();
      await service.save(original);
      service.update(original, body: 'newer body', tags: ['最新标签']);
      service.changeTags([original], ['构图'], operation: NoteTagOperation.add);
      final current = store.forDocument('doc').single;
      expect(current.body, 'newer body');
      expect(current.tags, ['最新标签', '构图']);
      service.delete(current);
      expect(
        service.changeTags([original], ['构图'], operation: NoteTagOperation.add),
        isEmpty,
      );
      expect(store.forDocument('doc'), isEmpty);
    },
  );
}
