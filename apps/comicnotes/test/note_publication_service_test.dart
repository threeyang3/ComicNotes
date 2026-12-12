import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_publication_service.dart';
import 'package:comicnotes/features/notes/note_publication_store.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

void main() {
  late Directory temp, directory, support;
  late File file;
  late NotePublicationStore store;
  late NotePublicationService service;
  late Uint8List png;
  var imageReads = 0;
  const scope = 'series:series-1';

  Future<ResolvedAnnotationImage> resolve(Annotation _) async {
    imageReads++;
    return ResolvedAnnotationImage(
      bytes: png,
      quality: AnnotationImageQuality.original,
      alreadyCropped: true,
    );
  }

  Future<NotePublicationPreview> preview(
    List<Annotation> annotations, {
    File? destination,
    NotePublicationService? withService,
    bool create = false,
    String scopeKey = scope,
  }) => (withService ?? service).preview(
    scopeKey: scopeKey,
    path: (destination ?? file).path,
    directory: directory.path,
    create: create,
    annotations: annotations,
    sourceTitles: {'doc-1': '漫画 · 第一卷'},
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('manjian-publication-');
    addTearDown(() => temp.delete(recursive: true));
    directory = Directory(p.join(temp.path, '中文 随记'))..createSync();
    support = Directory(p.join(temp.path, 'support'))..createSync();
    file = File(p.join(directory.path, '作品 随记.md'));
    store = NotePublicationStore(support.path);
    service = NotePublicationService(store: store, resolveImage: resolve);
    png = Uint8List.fromList(
      image.encodePng(image.Image(width: 8, height: 5), level: 1),
    );
    imageReads = 0;
  });

  test(
    'preview freezes the selected notes and titles before reading',
    () async {
      final selected = [_note(1)];
      final titles = {'doc-1': 'First edition'};
      final previewing = service.preview(
        scopeKey: scope,
        path: file.path,
        directory: directory.path,
        create: true,
        annotations: selected,
        sourceTitles: titles,
      );
      selected[0] = _note(2);
      titles['doc-1'] = 'Second edition';
      final plan = await previewing;
      expect(plan.items.single.note.id.value, 'note-1');
      await service.publish(plan);
      expect(await file.readAsString(), contains('First edition'));
    },
  );

  test('a valid PNG header cannot hide a corrupt saved crop', () async {
    final data = latin1.decode(png).indexOf('IDAT');
    expect(data, isPositive);
    png[data + 4] ^= 1;
    expect(image.PngDecoder().startDecode(png), isNotNull);
    final plan = await preview([_note(1)], create: true);
    await expectLater(
      service.publish(plan),
      throwsA(_error('imageUnavailable')),
    );
    expect(await directory.list().isEmpty, isTrue);
    expect(store.targetForScope(scope), isNull);
  });

  test(
    'publishes three notes while preserving original bytes and repeat mtimes',
    () async {
      final original = [
        0xef,
        0xbb,
        0xbf,
        ...utf8.encode(
          '---\r\ntitle: 手写标题\r\n---\r\n# 写作随记\r\n手工图片 ![](自己的.png)',
        ),
      ];
      file.writeAsBytesSync(original);
      final posix = Platform.isMacOS || Platform.isLinux;
      if (posix) {
        final chmod = await Process.run('chmod', ['600', file.path]);
        expect(chmod.exitCode, 0);
      }
      final notes = [_note(1), _note(2), _note(3, bookmark: true)];
      final initial = await preview(notes);
      expect(initial.newCount, 3);
      expect(imageReads, 0);
      expect(file.readAsBytesSync(), original);
      expect(directory.listSync(), [isA<File>()]);
      final first = await service.publish(initial);
      expect(first.added, 3);
      expect(first.recordPending, isFalse);
      expect(File(first.recoveryPath!).readAsBytesSync(), original);
      expect(file.readAsBytesSync().take(original.length), original);
      if (posix) {
        expect(file.statSync().mode & 0x1ff, 0x180); // 0600
      }
      expect(imageReads, 2);
      final saved = file.readAsStringSync();
      expect(saved, contains('漫画 · 第一卷'));
      expect(saved, contains('标签：构图'));
      final links = RegExp(r'\[回到原作\]\(<([^>]+)>\)').allMatches(saved);
      expect(links.map((m) => NoteSourceLink.parse(m[1]!).annotationId.value), [
        'note-1',
        'note-2',
        'note-3',
      ]);
      final digest = sha256.convert(png);
      final assets = Directory(p.join(directory.path, 'assets', 'manjian'));
      final paths = assets.listSync().whereType<File>().toList();
      expect(paths.map((file) => p.basename(file.path)).toSet(), {
        'note-1-$digest.png',
        'note-2-$digest.png',
      });
      for (final asset in paths) {
        expect(asset.readAsBytesSync(), png);
        expect(saved, contains('assets/manjian/${p.basename(asset.path)}'));
      }
      final bytes = file.readAsBytesSync();
      final knownTime = DateTime.utc(2024, 4, 3);
      for (final entity in [file, ...paths]) {
        entity.setLastModifiedSync(knownTime);
      }
      // A new process reads the same target and recognizes all annotation IDs.
      final reopened = NotePublicationService(
        store: NotePublicationStore(support.path),
        resolveImage: resolve,
      );
      final again = await preview(notes, withService: reopened);
      expect(again.items.map((item) => item.status), [
        NotePublicationStatus.unchanged,
        NotePublicationStatus.unchanged,
        NotePublicationStatus.unchanged,
      ]);
      expect((await reopened.publish(again)).added, 0);
      expect(file.readAsBytesSync(), bytes);
      expect(imageReads, 2);
      for (final entity in [file, ...paths]) {
        expect(entity.lastModifiedSync().toUtc(), knownTime);
      }
      expect(assets.listSync(), hasLength(2));
    },
  );

  test(
    'distinguishes local and external edits, respects movement and deletion',
    () async {
      file.writeAsStringSync('# 手写随记\n');
      final notes = List.generate(3, (i) => _note(i + 1, bookmark: true));
      await service.publish(await preview(notes));
      var manual = file.readAsStringSync().replaceFirst('感想 2', '人工修改的感想');
      final moved = _block(manual, 'note-3');
      manual = manual
          .replaceFirst(moved, '')
          .replaceFirst('# 手写随记\n', '# 手写随记\n\n$moved\n');
      file.writeAsStringSync(manual);
      final edited = _note(1, bookmark: true, body: '本地新感想');
      final plan = await preview([
        edited,
        ...notes.skip(1),
        _note(4, bookmark: true),
      ]);
      expect(plan.items.map((item) => item.status), [
        NotePublicationStatus.localModified,
        NotePublicationStatus.externalModified,
        NotePublicationStatus.unchanged,
        NotePublicationStatus.newItem,
      ]);
      expect((await service.publish(plan)).added, 1);
      expect(file.readAsStringSync(), startsWith(manual));
      expect(file.readAsStringSync(), isNot(contains('本地新感想')));
      final withDeletion = file.readAsStringSync().replaceFirst(moved, '');
      file.writeAsStringSync(withDeletion);
      final editedBoth = _note(2, bookmark: true, body: '本地同时改过');
      final deleted = await preview([editedBoth, notes.last]);
      expect(deleted.items.map((item) => item.status), [
        NotePublicationStatus.bothModified,
        NotePublicationStatus.missing,
      ]);
      expect((await service.publish(deleted)).added, 0);
      expect(file.readAsStringSync(), withDeletion);
    },
  );

  test(
    'target changes after preview or during image preparation block commit',
    () async {
      file.writeAsStringSync('# 初始');
      final stale = await preview([_note(1)]);
      file.writeAsStringSync('# 已改');
      await expectLater(
        service.publish(stale),
        throwsA(_error('targetChanged')),
      );
      expect(imageReads, 0);
      final concurrent = NotePublicationService(
        store: store,
        resolveImage: (note) async {
          file.writeAsStringSync('# 图片准备期间的人工内容');
          return resolve(note);
        },
      );
      final plan = await preview([_note(1)], withService: concurrent);
      await expectLater(
        concurrent.publish(plan),
        throwsA(_error('targetChanged')),
      );
      expect(file.readAsStringSync(), '# 图片准备期间的人工内容');
      expect(directory.listSync(), hasLength(1));
      expect(store.targetForScope(scope), isNull);
      expect(support.listSync(), isEmpty);
    },
  );

  test(
    'image failures and cancellation never publish a partial or empty note',
    () async {
      file.writeAsStringSync('# 用户笔记');
      final broken = NotePublicationService(
        store: store,
        resolveImage: (note) async {
          if (note.id.value == 'note-2') throw StateError('missing');
          return resolve(note);
        },
      );
      final plan = await preview([_note(1), _note(2)], withService: broken);
      await expectLater(
        broken.publish(plan),
        throwsA(
          _error(
            'imageUnavailable',
          ).having((error) => error.note?.id.value, 'failed note', 'note-2'),
        ),
      );
      expect(file.readAsStringSync(), '# 用户笔记');
      expect(directory.listSync(), hasLength(1));
      final fresh = File(p.join(directory.path, '新随记.md'));
      var cancelled = false;
      final cancelling = NotePublicationService(
        store: store,
        resolveImage: (note) async {
          cancelled = true;
          return resolve(note);
        },
      );
      final draft = await preview(
        [_note(1)],
        destination: fresh,
        withService: cancelling,
        create: true,
      );
      await expectLater(
        cancelling.publish(draft, isCancelled: () => cancelled),
        throwsA(_error('cancelled')),
      );
      expect(fresh.existsSync(), isFalse);
      expect(directory.listSync(), hasLength(1));
      expect(support.listSync(), isEmpty);
    },
  );

  test(
    'a Markdown commit can be reconciled after local ledger failure',
    () async {
      final failing = _FailingStore(support.path);
      final writer = NotePublicationService(
        store: failing,
        resolveImage: resolve,
      );
      final note = _note(1, bookmark: true);
      final plan = await preview([note], withService: writer, create: true);
      final result = await writer.publish(plan);
      expect(result.added, 1);
      expect(result.recordPending, isTrue);
      expect(file.existsSync(), isTrue);
      expect(failing.targetForScope(scope), isNull);
      final before = file.readAsBytesSync();
      final knownTime = DateTime.utc(2024, 4, 3);
      file.setLastModifiedSync(knownTime);
      final recovery = await preview([note]);
      expect(recovery.items.single.status, NotePublicationStatus.unchanged);
      final retry = await service.publish(recovery);
      expect(retry.added, 0);
      expect(retry.recordPending, isFalse);
      expect(file.readAsBytesSync(), before);
      expect(file.lastModifiedSync().toUtc(), knownTime);
      expect(
        store.recordsForTarget(store.targetForScope(scope)!.id),
        contains('note-1'),
      );
    },
  );

  test(
    'zero-add legacy preview leaves no binding before a rename and later append',
    () async {
      file.writeAsStringSync(_legacyMarkdown);
      final knownTime = DateTime.utc(2024, 4, 3);
      file.setLastModifiedSync(knownTime);
      final existing = _note(1, bookmark: true);
      final first = await service.publish(await preview([existing]));
      expect(first.added, 0);
      expect(first.recordPending, isFalse);
      expect(file.readAsBytesSync(), utf8.encode(_legacyMarkdown));
      expect(file.lastModifiedSync().toUtc(), knownTime);
      expect(support.listSync(), isEmpty);

      final moved = file.renameSync(p.join(directory.path, '改名.md'));
      final reopenedStore = NotePublicationStore(support.path);
      final reopened = NotePublicationService(
        store: reopenedStore,
        resolveImage: resolve,
      );
      final plan = await preview(
        [existing, _note(2, bookmark: true)],
        destination: moved,
        withService: reopened,
      );
      expect(plan.newCount, 1);
      expect((await reopened.publish(plan)).added, 1);
      expect(moved.readAsStringSync(), startsWith(_legacyMarkdown));
      expect(moved.readAsStringSync(), contains('manjian:work-note:v1:'));
      expect(
        reopenedStore.targetForScope(scope)?.path,
        moved.resolveSymbolicLinksSync(),
      );
    },
  );

  test(
    'recovering a historical binding requires complete old blocks and confirmation',
    () async {
      file.writeAsStringSync(_legacyMarkdown);
      final originalPath = file.resolveSymbolicLinksSync();
      await store.save(
        target: NotePublicationTarget(
          id: 'old-binding',
          scopeKey: scope,
          path: originalPath,
        ),
        records: [const NotePublicationRecord(annotationId: 'note-1')],
      );
      final note = _note(1, bookmark: true);
      final copied = file.copySync(p.join(directory.path, '复制品.md'));
      await expectLater(
        preview([note], destination: copied),
        throwsA(_error('targetMismatch')),
      );
      final moved = file.renameSync(p.join(directory.path, '新名称.md'));
      copied.writeAsStringSync(
        '# 其他内容\n<!-- comicnote:annotation:note-1:start -->',
      );
      await expectLater(
        preview([note], destination: copied),
        throwsA(_error('targetMismatch')),
      );
      final plan = await preview([note], destination: moved);
      expect(plan.needsLegacyConfirmation, isTrue);
      await expectLater(
        service.publish(plan),
        throwsA(_error('legacyTargetUnconfirmed')),
      );
      expect(store.targetForScope(scope)?.path, originalPath);
      expect(moved.readAsStringSync(), _legacyMarkdown);

      final oldPath = File(originalPath)..writeAsStringSync('# 同名新文件');
      await expectLater(
        service.publish(plan, confirmLegacyTarget: true),
        throwsA(_error('targetChanged')),
      );
      oldPath.deleteSync();
      final knownTime = DateTime.utc(2024, 4, 3);
      moved.setLastModifiedSync(knownTime);
      final confirmed = await service.publish(
        await preview([note], destination: moved),
        confirmLegacyTarget: true,
      );
      expect(confirmed.added, 0);
      expect(confirmed.recordPending, isFalse);
      expect(moved.lastModifiedSync().toUtc(), knownTime);
      expect(moved.readAsStringSync(), _legacyMarkdown);
      expect(
        store.targetForScope(scope)?.path,
        moved.resolveSymbolicLinksSync(),
      );

      final append = await preview([
        note,
        _note(2, bookmark: true),
      ], destination: moved);
      expect(append.needsLegacyConfirmation, isFalse);
      expect((await service.publish(append)).added, 1);
      expect(
        moved.readAsStringSync(),
        contains('manjian:work-note:v1:old-binding:'),
      );
    },
  );

  test(
    'a case-only rename recovers a historical binding with confirmation',
    () async {
      final original = File(p.join(directory.path, 'legacy.md'))
        ..writeAsStringSync(_legacyMarkdown);
      final originalPath = original.resolveSymbolicLinksSync();
      await store.save(
        target: NotePublicationTarget(
          id: 'old-binding',
          scopeKey: scope,
          path: originalPath,
        ),
        records: [const NotePublicationRecord(annotationId: 'note-1')],
      );
      final note = _note(1, bookmark: true);
      final renamedPath = p.join(p.dirname(originalPath), 'Legacy.md');
      if (!File(renamedPath).existsSync()) {
        // On a case-sensitive volume, a separately copied file must not be
        // accepted while the original is still there.
        final copy = original.copySync(renamedPath);
        await expectLater(
          preview([note], destination: copy),
          throwsA(_error('targetMismatch')),
        );
        copy.deleteSync();
      }
      final moved = original.renameSync(renamedPath);
      final plan = await preview([note], destination: moved);
      expect(plan.needsLegacyConfirmation, isTrue);
      await expectLater(
        service.publish(plan),
        throwsA(_error('legacyTargetUnconfirmed')),
      );
      final result = await service.publish(plan, confirmLegacyTarget: true);
      expect(result.added, 0);
      expect(result.recordPending, isFalse);
      expect(store.targetForScope(scope)?.path, renamedPath);
      expect(moved.readAsStringSync(), _legacyMarkdown);
    },
  );

  test(
    'legacy markers are not duplicated and relocation needs target identity',
    () async {
      file.writeAsStringSync(_legacyMarkdown);
      final note = _note(1, bookmark: true);
      final first = await preview([note]);
      expect(
        first.items.single.status,
        NotePublicationStatus.existingUnverified,
      );
      expect((await service.publish(first)).added, 0);
      expect(file.readAsStringSync(), _legacyMarkdown);
      await service.publish(await preview([note, _note(2, bookmark: true)]));
      final unrelated = File(p.join(directory.path, '另一份.md'))
        ..writeAsStringSync('# 另一份');
      await expectLater(
        preview([note], destination: unrelated),
        throwsA(_error('targetMismatch')),
      );
      final moved = file.renameSync(p.join(directory.path, '改名.md'));
      await expectLater(
        preview([note], create: true),
        throwsA(_error('targetMissing')),
      );
      await expectLater(
        preview([note], destination: moved, scopeKey: 'series:elsewhere'),
        throwsA(_error('targetMismatch')),
      );
      final retry = await preview([note], destination: moved);
      expect((await service.publish(retry)).added, 0);
      expect(
        store.targetForScope(scope)?.path,
        moved.resolveSymbolicLinksSync(),
      );
    },
  );

  test(
    'read-only note rejects append and still permits a no-op',
    () async {
      const existing = '''
# 既有原文
<!-- comicnote:annotation:note-1:start -->
人工内容
<!-- comicnote:annotation:note-1:end -->
''';
      file.writeAsStringSync(existing);
      final chmod = await Process.run('chmod', ['a-w', file.path]);
      expect(chmod.exitCode, 0);
      final first = await preview([_note(1, bookmark: true)]);
      expect((await service.publish(first)).added, 0);
      final next = await preview([_note(2)]);
      await expectLater(
        service.publish(next),
        throwsA(_error('targetNotWritable')),
      );
      expect(imageReads, 0);
      expect(file.readAsStringSync(), existing);
      expect(directory.listSync(), hasLength(1));
    },
    skip: Platform.isWindows,
  );

  test(
    'asset collisions and symlinks cannot overwrite existing files',
    () async {
      file.writeAsStringSync('# 手写');
      final note = _note(1);
      final assetRoot = Directory(p.join(directory.path, 'assets', 'manjian'))
        ..createSync(recursive: true);
      final asset = File(
        p.join(assetRoot.path, 'note-1-${sha256.convert(png)}.png'),
      )..writeAsStringSync('手工文件');
      await expectLater(
        service.publish(await preview([note])),
        throwsA(_error('assetConflict')),
      );
      expect(asset.readAsStringSync(), '手工文件');
      expect(file.readAsStringSync(), '# 手写');
      expect(store.targetForScope(scope), isNull);
      final link = Link(p.join(directory.path, '链接.md'))..createSync(file.path);
      await expectLater(
        preview([note], destination: File(link.path)),
        throwsA(_error('invalidTarget')),
      );
      final outside = File(p.join(temp.path, '外部.md'))..writeAsStringSync('原文');
      await expectLater(
        preview([note], destination: outside),
        throwsA(_error('invalidTarget')),
      );
      asset.writeAsBytesSync(png);
      final knownTime = DateTime.utc(2024, 4, 3);
      asset.setLastModifiedSync(knownTime);
      expect((await service.publish(await preview([note]))).added, 1);
      expect(asset.lastModifiedSync().toUtc(), knownTime);
    },
  );
}

const _legacyMarkdown = '''
# Existing
<!-- comicnote:annotation:note-1:start -->
旧快照手工内容
<!-- comicnote:annotation:note-1:end -->
''';

Annotation _note(int n, {bool bookmark = false, String? body}) => Annotation(
  id: 'note-$n',
  documentId: 'doc-1',
  pageId: 'page-$n',
  pageIndex: n - 1,
  kind: bookmark ? AnnotationKind.bookmark : AnnotationKind.region,
  title: '摘录 $n',
  body: body ?? '感想 $n',
  tags: const ['构图'],
  region: bookmark ? null : NormalizedRect(.2, .2, .8, .8),
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

String _block(String markdown, String id) => RegExp(
  '<!-- comicnote:annotation:$id:start -->[\\s\\S]*?<!-- comicnote:annotation:$id:end -->',
).firstMatch(markdown)![0]!;

TypeMatcher<NotePublicationException> _error(String code) =>
    isA<NotePublicationException>().having((error) => error.code, 'code', code);

class _FailingStore extends NotePublicationStore {
  _FailingStore(super.supportDirectory);

  @override
  Future<void> save({
    required NotePublicationTarget target,
    required Iterable<NotePublicationRecord> records,
  }) async {
    throw FileSystemException('synthetic record failure');
  }
}
