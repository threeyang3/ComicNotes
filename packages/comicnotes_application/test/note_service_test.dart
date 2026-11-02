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
}
