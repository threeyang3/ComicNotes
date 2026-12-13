import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/editorial/batch_chapter_review.dart';
import 'package:comicnotes/features/editorial/batch_copy_plan.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicChapter;
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'editorial_fixture.dart';

class _Book extends EditorialTestDocument {
  _Book(this._id);
  final DocumentId _id;
  @override
  DocumentId get id => _id;
}

class _Native extends EditorialTestNative {
  @override
  Future<String> fileDigest(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();

  @override
  Future<NativeEditorialCapabilities> capabilities() async =>
      const NativeEditorialCapabilities(
        available: true,
        languages: [],
        cbzCopy: true,
        revision: 1,
      );
}

/// Isolate plan execution from the native writer, which has its own fixtures.
class _Session extends EditorialSession {
  _Session(_Volume volume)
    : super(
        catalog: volume.fixture.catalog,
        document: volume.fixture.document,
        localPath: volume.source.path,
        native: _Native(),
      );

  @override
  Future<String> publishCopyPair(
    String directory, {
    String? name,
    List<ComicChapter>? textOutline,
    bool Function()? isCurrent,
  }) async {
    expect(isCurrent!(), isTrue);
    final path = p.join(directory, name!);
    final copy = await File(path).create(exclusive: true);
    await copy.writeAsString(jsonEncode(history.current.toJson()));
    final sidecar = await File('$path.mangatag.json').create(exclusive: true);
    await sidecar.writeAsString(
      jsonEncode({
        'version': 1,
        'format': 'cbz',
        'sha256': await native.fileDigest(path),
      }),
    );
    return path;
  }
}

class _Volume {
  _Volume(Directory directory, String name)
    : id = DocumentId(name),
      source = File(p.join(directory.path, '$name.cbz')) {
    source.writeAsStringSync('original');
    final book = _Book(id);
    fixture = EditorialFixture(
      document: book,
      replica: DocumentReplica(
        id: DocumentReplicaId(name),
        documentId: id,
        sourceId: const SourceId('local'),
        location: source.path,
        fingerprint: book.fingerprint,
      ),
    );
  }
  final DocumentId id;
  final File source;
  late final EditorialFixture fixture;
}

const template = '{filename}-edited';
void main() {
  late Directory root, output;
  late _Volume a, b;
  setUp(() {
    root = Directory.systemTemp.createTempSync('manjian-copy-plan-');
    output = Directory(p.join(root.path, 'out'))..createSync();
    a = _Volume(root, 'first');
    b = _Volume(root, 'second');
  });
  tearDown(() async {
    await a.fixture.close();
    await b.fixture.close();
    await root.delete(recursive: true);
  });
  Future<void> withSession(
    DocumentId id,
    Future<void> Function(EditorialSession) action,
  ) => action(_Session(id == a.id ? a : b));
  Future<BatchCopyItem> prepare(_Volume volume) =>
      BatchCopyItem.prepare(_Session(volume), template: template);

  test('safe leaf names, padded volumes and dynamic data', () {
    expect(
      batchCopyName('{series} - V{volume:02}', {
        'series': 'a/b:c',
        'volume': '3',
      }, 'pdf'),
      'a_b_c - V03.pdf',
    );
    for (final bad in [
      '../other',
      r'a\b',
      '{unknown}',
      '{series',
      '{volume:99}',
      '.hidden',
      '',
      '图' * 80,
    ]) {
      expect(
        () => batchCopyName(bad, {}, 'cbz'),
        throwsFormatException,
        reason: bad,
      );
    }
  });

  test(
    'preview, missing-only data and unsaved chapter review survive reopening',
    () async {
      final session = _Session(a);
      session.replaceChapters([
        EditorialChapter(id: 'p', title: '上篇', pageIndex: 0, pageId: 'page-0'),
        EditorialChapter(
          id: 'q',
          parentId: 'p',
          title: '序',
          pageIndex: 1,
          pageId: 'page-1',
        ),
      ]);
      final item = await BatchCopyItem.prepare(
        session,
        template: '{series} - V{volume:02}',
        fillMissing: const {
          EditorialField.publisher: 'No',
          EditorialField.language: 'ja',
          EditorialField.writer: 'No',
          EditorialField.translator: '译者',
        },
      );
      expect(item.name, '测试系列 - V01.cbz');
      expect(item.additions, {
        EditorialField.language: 'ja',
        EditorialField.translator: '译者',
      });
      expect(output.listSync(), isEmpty);
      final plan = BatchCopyPlan(template, [item]);
      await plan.save(output.path);
      expect(await BatchCopyPlan.available(output.path), [plan.fileName]);
      final json = File(p.join(output.path, plan.fileName)).readAsStringSync();
      expect(json, isNot(contains(root.path)));
      await expectLater(
        BatchCopyPlan.load(output.path, plan.fileName, {b.id}),
        throwsStateError,
      );
      final loaded = await BatchCopyPlan.load(output.path, plan.fileName, {
        a.id,
      });
      final status = await loaded.run(output.path, withSession).single;
      expect(status.error, isNull);
      final copy = EditorialContent.fromJson(
        jsonDecode(File(p.join(output.path, item.name)).readAsStringSync()),
      );
      expect(copy.metadata, item.additions);
      expect(copy.chapters.last.parentId, 'p');
      expect(a.fixture.catalog.editorialContent(a.id), isNull);
      expect(a.source.readAsStringSync(), 'original');
    },
  );

  test(
    'explicit clear survives missing-only patch, duplicate names and damaged plans are blocked',
    () async {
      final session = _Session(a);
      session.setField(EditorialField.language, null);
      await session.save();
      final first = await BatchCopyItem.prepare(
        _Session(a),
        template: 'A',
        fillMissing: {EditorialField.language: 'ja'},
      );
      expect(first.additions, isEmpty);
      final second = await BatchCopyItem.prepare(_Session(b), template: 'a');
      expect(
        () => BatchCopyPlan(template, [first, second]),
        throwsFormatException,
      );
      final plan = BatchCopyPlan(template, [first]);
      await plan.save(output.path);
      final file = File(p.join(output.path, plan.fileName));
      file.writeAsStringSync(
        file.readAsStringSync().replaceFirst('A.cbz', '../A.cbz'),
      );
      await expectLater(
        BatchCopyPlan.load(output.path, plan.fileName, {a.id}),
        throwsFormatException,
      );
      await expectLater(plan.save(output.path), throwsStateError);
      expect(file.readAsStringSync(), contains('../A.cbz'));
    },
  );

  test(
    'resume validates both output digests and completes remaining items',
    () async {
      final first = await prepare(a);
      final second = await prepare(b);
      final plan = BatchCopyPlan(template, [first, second]);
      var stop = false;
      await for (final result in plan.run(
        output.path,
        withSession,
        stop: () => stop,
      )) {
        expect(result.error, isNull);
        expect(result.item.id, a.id);
        stop = true;
      }
      expect(stop, isTrue);
      expect(File(p.join(output.path, second.name)).existsSync(), isFalse);
      final log = output.listSync().whereType<File>().singleWhere(
        (e) => e.path.endsWith('.jsonl'),
      );
      // Simulate a process stop midway through a UTF-8 character on the next record.
      log.writeAsBytesSync([0x7b, 0xe3], mode: FileMode.append);
      final resume = await BatchCopyPlan.load(output.path, plan.fileName, {
        a.id,
        b.id,
      });
      final result = await resume.run(output.path, withSession).toList();
      expect(result.map((e) => e.skipped), [true, false]);
      expect(result.every((e) => e.error == null), isTrue);
      final sidecar = File(p.join(output.path, '${first.name}.mangatag.json'));
      sidecar.writeAsBytesSync([
        0xef,
        0xbb,
        0xbf,
        ...sidecar.readAsBytesSync(),
      ]);
      final copy = File(p.join(output.path, second.name))
        ..writeAsStringSync('other');
      final invalid = await resume.run(output.path, withSession).toList();
      expect(invalid.every((e) => e.error != null && !e.skipped), isTrue);
      expect(sidecar.readAsBytesSync().first, 0xef);
      expect(copy.readAsStringSync(), 'other');
      expect(
        output.listSync().where((f) => f.path.endsWith('.jsonl')).length,
        3,
      );
    },
  );

  test(
    'refuses symlink destinations without touching their targets',
    () async {
      final item = await prepare(a);
      final plan = BatchCopyPlan(template, [item]);
      final trap = Link(p.join(output.path, plan.fileName));
      await trap.create(a.source.path);
      await expectLater(plan.save(output.path), throwsFormatException);
      expect(await BatchCopyPlan.available(output.path), isEmpty);
      await trap.delete();
      await Link(p.join(output.path, item.name)).create(a.source.path);
      expect(
        (await plan.run(output.path, withSession).single).error,
        contains('未覆盖'),
      );
      expect(a.source.readAsStringSync(), 'original');
    },
    skip: Platform.isWindows,
  );

  test(
    'source changes, sidecar addition, catalog changes and occupied names block only affected items',
    () async {
      final first = await prepare(a);
      final plan = BatchCopyPlan(template, [first, await prepare(b)]);
      a.source.writeAsStringSync('modified');
      final results = await plan.run(output.path, withSession).toList();
      expect(results.first.error, contains('已变化'));
      expect(results.last.error, isNull);
      a.source.writeAsStringSync('original');
      final companion = File('${a.source.path}.mangatag.json')
        ..writeAsStringSync('{}');
      expect(
        (await plan.run(output.path, withSession).first).error,
        contains('已变化'),
      );
      companion.deleteSync();
      final external = File(p.join(output.path, first.name))
        ..writeAsStringSync('do not replace');
      expect(
        (await plan.run(output.path, withSession).first).error,
        contains('未覆盖'),
      );
      expect(external.readAsStringSync(), 'do not replace');
      external.deleteSync();
      final edit = _Session(a)..setField(EditorialField.publisher, 'new');
      await edit.save();
      expect(
        (await plan.run(output.path, withSession).first).error,
        contains('已变化'),
      );
      expect(external.existsSync(), isFalse);
    },
  );

  testWidgets('plan is available before scanning and saves only on request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<void> until(Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(finder, findsOneWidget);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: BatchChapterReviewDialog(
          catalog: a.fixture.catalog,
          ids: [a.id],
          openDocument: (_) async => a.fixture.document,
          native: _Native(),
          onSaved: () => fail('Plan should not edit catalog'),
          chooseExportDirectory: () async => output.path,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('整理计划…'));
    await until(find.text('预览计划'));
    await tester.enterText(
      find.byKey(const ValueKey('batch-template')),
      '{series}-{volume:02}',
    );
    await tester.tap(find.text('预览计划'));
    await until(find.text('测试系列-01.cbz'));
    expect(output.listSync(), isEmpty);
    await tester.tap(find.text('仅保存计划'));
    await until(find.textContaining('已保存计划。'));
    expect(output.listSync().single.path, endsWith('.plan.json'));
    final name = p.basename(output.listSync().single.path);
    await tester.tap(find.text('返回设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('load-batch-plan')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await until(find.text('测试系列-01.cbz'));
    expect(find.text('按计划导出 1 卷'), findsOneWidget);
    expect(find.text('仅保存计划'), findsNothing);
    expect(output.listSync(), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
