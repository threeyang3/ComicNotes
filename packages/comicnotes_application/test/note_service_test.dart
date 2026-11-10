import 'dart:async';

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

  test(
    'rename preserves intervening content edits and source identity',
    () async {
      final original = note();
      await service.save(original);
      final editedNote = service.update(
        original,
        body: '另一入口保存的正文',
        tags: ['新标签'],
        reviewStatus: AnnotationReviewStatus.organized,
      );
      final renamed = service.rename(original, '  新名称  ');
      expect(renamed.title, '新名称');
      expect({
        ...renamed.toJson(),
        'title': editedNote.title,
      }, editedNote.toJson());
      expect(store.forDocument('doc').single.title, '新名称');
      expect(() => service.rename(renamed, '  '), throwsArgumentError);
      service.delete(renamed);
      expect(() => service.rename(renamed, '不能恢复已删除项'), throwsStateError);
      expect(store.forDocument('doc'), isEmpty);
    },
  );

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

  test(
    'delete and restore reload current content instead of old undo snapshots',
    () async {
      final original = note();
      await service.save(original);
      final latest = service.update(
        original,
        body: '最新感想',
        tags: ['最新标签'],
        title: '独立标题',
        reviewStatus: AnnotationReviewStatus.organized,
      );
      service.delete(original);
      final recycled = store
          .query(AnnotationQuery(deletion: AnnotationDeletion.deleted))
          .single;
      expect(recycled.deletedAt, edited);
      expect(recycled.body, latest.body);
      final laterService = NoteService(
        store,
        now: () => edited.add(const Duration(days: 1)),
      );
      laterService.delete(original);
      expect(
        store
            .query(AnnotationQuery(deletion: AnnotationDeletion.deleted))
            .single
            .deletedAt,
        edited,
      );
      service.restore(original);
      expect(store.forDocument('doc').single.toJson(), latest.toJson());
    },
  );

  test('restoring after permanent removal cannot recreate a note', () async {
    final original = note();
    await service.save(original);
    expect(service.permanentlyDeleteAll([original]), isEmpty);
    expect(store.forDocument('doc'), hasLength(1));
    service.delete(original);
    expect(service.permanentlyDeleteAll([original]).single.id, original.id);
    service.restore(original);
    expect(store.count(AnnotationQuery(deletion: AnnotationDeletion.all)), 0);
  });

  test(
    '30 day retention purges only expired trash on explicit request',
    () async {
      final original = note();
      final now = DateTime.utc(2026, 12, 10);
      final expired = Annotation.fromJson({
        ...original.toJson(),
        'id': 'expired',
        'deletedAt': now.subtract(const Duration(days: 30)).toIso8601String(),
      });
      final recent = Annotation.fromJson({
        ...original.toJson(),
        'id': 'recent',
        'deletedAt': now.subtract(const Duration(days: 29)).toIso8601String(),
      });
      store.saveAll([original, expired, recent]);
      final maintenance = NoteService(store, now: () => now);
      final removed = maintenance.purgeExpiredTrash();
      expect(removed.map((note) => note.id.value), ['expired']);
      expect(store.forDocument('doc').single.id, original.id);
      expect(
        store
            .query(AnnotationQuery(deletion: AnnotationDeletion.deleted))
            .single
            .id
            .value,
        'recent',
      );
      expect(
        () =>
            maintenance.purgeExpiredTrash(retention: const Duration(days: -1)),
        throwsArgumentError,
      );
    },
  );

  test(
    'pending image preparation cannot resurrect a concurrently deleted note',
    () async {
      final original = note();
      await service.save(original);
      final gate = Completer<void>();
      final saving = service.save(
        original,
        prepareAttachment: (_) => gate.future,
      );
      service.delete(original);
      gate.complete();
      await expectLater(saving, throwsStateError);
      expect(store.forDocument('doc'), isEmpty);
      expect(
        store.count(AnnotationQuery(deletion: AnnotationDeletion.deleted)),
        1,
      );
    },
  );

  test(
    'manual review status is independent of content and preserves other edits',
    () async {
      final original = note();
      await service.save(original);
      service.update(original, body: '', tags: ['喜欢'], title: '空正文收藏');
      service.changeReviewStatus([original], AnnotationReviewStatus.organized);
      final organized = store.forDocument('doc').single;
      expect(organized.reviewStatus, AnnotationReviewStatus.organized);
      expect(organized.body, isEmpty);
      expect(organized.title, '空正文收藏');
      expect(organized.tags, ['喜欢']);
      service.update(organized, body: '稍后补充感想', tags: organized.tags);
      expect(
        store.forDocument('doc').single.reviewStatus,
        AnnotationReviewStatus.organized,
      );
    },
  );

  test(
    'tag merge is global, deduplicated and excludes recycled notes',
    () async {
      final first = note();
      final second = Annotation.fromJson({
        ...first.toJson(),
        'id': 'second',
        'tags': ['表情特写', '人物表情'],
      });
      final recycled = Annotation.fromJson({
        ...first.toJson(),
        'id': 'recycled',
        'deletedAt': edited.toIso8601String(),
      });
      store.saveAll([first, second, recycled]);
      expect(service.tagCounts(), {'表情': 1, '表情特写': 1, '人物表情': 1});
      service.mergeTags(['表情', '表情特写'], '人物表情');
      expect(
        store.forDocument('doc').map((note) => note.tags),
        everyElement(['人物表情']),
      );
      expect(service.tagCounts(), {'人物表情': 2});
      expect(
        store
            .query(AnnotationQuery(deletion: AnnotationDeletion.deleted))
            .single
            .tags,
        ['表情'],
      );
      service.renameTag('人物表情', '角色');
      expect(service.tagCounts(), {'角色': 2});
      expect(() => service.renameTag('角色', ''), throwsArgumentError);
      expect(service.tagCounts(), {'角色': 2});
    },
  );
}
