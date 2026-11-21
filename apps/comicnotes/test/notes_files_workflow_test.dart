import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_backup.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_publication_panel.dart';
import 'package:comicnotes/features/notes/note_publication_service.dart';
import 'package:comicnotes/features/notes/note_publication_store.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

void main() {
  const files = MethodChannel('comicnotes/ipad-files');
  const access = MethodChannel('comicnotes/file-access');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('manjian-files-workflow-');
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(files, null);
    messenger.setMockMethodCallHandler(access, null);
    root.deleteSync(recursive: true);
  });

  testWidgets(
    'backup waits for Files, ignores repeated commands, cleans cancel and retry',
    (tester) async {
      final store = MemoryAnnotationStore([_note('one')]);
      final key = await _mount(tester, store, root);
      var started = Completer<String>();
      var result = Completer<bool>();
      final stages = <String>[];
      messenger.setMockMethodCallHandler(files, (call) async {
        try {
          expectSync(call.method, 'exportDirectory');
          final directory = call.arguments as String;
          stages.add(directory);
          final manifest =
              jsonDecode(
                    File(
                      p.join(directory, 'notes-backup.json'),
                    ).readAsStringSync(),
                  )
                  as Map;
          expectSync(manifest['format'], 'manjian-notes-backup');
          expectSync((manifest['annotations'] as List).length, 1);
          started.complete(directory);
          return result.future;
        } catch (error, stack) {
          // Native errors are deliberately caught by the production workflow.
          // Surface a failing fixture assertion to the test as well.
          if (!started.isCompleted) started.completeError(error, stack);
          rethrow;
        }
      });

      final first = key.currentState!.openAgentAction('backupNotes');
      final duplicate = key.currentState!.openAgentAction('backupNotes');
      final firstPath = await _complete(
        tester,
        started.future,
        reason: 'presenting the first Files export',
      );
      await _complete(tester, duplicate, reason: 'ignoring a repeated command');
      expect(stages, hasLength(1));
      expect(Directory(firstPath).existsSync(), isTrue);
      result.complete(false);
      await _complete(tester, first, reason: 'cancelling the Files export');
      await tester.pumpAndSettle();
      expect(find.text('笔记独立备份完成'), findsNothing);
      expect(find.text('已取消备份导出'), findsOneWidget);
      expect(Directory(firstPath).parent.existsSync(), isFalse);
      expect(store.count(AnnotationQuery()), 1);

      started = Completer<String>();
      result = Completer<bool>();
      final retry = key.currentState!.openAgentAction('backupNotes');
      final secondPath = await _complete(
        tester,
        started.future,
        reason: 'presenting the retried Files export',
      );
      expect(secondPath, isNot(firstPath));
      result.complete(true);
      await _waitFor(tester, find.text('笔记独立备份完成'));
      expect(find.textContaining(secondPath), findsNothing);
      await tester.tap(find.text('好'));
      await _complete(tester, retry, reason: 'finishing the successful export');
      await tester.pumpAndSettle();
      expect(Directory(secondPath).parent.existsSync(), isFalse);
      expect(store.count(AnnotationQuery()), 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'notes restore holds its Files grant through confirmation and preserves existing notes',
    (tester) async {
      final source = MemoryAnnotationStore([_note('imported')]);
      final backup = await _complete(
        tester,
        NoteBackup(
          store: source,
          attachments: NoteAttachments(p.join(root.path, 'source-attachments')),
        ).create(root.path),
        reason: 'creating the temporary restore fixture',
      );
      final store = MemoryAnnotationStore([_note('existing')]);
      final key = await _mount(tester, store, root);
      var picks = 0;
      final released = <String>[];
      messenger.setMockMethodCallHandler(access, (call) async {
        if (call.method == 'pickFolder') {
          return {
            'paths': [backup.directory],
            'lease': 'grant-${++picks}',
          };
        }
        if (call.method == 'release') {
          released.add(call.arguments as String);
        }
        return null;
      });

      final cancelled = key.currentState!.openAgentAction('restoreNotes');
      await _waitFor(tester, find.text('恢复独立笔记备份？'));
      expect(released, isEmpty);
      await tester.tap(find.text('取消').last);
      await _complete(tester, cancelled, reason: 'cancelling restore');
      await tester.pumpAndSettle();
      expect(released, ['grant-1']);
      expect(store.count(AnnotationQuery()), 1);

      final restore = key.currentState!.openAgentAction('restoreNotes');
      await _waitFor(tester, find.text('恢复独立笔记备份？'));
      await tester.tap(find.text('恢复笔记').last);
      await _waitFor(tester, find.text('笔记恢复完成'));
      expect(released, ['grant-1']);
      expect(store.count(AnnotationQuery()), 2);
      expect(store.query(AnnotationQuery()).map((note) => note.body).toSet(), {
        'body-existing',
        'body-imported',
      });
      await tester.tap(find.text('好'));
      await _complete(tester, restore, reason: 'finishing restore');
      await tester.pumpAndSettle();
      expect(released, ['grant-1', 'grant-2']);
      expect(
        File(p.join(backup.directory, 'notes-backup.json')).existsSync(),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'publication keeps Files authorization through preview, cancellation and writing',
    (tester) async {
      tester.view.physicalSize = const Size(1320, 1050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final directory = Directory(p.join(root.path, 'vault'))..createSync();
      final manual = File(p.join(directory.path, 'work.md'))
        ..writeAsStringSync('# 手工内容\n');
      var released = false;
      var finished = Completer<void>();
      final allowImage = Completer<void>();
      var imageReads = 0;
      NotePublicationResult? published;
      final publications = NotePublicationStore(p.join(root.path, 'support'));
      messenger.setMockMethodCallHandler(access, (call) async {
        if (call.method == 'pickFolder') {
          return {
            'paths': [directory.path],
            'lease': 'publication',
          };
        }
        if (call.method == 'release') released = true;
        return null;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                try {
                  published = await showNotePublication(
                    context,
                    service: NotePublicationService(
                      store: publications,
                      resolveImage: (_) async {
                        imageReads++;
                        await allowImage.future;
                        return ResolvedAnnotationImage(
                          bytes: Uint8List.fromList(
                            image.encodePng(image.Image(width: 8, height: 5)),
                          ),
                          alreadyCropped: true,
                          quality: AnnotationImageQuality.original,
                        );
                      },
                    ),
                    scopeKey: 'document:document',
                    scopeTitle: '作品',
                    exportScope: '一则笔记',
                    annotations: [_note('one')],
                    sourceTitles: const {'document': '作品'},
                  );
                } finally {
                  finished.complete();
                }
              },
              child: const Text('发布'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('发布'));
      await _waitFor(tester, find.text('选择作品随记'));
      expect(released, isFalse);
      await tester.tap(find.text('work.md'));
      await tester.pump();
      await tester.tap(find.text('生成预览'));
      await _waitFor(tester, find.text('发布预览'));
      expect(released, isFalse);
      expect(imageReads, 0);
      await tester.tap(find.text('取消').last);
      await _complete(
        tester,
        finished.future,
        reason: 'closing publication preview and releasing its grant',
      );
      await tester.pumpAndSettle();
      expect(released, isTrue);
      expect(published, isNull);
      expect(manual.readAsStringSync(), '# 手工内容\n');

      released = false;
      finished = Completer<void>();
      await tester.tap(find.text('发布'));
      await _waitFor(tester, find.text('选择作品随记'));
      await tester.tap(find.text('work.md'));
      await tester.pump();
      await tester.tap(find.text('生成预览'));
      await _waitFor(tester, find.text('发布预览'));
      expect(imageReads, 0);
      await tester.tap(find.text('追加 1 则'));
      await _driveUntil(
        tester,
        () => imageReads == 1,
        reason: 'loading the confirmed publication image',
      );
      expect(released, isFalse);
      expect(manual.readAsStringSync(), '# 手工内容\n');
      allowImage.complete();
      await _complete(
        tester,
        finished.future,
        reason: 'publishing the selected note and releasing its grant',
      );
      await tester.pumpAndSettle();
      expect(released, isTrue);
      expect(published!.added, 1);
      expect(published!.recordPending, isFalse);
      final markdown = manual.readAsStringSync();
      expect(markdown, startsWith('# 手工内容\n'));
      expect(markdown, contains('body-one'));
      expect(markdown, contains('<!-- manjian:published:v1:'));
      final target = publications.targetForScope('document:document')!;
      expect(publications.recordsForTarget(target.id).keys, ['one']);
      expect(
        directory
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => p.extension(file.path) == '.png'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'incremental Obsidian export retains manual files and retries grant cleanup',
    (tester) async {
      final note = _note('one');
      final store = MemoryAnnotationStore([note]);
      final bytes = Uint8List.fromList(
        image.encodePng(image.Image(width: 8, height: 5)),
      );
      await _complete(
        tester,
        NoteAttachments(p.join(root.path, 'attachments')).save(
          note,
          ResolvedAnnotationImage(
            bytes: bytes,
            alreadyCropped: true,
            quality: AnnotationImageQuality.original,
          ),
        ),
        reason: 'saving the local image fixture',
      );
      await _mount(tester, store, root);
      final directory = Directory(p.join(root.path, 'vault'))..createSync();
      final manual = File(p.join(directory.path, 'manual.md'))
        ..writeAsStringSync('# 我的原稿\n');
      var releases = 0;
      final released = Completer<void>();
      messenger.setMockMethodCallHandler(access, (call) async {
        if (call.method == 'pickFolder') {
          return {
            'paths': [directory.path],
            'lease': 'obsidian',
          };
        }
        if (call.method == 'release') {
          releases++;
          if (releases == 1) throw PlatformException(code: 'temporary');
          released.complete();
        }
        return null;
      });
      await tester.tap(find.byKey(const ValueKey('notes-export-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('增量导出到 Obsidian…'));
      await _waitFor(tester, find.textContaining('Obsidian：新增 1 则'));
      await _complete(
        tester,
        released.future,
        reason: 'retrying Obsidian grant cleanup',
      );
      await tester.pumpAndSettle();
      expect(releases, 2);
      expect(manual.readAsStringSync(), '# 我的原稿\n');
      expect(
        directory
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => p.basename(file.path) == 'manifest.json'),
        hasLength(1),
      );
      expect(store.count(AnnotationQuery()), 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'iPad hides desktop Eagle and rejects a direct request without opening the source',
    (tester) async {
      final key = await _mount(
        tester,
        MemoryAnnotationStore([_note('one')]),
        root,
      );
      await tester.tap(find.byKey(const ValueKey('notes-export-menu')));
      await tester.pumpAndSettle();
      expect(find.text('导入到 Eagle…'), findsNothing);
      expect(find.text('导出 Markdown 与原图快照…'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await _complete(
        tester,
        key.currentState!.openAgentAction('exportNotesEagle'),
        reason: 'rejecting the unsupported Eagle action',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Eagle 导入需要在电脑端使用'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}

Annotation _note(String id) => Annotation(
  id: id,
  documentId: 'document',
  pageId: 'page',
  pageIndex: 0,
  kind: AnnotationKind.pageNote,
  title: 'title-$id',
  body: 'body-$id',
  createdAt: DateTime.utc(2026, 11, 19),
  updatedAt: DateTime.utc(2026, 11, 19),
);

Future<GlobalKey<NotesGalleryState>> _mount(
  WidgetTester tester,
  MemoryAnnotationStore store,
  Directory root,
) async {
  tester.view.physicalSize = const Size(1320, 1050);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey<NotesGalleryState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: NotesGallery(
          key: key,
          catalog: MemoryLibraryCatalog(),
          store: store,
          attachments: NoteAttachments(p.join(root.path, 'attachments')),
          openDocument: (_) async =>
              throw StateError('No source read expected'),
          onRead: (_, _) async {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  await _driveUntil(
    tester,
    () => finder.evaluate().isNotEmpty,
    reason: 'showing $finder',
  );
  expect(finder, findsOneWidget);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<T> _complete<T>(
  WidgetTester tester,
  Future<T> operation, {
  required String reason,
}) async {
  var completed = false;
  late T result;
  Object? error;
  StackTrace? stack;
  unawaited(
    operation.then<void>(
      (value) {
        result = value;
        completed = true;
      },
      onError: (Object failure, StackTrace trace) {
        error = failure;
        stack = trace;
        completed = true;
      },
    ),
  );
  await _driveUntil(tester, () => completed, reason: reason);
  if (error != null) Error.throwWithStackTrace(error!, stack!);
  return result;
}

Future<void> _driveUntil(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  // File and native-channel completions cross the real event loop, while
  // their callbacks and dialog transitions can require the widget fake clock.
  // Never await an operation inside runAsync: that can wait on a fake-clock
  // callback indefinitely and prevent even the test timeout from running.
  for (var step = 0; step < 300 && !ready(); step++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  final visibleText = ready()
      ? ''
      : tester
            .widgetList<Text>(find.byType(Text))
            .map((widget) => widget.data ?? '')
            .where((text) => text.isNotEmpty)
            .take(35)
            .join(' | ');
  expect(
    ready(),
    isTrue,
    reason: 'Timed out while $reason. Visible text: $visibleText',
  );
}
