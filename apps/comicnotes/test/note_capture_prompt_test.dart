import 'dart:async';

import 'package:comicnotes/features/notes/note_capture_prompt.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('capture defaults use the page and factual region position', () {
    expect(
      defaultCaptureTitle(kind: AnnotationKind.bookmark, pageIndex: 2),
      '页面书签 · 第 3 页',
    );
    expect(
      defaultCaptureTitle(
        kind: AnnotationKind.region,
        pageIndex: 2,
        region: NormalizedRect(.75, .05, .95, .25),
      ),
      '画面收藏 · 第 3 页 · 右上',
    );
    expect(
      defaultCaptureTitle(
        kind: AnnotationKind.region,
        pageIndex: 0,
        region: NormalizedRect(.2, .2, .8, .8),
      ),
      '画面收藏 · 第 1 页 · 中央',
    );
  });

  testWidgets(
    'ignored prompt preserves focus, reading keys and saved default',
    (tester) async {
      final fixture = _HostFixture();
      await fixture.mount(tester);
      final note = _note('ignored');
      fixture.show(note);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, fixture.readerFocus);
      expect(find.text(note.title), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(fixture.pageMoves, 1);
      await tester.pump(const Duration(seconds: 5));
      expect(_prompt, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(_prompt, findsNothing);
      expect(fixture.saved(note).toJson(), note.toJson());
      expect(fixture.renamed, isEmpty);
      expect(fixture.focusChanges, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'editing pauses expiry and saves a trimmed name without a modal',
    (tester) async {
      final fixture = _HostFixture();
      await fixture.mount(tester, size: const Size(320, 640));
      final note = _note('renamed', region: NormalizedRect(.1, .1, .4, .4));
      fixture.show(note);
      await tester.pump();
      await tester.tap(_name);
      await tester.pump();
      await tester.enterText(_title, '  雨后的街道  ');
      await tester.pump(const Duration(seconds: 20));
      expect(_prompt, findsOneWidget);
      expect(fixture.saved(note).title, note.title);
      expect(fixture.focusChanges, [true]);
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(_save);
      await tester.pump();
      expect(fixture.saved(note).title, '雨后的街道');
      expect(fixture.saved(note).id, note.id);
      expect(fixture.saved(note).region!.toJson(), note.region!.toJson());
      expect(fixture.renamed.single.title, '雨后的街道');
      expect(_prompt, findsNothing);
      expect(FocusManager.instance.primaryFocus, fixture.readerFocus);
      expect(fixture.focusChanges, [true, false]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('empty input and cancellation keep the original saved name', (
    tester,
  ) async {
    final fixture = _HostFixture();
    await fixture.mount(tester);
    final note = _note('cancelled');
    fixture.show(note);
    await tester.pump();
    await tester.tap(_name);
    await tester.pump();
    await tester.enterText(_title, '   ');
    await tester.tap(_save);
    await tester.pump();
    expect(find.textContaining('请输入名称'), findsOneWidget);
    expect(fixture.renamed, isEmpty);
    await tester.enterText(_title, '未保存的标题');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(_prompt, findsNothing);
    expect(fixture.saved(note).toJson(), note.toJson());
    expect(fixture.renamed, isEmpty);
    expect(FocusManager.instance.primaryFocus, fixture.readerFocus);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rapid captures replace idle prompts and reset their expiry', (
    tester,
  ) async {
    final fixture = _HostFixture();
    await fixture.mount(tester);
    final first = _note('first');
    final second = _note('second', pageIndex: 1);
    fixture.show(first);
    await tester.pump(const Duration(seconds: 5));
    fixture.show(second);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(first.title), findsNothing);
    expect(find.text(second.title), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(_prompt, findsNothing);
    expect(fixture.saved(first).title, first.title);
    expect(fixture.saved(second).title, second.title);
    expect(fixture.store.forDocument('document'), hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'new captures preserve active input and wait through a slow save',
    (tester) async {
      final fixture = _HostFixture();
      await fixture.mount(tester);
      final first = _note('editing');
      final second = _note('second', pageIndex: 1);
      final latest = _note('latest', pageIndex: 2);
      final saving = Completer<Annotation>();
      fixture.show(first, rename: (_) => saving.future);
      await tester.pump();
      await tester.tap(_name);
      await tester.pump();
      await tester.enterText(_title, '正在命名的书签');
      fixture.show(second);
      await tester.pump();
      expect(tester.widget<TextField>(_title).controller!.text, '正在命名的书签');
      await tester.tap(_save);
      await tester.pump();
      fixture.show(latest);
      await tester.pump(const Duration(seconds: 12));
      expect(find.text('保存中…'), findsOneWidget);
      final renamed = NoteService(fixture.store).rename(first, '正在命名的书签');
      saving.complete(renamed);
      await tester.pumpAndSettle();
      expect(fixture.renamed.single.id, first.id);
      expect(fixture.saved(first).title, '正在命名的书签');
      expect(fixture.saved(second).title, second.title);
      expect(fixture.saved(latest).title, latest.title);
      expect(find.text(latest.title), findsOneWidget);
      expect(_title, findsNothing);
      await tester.pump(const Duration(seconds: 7));
      expect(_prompt, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('rename failure retains input for retry', (tester) async {
    final fixture = _HostFixture();
    await fixture.mount(tester);
    final note = _note('retry');
    var attempts = 0;
    fixture.show(
      note,
      rename: (title) {
        if (++attempts == 1) throw StateError('temporary database error');
        return NoteService(fixture.store).rename(note, title);
      },
    );
    await tester.pump();
    await tester.tap(_name);
    await tester.pump();
    await tester.enterText(_title, '重试后保留的名字');
    await tester.tap(_save);
    await tester.pump();
    expect(find.textContaining('输入已保留'), findsOneWidget);
    expect(tester.widget<TextField>(_title).controller!.text, '重试后保留的名字');
    expect(fixture.saved(note).title, note.title);
    await tester.pump(const Duration(seconds: 10));
    await tester.tap(_save);
    await tester.pump();
    expect(fixture.saved(note).title, '重试后保留的名字');
    expect(attempts, 2);
    expect(_prompt, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('disposal cancels expiry and does not save unfinished input', (
    tester,
  ) async {
    final fixture = _HostFixture();
    await fixture.mount(tester);
    final note = _note('leaving');
    fixture.show(note);
    await tester.pump();
    await tester.tap(_name);
    await tester.pump();
    await tester.enterText(_title, '还没确认');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    expect(fixture.saved(note).title, note.title);
    expect(fixture.renamed, isEmpty);
    expect(fixture.focusChanges, [true, false]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a submitted rename can finish safely after the reader leaves', (
    tester,
  ) async {
    final fixture = _HostFixture();
    await fixture.mount(tester);
    final note = _note('late-save');
    final saving = Completer<Annotation>();
    fixture.show(note, rename: (_) => saving.future);
    await tester.pump();
    await tester.tap(_name);
    await tester.pump();
    await tester.enterText(_title, '已经确认的名称');
    await tester.tap(_save);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    final saved = NoteService(fixture.store).rename(note, '已经确认的名称');
    saving.complete(saved);
    await tester.pump(const Duration(seconds: 10));
    expect(fixture.saved(note).title, '已经确认的名称');
    expect(fixture.renamed.single.id, note.id);
    expect(FocusManager.instance.primaryFocus, isNot(fixture.readerFocus));
    expect(tester.takeException(), isNull);
  });
}

final _prompt = find.byKey(const ValueKey('note-capture-prompt'));
final _name = find.byKey(const ValueKey('note-capture-name'));
final _title = find.byKey(const ValueKey('note-capture-title'));
final _save = find.byKey(const ValueKey('note-capture-save'));

Annotation _note(String id, {int pageIndex = 0, NormalizedRect? region}) =>
    Annotation(
      id: id,
      documentId: 'document',
      pageId: 'page-$pageIndex',
      pageIndex: pageIndex,
      kind: region == null ? AnnotationKind.bookmark : AnnotationKind.region,
      title: defaultCaptureTitle(
        kind: region == null ? AnnotationKind.bookmark : AnnotationKind.region,
        pageIndex: pageIndex,
        region: region,
      ),
      body: '',
      region: region,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

class _HostFixture {
  final key = GlobalKey<NoteCapturePromptHostState>();
  final store = MemoryAnnotationStore();
  final readerFocus = FocusNode();
  final focusChanges = <bool>[];
  final renamed = <Annotation>[];
  int pageMoves = 0;

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(800, 600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(readerFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteCapturePromptHost(
            key: key,
            onInputFocusChanged: focusChanges.add,
            child: Focus(
              focusNode: readerFocus,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowRight) {
                  pageMoves++;
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: const Text('reader'),
            ),
          ),
        ),
      ),
    );
    readerFocus.requestFocus();
    await tester.pump();
  }

  Annotation saved(Annotation note) => store
      .forDocument(note.documentId)
      .singleWhere((item) => item.id == note.id);

  void show(Annotation note, {FutureOr<Annotation> Function(String)? rename}) {
    store.save(note);
    key.currentState!.show(
      note: note,
      rename: rename ?? (title) => NoteService(store).rename(note, title),
      onRenamed: renamed.add,
      returnFocus: readerFocus.requestFocus,
    );
  }
}
