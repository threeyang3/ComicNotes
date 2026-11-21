import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/workspace_app.dart';
import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/library/library_sidebar.dart';
import 'package:comicnotes/features/sync/portable_file_folder.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../test/fixtures/library_navigation.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows opens a Unicode CBZ through the desktop file inbox', (
    tester,
  ) async {
    expect(Platform.isWindows, isTrue);
    // The native Debug runner also needs this per-run directory for its
    // singleton mutex and credentials. Release builds ignore the variable.
    final nativeRoot = Platform.environment['MANJIAN_WINDOWS_TEST_ROOT'];
    expect(nativeRoot, isNotNull, reason: 'Use the Windows acceptance script.');
    final root = await Directory.systemTemp.createTemp('manjian-windows-ui.');
    addTearDown(() => root.delete(recursive: true));
    final library = await Directory(p.join(root.path, '资料库')).create();
    final dependencies = await openAppDependencies(
      isolatedTestDirectory: library,
    );
    var closed = false;
    Future<void> closeWorkspace() async {
      if (closed) return;
      closed = true;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      dependencies.downloadQueue.dispose();
      dependencies.preparations.dispose();
      dependencies.sources.dispose();
      dependencies.accounts.dispose();
      dependencies.nutstoreSync.dispose();
      dependencies.baiduImportUpload.dispose();
      dependencies.readingProgressSync.dispose();
      dependencies.readingStatistics.dispose();
      dependencies.personalReviews.dispose();
      dependencies.contentSearch?.dispose();
      (dependencies.catalog as SqliteLibraryCatalog).close();
    }

    addTearDown(closeWorkspace);
    final files = await Directory(p.join(root.path, '原文件')).create();
    final comic = await _comic(p.join(files.path, '月光花园 第01卷.cbz'));

    await tester.pumpWidget(buildComicNotesWorkspace(dependencies));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('library-window-toolbar')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('library-native-window-controls-space')),
      findsNothing,
    );

    final launched = await Process.start(Platform.resolvedExecutable, [
      comic.path,
    ]);
    var exited = false;
    final exitCode = launched.exitCode.then((value) {
      exited = true;
      return value;
    });
    addTearDown(() {
      if (!exited) launched.kill();
    });
    final reader = find.byType(ComicReaderScreen);
    await _until(tester, () => exited && reader.evaluate().isNotEmpty);
    expect(await exitCode, 0);
    final book = dependencies.catalog.browseEntries.single;
    expect(book.document.pageCount, 3);
    expect(book.originLocations, contains(comic.path));
    expect(book.replica?.location, isNot(comic.path));
    expect(await comic.exists(), isTrue);
    expect(find.byTooltip('导出或复制图片'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-cancel-opening')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await _until(
      tester,
      () =>
          dependencies.catalog
              .browseDocument(book.document.id)
              ?.progress
              ?.pageIndex ==
          1,
    );
    await tester.tap(find.byTooltip('添加笔记'));
    await tester.pumpAndSettle();
    final bookmark = find.text('页面书签').first;
    _expectWindowsFont(tester, bookmark);
    await tester.tap(bookmark);
    await _until(
      tester,
      () =>
          dependencies.annotationStore.forDocument(book.document.id).isNotEmpty,
    );
    final annotation = dependencies.annotationStore
        .forDocument(book.document.id)
        .single;
    expect(annotation.kind, AnnotationKind.bookmark);
    expect(annotation.pageIndex, 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加笔记'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('整页笔记').first);
    final titleField = find.byKey(const ValueKey('note-title'));
    await _until(tester, () => titleField.evaluate().isNotEmpty);
    const noteTitle = '雨后画面 · Windows 123';
    await tester.enterText(titleField, noteTitle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存').last);
    await _until(
      tester,
      () => dependencies.annotationStore
          .forDocument(book.document.id)
          .any((note) => note.title == noteTitle),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpAndSettle();
    final back = find.byTooltip('Back').hitTestable();
    await _until(tester, () => back.evaluate().isNotEmpty);
    await tester.tap(back);
    await _until(tester, () => reader.evaluate().isEmpty);
    await tester.pumpAndSettle();
    final sidebar = find.byType(LibrarySidebar);
    for (final (section, heading) in const [
      ('主页', '主页'),
      ('漫画', '漫画'),
      ('画集', '画集'),
      ('轻小说', '轻小说'),
      ('媒体库', '媒体库'),
      ('欲读清单', '欲读清单'),
      ('已下载', '文件'),
      ('本地导入', '文件'),
      ('题材标签', '题材标签'),
      ('阅读统计', '阅读统计'),
      ('笔记', '笔记工作区'),
      ('网盘来源', '网盘来源'),
      ('设置', '设置'),
    ]) {
      if (librarySidebarItem(section).evaluate().isNotEmpty) {
        _expectWindowsFont(
          tester,
          find.descendant(of: sidebar, matching: find.text(section)),
        );
      }
      await tapLibraryDestination(tester, section);
      await tester.pumpAndSettle();
      final title = find.byKey(const ValueKey('library-window-title'));
      expect(tester.widget<Text>(title).data, heading);
      _expectWindowsFont(tester, title);
      if (heading == '文件') {
        _expectWindowsFont(tester, find.text(section));
      }
      if (section == '笔记') {
        _expectWindowsFont(tester, find.text(noteTitle).first);
      }
      expect(tester.takeException(), isNull, reason: section);
    }
    dependencies.appPreferences.setTheme(ThemeMode.dark);
    await tester.pumpAndSettle();
    final settingsSearch = find.byKey(const ValueKey('settings-search'));
    final editor = find.descendant(
      of: settingsSearch,
      matching: find.byType(EditableText),
    );
    final style = tester.widget<EditableText>(editor).style;
    expect(style.fontFamily, 'Segoe UI');
    expect(style.fontFamilyFallback?.first, 'Microsoft YaHei UI');
    await tester.enterText(editor, '阅读');
    await tester.pumpAndSettle();
    expect(find.text('阅读'), findsWidgets);
    expect(tester.takeException(), isNull);
    final destination = await Directory(p.join(root.path, '备份')).create();
    final backup = LibraryBackup(library.path);
    final saved = await backup.create(destination.path);
    await backup.prepareRestore(saved);
    await closeWorkspace();
    expect(await backup.applyPendingRestore(), isNotNull);
    final restored = SqliteLibraryCatalog(
      sqlite3.open(p.join(library.path, 'comicnotes.sqlite')),
    );
    addTearDown(restored.close);
    expect(restored.browseDocument(book.document.id)?.progress?.pageIndex, 1);

    const credentials = KeychainCredentialStore();
    const key = 'comicnotes/acceptance/windows';
    addTearDown(() => credentials.delete(key));
    final syntheticValue = '测试凭据' * 2048;
    await credentials.writeSecret(key, syntheticValue);
    expect(await credentials.readSecret(key), syntheticValue);
    await credentials.delete(key);
    expect(await credentials.readSecret(key), isNull);
  });

  testWidgets('portable Windows files are published without replacing a peer', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp(
      'manjian-windows-portable.',
    );
    addTearDown(() => root.delete(recursive: true));
    final folder = PortableFileFolder(root.path);
    const note = ['夜读.md'];
    final saved = Uint8List.fromList([1, 2, 3]);
    final incoming = Uint8List.fromList([4, 5, 6]);
    expect(await folder.write(note, saved, createOnly: true), isTrue);
    expect(await folder.write(note, incoming, createOnly: true), isFalse);
    expect(await folder.read(note, maxBytes: 3), saved);
    expect(await folder.replaceIfMatches(note, incoming, incoming), isFalse);
    expect(await folder.replaceIfMatches(note, saved, incoming), isTrue);
    expect(await folder.read(note, maxBytes: 3), incoming);
    expect(await folder.move(note, ['移动.md'], overwrite: false), isTrue);
    expect(await folder.read(note, maxBytes: 3), isNull);
  });

  testWidgets('Windows editorial reads the file digest and installed OCR', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('manjian-windows-ocr.');
    addTearDown(() => root.delete(recursive: true));
    final service = NativeEditorial();
    final caps = await service.capabilities();
    expect(caps.engine, 'windows-ocr');
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const Color(0xFFFFFFFF), ui.BlendMode.src);
    final language = caps.languages.firstOrNull;
    if (language == null) {
      debugPrint('No Windows CJK OCR language is installed on this host.');
    }
    final phrase = switch (language) {
      'ja-JP' => '日本語 漫画',
      'zh-Hant' => '你好 世界 漫畫',
      _ => '你好 世界 漫画',
    };
    final painter = TextPainter(
      text: TextSpan(
        text: phrase,
        style: const TextStyle(color: Color(0xFF000000), fontSize: 80),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, const Offset(128, 80));
    painter.dispose();
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(768, 300);
    addTearDown(image.dispose);
    final bytes = (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    final file = await File(p.join(root.path, '识别图片.png')).writeAsBytes(bytes);
    expect(
      await service.fileDigest(file.path),
      sha256.convert(bytes).toString(),
    );
    if (language == null) return;
    final result = await service.recognize(
      bytes: bytes,
      language: language,
      region: const [0.1, 0.1, 0.8, 0.8],
    );
    expect(result.engine, 'windows-ocr');
    final expected = language == 'ja-JP' ? '日本語' : '你好';
    expect(result.text.replaceAll(RegExp(r'\s+'), ''), contains(expected));
    expect(result.lines.first.box.first, greaterThanOrEqualTo(0.1));
  });
}

Future<File> _comic(String path) async {
  final archive = Archive();
  for (var index = 1; index <= 3; index++) {
    final page = im.Image(width: 80, height: 128)
      ..clear(im.ColorRgb8(index * 75, 88, 120));
    archive.addFile(ArchiveFile.bytes('00$index.png', im.encodePng(page)));
  }
  return File(path).writeAsBytes(ZipEncoder().encode(archive));
}

void _expectWindowsFont(WidgetTester tester, Finder text) {
  final richText = find.descendant(of: text, matching: find.byType(RichText));
  final style = tester.widget<RichText>(richText).text.style;
  expect(
    style?.fontFamily,
    'Segoe UI',
    reason: text.describeMatch(Plurality.one),
  );
  expect(
    style?.fontFamilyFallback?.first,
    'Microsoft YaHei UI',
    reason: text.describeMatch(Plurality.one),
  );
}

Future<void> _until(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(done(), isTrue);
}
