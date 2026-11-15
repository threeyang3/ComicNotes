import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/ipad_comicnotes_app.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

import 'ipad_notes_files_flow.dart';

const _noteTitle = '第 2 页的双色选区';
const _noteBody = '滑到第 2 页后框选的阅读笔记';
const _canvasKey = ValueKey('reader-trackpad');
const _leftPixel = (39, 176, 116);
const _rightPixel = (52, 115, 190);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('MANJIAN_IPAD_NOTES_PHASE');
  const run = String.fromEnvironment('MANJIAN_IPAD_NOTES_RUN');
  const exerciseFiles = bool.fromEnvironment('MANJIAN_IPAD_NOTES_FILES');

  testWidgets(
    'iPad touch reading and an image note survive a separate Runner process',
    (tester) async {
      expect(Platform.isIOS, isTrue);
      expect(phase, isIn(['write', 'resume']));
      expect(run, matches(RegExp(r'^[a-fA-F0-9-]{36}$')));
      final workspace = Directory(
        p.join(Directory.systemTemp.path, 'manjian-ipad-notes.$run'),
      );
      final writing = phase == 'write';
      expect(await workspace.exists(), !writing);
      if (writing) await workspace.create();
      var retain = false;
      addTearDown(() async {
        if (!retain) await workspace.delete(recursive: true);
      });
      final root = Directory(await workspace.resolveSymbolicLinks());
      final checkpoint = File(p.join(root.path, 'notes-checkpoint.json'));
      final previous = writing
          ? null
          : jsonDecode(await checkpoint.readAsString()) as Map<String, Object?>;
      if (previous != null) {
        expect(previous['pid'], isA<int>());
        expect(previous['pid'], isNot(pid), reason: 'Runner must relaunch');
      }

      final input = File(p.join(root.path, '模拟器触控阅读.cbz'));
      if (writing) await input.writeAsBytes(_cbzFixture(), flush: true);
      final messenger = tester.binding.defaultBinaryMessenger;
      const filePicker = MethodChannel('comicnotes/file-access');
      var pickerCalls = 0;
      messenger.setMockMethodCallHandler(filePicker, (call) async {
        // Supply only the user's Files choice. The app copies and opens the
        // temporary CBZ itself, using its real Dart file I/O fallback.
        if (call.method == 'pickFiles' && writing) {
          pickerCalls++;
          return {
            'paths': [input.path],
          };
        }
        throw MissingPluginException();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(filePicker, null));

      final deps = await openAppDependencies(isolatedTestDirectory: root);
      var mounted = true;
      Future<void> close() async {
        if (!mounted) return;
        mounted = false;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        deps.sources.dispose();
        deps.downloadQueue.dispose();
        deps.preparations.dispose();
        deps.readingProgressSync.dispose();
        deps.nutstoreSync.dispose();
        deps.baiduImportUpload.dispose();
        deps.accounts.dispose();
        deps.agentSettings.dispose();
        deps.readingStatistics.dispose();
        deps.personalReviews.dispose();
        deps.appPreferences.dispose();
        deps.readerPreferences.dispose();
        deps.database.dispose();
      }

      addTearDown(close);
      await tester.pumpWidget(IPadComicNotesApp(dependencies: deps));
      await tester.pumpAndSettle();
      final attachments = NoteAttachments(
        p.join(root.path, 'note-attachments'),
      );
      final reader = find.byType(ComicReaderScreen);
      final viewport = find.byKey(_canvasKey);
      final pageCanvas = find.byType(AnnotationCanvas).hitTestable();
      ComicReaderScreen currentReader() =>
          tester.widget<ComicReaderScreen>(reader);
      void expectVisiblePage(int pageNumber) {
        final label = find.descendant(
          of: reader,
          matching: find.text('$pageNumber / 3'),
        );
        expect(label, findsOneWidget);
        final bounds = tester.getRect(label);
        expect(bounds.isEmpty, isFalse);
        expect(tester.getRect(reader).contains(bounds.center), isTrue);
        expect(pageCanvas, findsWidgets);
      }

      if (writing) {
        expect(deps.catalog.entries, isEmpty);
        await tester.tap(find.byTooltip('导入漫画'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('导入本地文件…'));
        await _until(tester, () => deps.catalog.entries.length == 1, '导入 CBZ');
        await tester.pumpAndSettle();
        expect(pickerCalls, 1);
        final entry = deps.catalog.entries.single;
        final id = entry.document.id;
        expect(entry.document.pageCount, 3);
        expect(entry.replica?.kind, DocumentReplicaKind.managedLocal);
        expect(p.isWithin(root.path, entry.replica!.locator.value), isTrue);
        await tester.tap(find.widgetWithText(CNPosterCard, entry.series.title));
        await tester.pumpAndSettle();
        final volume = find.widgetWithText(
          ListTile,
          volumeDisplayName(entry, includeVolumeTitle: true),
        );
        await tester.ensureVisible(volume);
        await tester.tap(volume);
        await _until(tester, () => pageCanvas.evaluate().isNotEmpty, '显示首页');
        await tester.pumpAndSettle();
        expect(currentReader().initialPage, 0);
        expectVisiblePage(1);
        final document = currentReader().document;
        final notePage = document.pageAt(1).id;
        final lastPage = document.pageAt(2).id;

        Future<void> swipeTo(int pageIndex, PageId pageId) async {
          final bounds = tester.getRect(viewport);
          final direction =
              (currentReader().preferences.direction ??
                      (document.prefersRightToLeft
                          ? 'rightToLeft'
                          : 'leftToRight')) ==
                  'rightToLeft'
              ? 1
              : -1;
          await tester.timedDragFrom(
            bounds.center - Offset(direction * bounds.width * .27, 0),
            Offset(direction * bounds.width * .55, 0),
            const Duration(milliseconds: 400),
          );
          await _until(
            tester,
            () =>
                deps.catalog.browseDocument(id)?.progress?.pageIndex ==
                pageIndex,
            '手势翻到第 ${pageIndex + 1} 页',
          );
          await tester.pumpAndSettle();
          expect(deps.catalog.browseDocument(id)!.progress!.pageId, pageId);
          expectVisiblePage(pageIndex + 1);
        }

        await swipeTo(1, notePage);
        final viewer = find.descendant(
          of: viewport,
          matching: find.byType(InteractiveViewer),
        );
        double zoom() => tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!
            .value
            .getMaxScaleOnAxis();
        final fit = tester.getRect(pageCanvas.first);
        expect(zoom(), closeTo(1, .05));
        await _pinch(tester, viewport, from: .075, to: .22);
        expect(zoom(), greaterThan(1.35));
        expect(
          tester.getRect(pageCanvas.first).width,
          greaterThan(fit.width * 1.3),
        );
        expect(deps.catalog.browseDocument(id)!.progress!.pageId, notePage);
        await _pinch(tester, viewport, from: .24, to: .025);
        expect(zoom(), closeTo(1, .05));
        expect(deps.catalog.browseDocument(id)!.progress!.pageId, notePage);

        final addNote = find.byTooltip('添加笔记').hitTestable();
        if (addNote.evaluate().isEmpty) {
          await tester.tapAt(tester.getCenter(viewport));
          await tester.pumpAndSettle();
        }
        await tester.tap(addNote);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('画面笔记').hitTestable());
        await tester.pumpAndSettle();
        final capture = find
            .byWidgetPredicate(
              (widget) => widget is AnnotationCanvas && widget.enabled,
            )
            .hitTestable();
        final page = tester.getRect(capture);
        final selection = await tester.startGesture(
          page.topLeft + Offset(page.width * .20, page.height * .23),
          kind: PointerDeviceKind.touch,
        );
        await selection.moveBy(Offset(page.width * .24, page.height * .20));
        await tester.pump();
        await selection.moveBy(Offset(page.width * .30, page.height * .26));
        await selection.up();
        final editor = find.byKey(const ValueKey('note-body'));
        await _until(tester, () => editor.evaluate().isNotEmpty, '打开画面笔记编辑器');
        expect(deps.annotationStore.forDocument(id), isEmpty);
        await tester.enterText(
          find.byKey(const ValueKey('note-title')),
          _noteTitle,
        );
        await tester.enterText(editor, _noteBody);
        final save = find.widgetWithText(FilledButton, '保存').hitTestable();
        await tester.tap(save);
        await _until(
          tester,
          () => deps.annotationStore.forDocument(id).length == 1,
          '保存画面与文字',
        );
        await tester.pumpAndSettle();
        final note = deps.annotationStore.forDocument(id).single;
        expect(note.kind, AnnotationKind.region);
        expect(note.title, _noteTitle);
        expect(note.body, _noteBody);
        expect(note.pageIndex, 1);
        expect(note.pageId, notePage);
        final region = note.region!;
        expect(region.left, closeTo(.20, .02));
        expect(region.top, closeTo(.23, .02));
        expect(region.right, closeTo(.74, .02));
        expect(region.bottom, closeTo(.69, .02));
        final digest = await _checkAttachment(attachments, note);
        // Move away so the recovery check distinguishes a note jump from
        // ordinary resume-at-last-page behavior.
        await swipeTo(2, lastPage);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await close();
        await checkpoint.writeAsString(
          jsonEncode({
            'pid': pid,
            'document': id.value,
            'replica': entry.replica!.id.value,
            'note': note.toJson(),
            'attachmentSha256': digest,
            'lastPage': lastPage.value,
          }),
          flush: true,
        );
        retain = true;
        return;
      }

      final id = DocumentId(previous!['document']! as String);
      final entry = deps.catalog.browseDocument(id)!;
      final replica = entry.replica!;
      expect(replica.kind, DocumentReplicaKind.managedLocal);
      expect(replica.id.value, previous['replica']);
      expect(p.isWithin(root.path, replica.locator.value), isTrue);
      expect(
        await File(replica.locator.value).exists(),
        isTrue,
        reason:
            'Managed comic must still be readable after restart. '
            'Locator: ${replica.locator.value}; active library: ${root.path}',
      );
      final note = deps.annotationStore.forDocument(id).single;
      expect(note.toJson(), previous['note']);
      expect(
        await _checkAttachment(attachments, note),
        previous['attachmentSha256'],
      );
      expect(entry.progress?.pageIndex, 2);
      expect(entry.progress?.pageId?.value, previous['lastPage']);
      expect(reader, findsNothing);
      await _selectNotes(tester);
      final card = find.byKey(ValueKey('note-card-${note.id.value}'));
      await _until(tester, () => card.evaluate().isNotEmpty, '显示保存的笔记');
      expect(
        find.descendant(of: card, matching: find.text(_noteTitle)),
        findsOneWidget,
      );
      if (exerciseFiles) await exerciseIPadNotesFiles(tester, root);
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      final preview = find.byTooltip('点击查看完整图片');
      await _until(tester, () => preview.evaluate().isNotEmpty, '加载保存的摘录');
      final editor = tester.widget<TextField>(
        find.byKey(const ValueKey('note-body')),
      );
      expect(editor.controller?.text, _noteBody);
      final returnToComic = find
          .byWidgetPredicate(
            (widget) => widget is IconButton && widget.tooltip == '回到漫画',
          )
          .hitTestable();
      expect(tester.widget<IconButton>(returnToComic).onPressed, isNotNull);
      await tester.tap(returnToComic);
      await _until(tester, () => reader.evaluate().isNotEmpty, '从笔记返回原页');
      await tester.pumpAndSettle();
      expect(currentReader().document.id, id);
      expect(currentReader().initialPage, 1);
      expect(currentReader().document.pageAt(1).id, note.pageId);
      expect(currentReader().sourceAnnotation?.id, note.id);
      final highlight = find.byKey(const ValueKey('source-region-highlight'));
      await _until(tester, () => highlight.evaluate().isNotEmpty, '显示原页选区');
      expect(highlight, findsOneWidget);
      expect(deps.catalog.browseDocument(id)!.progress?.pageIndex, 2);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await close();
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

List<int> _cbzFixture() {
  final archive = Archive();
  const colors = [(153, 54, 53), _leftPixel, (145, 77, 183)];
  for (final (index, base) in colors.indexed) {
    final page = img.Image(width: 384, height: 512);
    for (final pixel in page) {
      final (red, green, blue) = index == 1 && pixel.x >= page.width ~/ 2
          ? _rightPixel
          : base;
      pixel.setRgb(red, green, blue);
    }
    archive.addFile(
      ArchiveFile.bytes('page-${index + 1}.png', img.encodePng(page)),
    );
  }
  return ZipEncoder().encode(archive);
}

Future<String> _checkAttachment(
  NoteAttachments attachments,
  Annotation note,
) async {
  final status = await attachments.inspect(note);
  expect(status.state, NoteAttachmentState.healthy, reason: status.message);
  expect(status.provenance['documentId'], note.documentId.value);
  expect(status.provenance['pageId'], note.pageId.value);
  expect(status.provenance['pageIndex'], 1);
  final image = (await attachments.read(note))!;
  expect(image.alreadyCropped, isTrue);
  final crop = img.decodePng(image.bytes)!;
  expect(crop.width, inInclusiveRange(100, 300));
  expect(crop.height, inInclusiveRange(120, 360));
  (int, int, int) sampled(int x) {
    final pixel = crop.getPixel(x, crop.height ~/ 2);
    return (pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt());
  }

  expect(sampled(crop.width ~/ 4), _leftPixel);
  expect(sampled(crop.width * 3 ~/ 4), _rightPixel);
  return sha256.convert(image.bytes).toString();
}

Future<void> _pinch(
  WidgetTester tester,
  Finder viewport, {
  required double from,
  required double to,
}) async {
  final rect = tester.getRect(viewport);
  Offset point(int side, double halfGap) =>
      rect.center + Offset(side * rect.width * halfGap, 0);
  final left = await tester.startGesture(point(-1, from), pointer: 21);
  final right = await tester.startGesture(point(1, from), pointer: 22);
  for (var step = 1; step <= 12; step++) {
    final distance = from + (to - from) * step / 12;
    await left.moveTo(point(-1, distance));
    await right.moveTo(point(1, distance));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await left.up();
  await right.up();
  await tester.pumpAndSettle();
}

Future<void> _selectNotes(WidgetTester tester) async {
  final navigation = find.byTooltip('打开导航').hitTestable();
  if (navigation.evaluate().isNotEmpty) {
    await tester.tap(navigation);
    await tester.pumpAndSettle();
  }
  final notes = find.widgetWithText(CNSidebarItem, '笔记');
  await tester.ensureVisible(notes);
  await tester.tap(notes);
  await tester.pumpAndSettle();
}

Future<void> _until(
  WidgetTester tester,
  bool Function() ready,
  String step,
) async {
  for (var attempt = 0; attempt < 160; attempt++) {
    if (ready()) return;
    await tester.pump(const Duration(milliseconds: 50));
  }
  fail('等候超时 $step');
}
