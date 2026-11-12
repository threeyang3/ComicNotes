import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const imageChannel = MethodChannel('comicnotes/image-clipboard');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets('gallery and detail copy the durable full crop while offline', (
    tester,
  ) async {
    _prepareMac(tester);
    final fixture = await _fixture(tester);
    final clipboard = _ClipboardSpy();
    messenger.setMockMethodCallHandler(imageChannel, clipboard.handle);
    addTearDown(() => messenger.setMockMethodCallHandler(imageChannel, null));
    try {
      await _mount(tester, fixture);
      final copyButton = find
          .byKey(const ValueKey('copy-capture'))
          .hitTestable();
      expect(copyButton, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text(fixture.note.body)));
      await tester.pumpAndSettle();
      await _copy(tester, clipboard, () async {
        await tester.tap(copyButton);
      });
      _expectOriginalPNG(clipboard.calls.single, fixture);
      expect(find.text('已复制完整图片'), findsOneWidget);
      expect(fixture.sourceOpens, 0);

      await tester.tap(find.text(fixture.note.body));
      await tester.pumpAndSettle();
      await _copy(tester, clipboard, () async {
        // The second button belongs to the selected note's detail toolbar.
        await tester.tap(find.byTooltip('复制图片').last);
      });
      expect(clipboard.calls, hasLength(2));
      _expectOriginalPNG(clipboard.calls.last, fixture);
      expect(
        fixture.store.forDocument('document').single.toJson(),
        fixture.before,
      );
      expect(fixture.sourceOpens, 0);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'bulk tagging an orphan keeps its source disabled and crop intact',
    (tester) async {
      _prepareMac(tester);
      final fixture = await _fixture(tester);
      final clipboard = _ClipboardSpy();
      const forms = MethodChannel('comicnotes/forms');
      _selectNativeMenu(tester, '添加标签');
      messenger.setMockMethodCallHandler(imageChannel, clipboard.handle);
      messenger.setMockMethodCallHandler(forms, (call) async {
        expect(call.method, 'show');
        expect(call.arguments['submit'], '添加标签');
        return {'tags': '批量新增'};
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(imageChannel, null);
        messenger.setMockMethodCallHandler(forms, null);
      });
      try {
        await _mount(tester, fixture, sourceAvailable: false);
        await tester.tap(find.text(fixture.note.body));
        await tester.pumpAndSettle();
        IconButton sourceButton() => tester.widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('回到漫画'),
            matching: find.byType(IconButton),
          ),
        );
        expect(sourceButton().onPressed, isNull);
        await tester.tap(find.byTooltip('选择笔记'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Checkbox));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('批量标签'));
        await tester.pumpAndSettle();
        expect(sourceButton().onPressed, isNull);
        expect(find.text('检查原作版本与页面'), findsNothing);
        final saved = fixture.store.forDocument('document').single;
        expect(saved.body, fixture.note.body);
        expect(saved.tags.toSet(), {...fixture.note.tags, '批量新增'});
        await _copy(tester, clipboard, () async {
          await tester.tap(find.byTooltip('复制图片').last);
        });
        _expectOriginalPNG(clipboard.calls.single, fixture);
        expect(fixture.sourceOpens, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'context menu copy reports native failure without changing a note',
    (tester) async {
      _prepareMac(tester);
      final fixture = await _fixture(tester);
      final clipboard = _ClipboardSpy()..fail = true;
      messenger.setMockMethodCallHandler(imageChannel, clipboard.handle);
      addTearDown(() => messenger.setMockMethodCallHandler(imageChannel, null));
      try {
        await _mount(tester, fixture);
        await _copy(tester, clipboard, () async {
          await tester.tap(
            find.text(fixture.note.body),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('复制图片').last);
        });
        _expectOriginalPNG(clipboard.calls.single, fixture);
        expect(find.text('已复制完整图片'), findsNothing);
        expect(find.textContaining('图片未复制'), findsOneWidget);
        expect(
          fixture.store.forDocument('document').single.toJson(),
          fixture.before,
        );
        expect(fixture.sourceOpens, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('Cmd+C copies selected image but preserves normal text copying', (
    tester,
  ) async {
    _prepareMac(tester);
    final fixture = await _fixture(tester);
    final clipboard = _ClipboardSpy();
    String? textCopied;
    messenger.setMockMethodCallHandler(imageChannel, clipboard.handle);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        textCopied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(imageChannel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    try {
      await _mount(tester, fixture);
      await tester.tap(find.text(fixture.note.body));
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'notes-workspace');
      await _copy(tester, clipboard, () => _commandCopy(tester));
      _expectOriginalPNG(clipboard.calls.single, fixture);

      final field = find.byKey(const ValueKey('note-body'));
      await tester.tap(field);
      await tester.pump();
      tester.widget<TextField>(field).controller!.selection =
          const TextSelection(baseOffset: 0, extentOffset: 2);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.widget is EditableText ||
            focused?.findAncestorWidgetOfExactType<EditableText>() != null,
        isTrue,
      );
      await _commandCopy(tester);
      await tester.pumpAndSettle();
      expect(textCopied, '素材');
      expect(clipboard.calls, hasLength(1));
      expect(
        fixture.store.forDocument('document').single.toJson(),
        fixture.before,
      );
      expect(fixture.sourceOpens, 0);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void _selectNativeMenu(WidgetTester tester, String label) {
  const menu = MethodChannel('comicnotes/context-menu');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(menu, (call) async {
    expect(call.method, 'show');
    final items = (call.arguments['items'] as List).cast<Map>();
    final item = items.singleWhere((item) => item['label'] == label);
    expect(item['enabled'], isTrue);
    return item['id'];
  });
  addTearDown(() => messenger.setMockMethodCallHandler(menu, null));
}

void _prepareMac(WidgetTester tester) {
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  final native = CNNativeGlass.available;
  CNNativeGlass.available = false;
  tester.view.physicalSize = const Size(1320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    debugDefaultTargetPlatformOverride = null;
    CNNativeGlass.available = native;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<_Fixture> _fixture(WidgetTester tester) async {
  final fixture = await tester.runAsync(() async {
    final root = await Directory.systemTemp.createTemp('manjian-copy-flow-');
    final note = Annotation(
      id: 'capture',
      documentId: 'document',
      publicationId: 'volume',
      pageId: 'stable-page',
      pageIndex: 3,
      kind: AnnotationKind.region,
      body: '素材正文：保持原始选区',
      tags: ['构图', '表情'],
      region: NormalizedRect(.1, .2, .8, .9),
      createdAt: DateTime.utc(2026, 11, 1),
      updatedAt: DateTime.utc(2026, 11, 2),
    );
    final pixels = img.Image(width: 900, height: 1200);
    pixels.setPixelRgba(0, 0, 234, 72, 38, 255);
    final bytes = Uint8List.fromList(img.encodePng(pixels));
    final attachments = NoteAttachments('${root.path}/attachments');
    await attachments.save(
      note,
      ResolvedAnnotationImage(
        bytes: bytes,
        quality: AnnotationImageQuality.original,
        alreadyCropped: true,
      ),
    );
    return _Fixture(root, note, attachments, bytes);
  });
  addTearDown(() => fixture!.root.deleteSync(recursive: true));
  return fixture!;
}

Future<void> _mount(
  WidgetTester tester,
  _Fixture fixture, {
  bool sourceAvailable = true,
}) async {
  final series = Series(id: const SeriesId('series'), title: '图文素材');
  await tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.light(),
      home: Scaffold(
        body: NotesGallery(
          catalog: MemoryLibraryCatalog([
            if (sourceAvailable)
              LibraryEntry(
                series: series,
                publication: Publication(
                  id: const PublicationId('volume'),
                  seriesId: series.id,
                  title: '第一卷',
                ),
                document: Document(
                  id: const DocumentId('document'),
                  format: DocumentFormat.cbz,
                  pageCount: 12,
                ),
              ),
          ]),
          store: fixture.store,
          attachments: NoteAttachments(fixture.attachments.directory),
          openDocument: (_) async {
            fixture.sourceOpens++;
            throw StateError('original source is offline');
          },
          onRead: (_, _) async {},
        ),
      ),
    ),
  );
  await _pumpExternalWork(
    tester,
    () => find.byType(Image).evaluate().isNotEmpty,
  );
  final provider = tester.widget<Image>(find.byType(Image).first).image;
  final image = provider is ResizeImage ? provider.imageProvider : provider;
  final thumbnail = img.decodePng((image as MemoryImage).bytes)!;
  expect(thumbnail.width, lessThanOrEqualTo(400));
  expect(thumbnail.height, lessThanOrEqualTo(800));
  expect([thumbnail.width, thumbnail.height], isNot([900, 1200]));
}

Future<void> _copy(
  WidgetTester tester,
  _ClipboardSpy clipboard,
  Future<void> Function() action,
) async {
  clipboard.arrived = Completer<void>();
  await action();
  await _pumpExternalWork(tester, () => clipboard.arrived!.isCompleted);
  await tester.pumpAndSettle();
}

/// File IO and engine codecs finish outside the test clock, while their
/// continuations and queued thumbnail work still need Flutter's fake microtasks
/// drained. Waiting for either clock alone leaves the other queue blocked.
Future<void> _pumpExternalWork(
  WidgetTester tester,
  bool Function() completed,
) async {
  final elapsed = Stopwatch()..start();
  while (!completed() && elapsed.elapsed < const Duration(seconds: 5)) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump();
  expect(completed(), isTrue, reason: 'external image work did not complete');
}

Future<void> _commandCopy(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
}

void _expectOriginalPNG(MethodCall call, _Fixture fixture) {
  expect(call.method, 'writeImage');
  final bytes = (call.arguments as Map)['png'];
  expect(bytes, isA<Uint8List>());
  expect(bytes, fixture.original);
  final decoded = img.decodePng(bytes as Uint8List)!;
  expect([decoded.width, decoded.height], [900, 1200]);
  expect(decoded.getPixel(0, 0).a, 255);
}

class _Fixture {
  _Fixture(this.root, this.note, this.attachments, this.original)
    : store = MemoryAnnotationStore([note]),
      before = note.toJson();
  final Directory root;
  final Annotation note;
  final NoteAttachments attachments;
  final Uint8List original;
  final MemoryAnnotationStore store;
  final Map<String, Object?> before;
  int sourceOpens = 0;
}

class _ClipboardSpy {
  final calls = <MethodCall>[];
  Completer<void>? arrived;
  bool fail = false;
  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    arrived?.complete();
    if (fail) throw PlatformException(code: 'clipboard_failed');
    return null;
  }
}
