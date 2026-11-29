import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/workspace_app.dart';
import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/library/library_sidebar.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/library/standalone_comic_detail.dart';
import 'package:comicnotes/features/sync/portable_file_folder.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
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
import 'support/windows_platform_semantics.dart';

void main() {
  stabilizeWindowsPlatformSemantics(
    IntegrationTestWidgetsFlutterBinding.ensureInitialized(),
  );

  testWidgets('Windows opens a Unicode CBZ through the desktop file inbox', (
    tester,
  ) async {
    final (:root, :library, :dependencies, close: closeWorkspace) =
        await _isolatedWorkspace(tester);
    dependencies.readerPreferences.setDefaults(
      const ReaderPreferences(doublePage: false),
    );
    final files = await Directory(p.join(root.path, '原文件')).create();
    final comic = await _comic(p.join(files.path, '月光花园 第01卷.cbz'));

    await tester.pumpWidget(buildComicNotesWorkspace(dependencies));
    await tester.pumpAndSettle();
    final toolbar = find.byKey(const ValueKey('library-window-toolbar'));
    final dragRegion = find.descendant(
      of: toolbar,
      matching: find.byKey(const ValueKey('library-window-drag-region')),
    );
    await _until(tester, () => dragRegion.evaluate().isNotEmpty);
    expect(toolbar, findsOneWidget);
    expect(dragRegion, findsOneWidget);
    final globalControls = find.descendant(
      of: toolbar,
      matching: find.byKey(const ValueKey('library-global-titlebar-controls')),
    );
    expect(
      find.descendant(of: globalControls, matching: find.byType(IconButton)),
      findsNWidgets(3),
    );
    for (final destination in ['媒体库', '题材标签', '阅读统计', '网盘来源']) {
      expect(libraryDestination(destination), findsNothing);
      expect(librarySidebarItem(destination), findsOneWidget);
    }
    expect(
      find.byKey(const ValueKey('library-native-window-controls-space')),
      findsNothing,
    );

    final reader = find.byType(ComicReaderScreen);
    Future<void> openFromDesktop(String mode) async {
      final launched = await Process.start(Platform.resolvedExecutable, [
        comic.path,
      ]);
      var exited = false;
      final exitCode = launched.exitCode.then((value) {
        exited = true;
        return value;
      });
      addTearDown(() async {
        if (!exited) launched.kill();
        await exitCode;
      });
      final option = find.descendant(
        of: find.byKey(const ValueKey('local-open-mode')),
        matching: find.text(mode),
      );
      await _until(
        tester,
        () => exited && option.hitTestable().evaluate().isNotEmpty,
      );
      expect(await exitCode, 0);
      await tester.tap(option);
      await _until(tester, () => reader.evaluate().isNotEmpty);
    }

    Future<void> leaveReader() async {
      final back = find.byTooltip('Back').hitTestable();
      await _until(tester, () => back.evaluate().isNotEmpty);
      await tester.tap(back);
      await _until(tester, () => reader.evaluate().isEmpty);
      await tester.pumpAndSettle();
    }

    await openFromDesktop('仅打开阅读');
    await leaveReader();
    expect(dependencies.catalog.browseEntries, isEmpty);
    expect(dependencies.readerPreferences.lastReadDocumentId, isNull);

    await openFromDesktop('加入书库并阅读');
    final book = dependencies.catalog.browseEntries.single;
    expect(book.document.pageCount, 3);
    expect(book.originLocations, contains(comic.path));
    expect(book.replica?.location, isNot(comic.path));
    expect(await comic.exists(), isTrue);
    expect(find.byTooltip('导出或复制图片'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-cancel-opening')), findsNothing);
    int? savedPage() => dependencies.catalog
        .browseDocument(book.document.id)
        ?.progress
        ?.pageIndex;
    await _until(tester, () => savedPage() == 0);
    final readerFocus = tester
        .widget<Focus>(
          find.descendant(
            of: reader,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Focus &&
                  widget.focusNode?.debugLabel == 'comic-reader',
            ),
          ),
        )
        .focusNode!;
    await tester.pump();
    if (!readerFocus.hasPrimaryFocus) {
      // The background runner can keep Flutter focus on the library shell.
      readerFocus.requestFocus();
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus, same(readerFocus));
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    expect(
      handled,
      isTrue,
      reason: 'Reader focus: ${FocusManager.instance.primaryFocus?.debugLabel}',
    );
    await _until(tester, () => savedPage() == 1);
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

    final picture = find.byTooltip('画面');
    final picturePanel = find.byKey(const ValueKey('reader-picture-panel'));
    final enhancement = find.byKey(const ValueKey('reader-line-enhancement'));
    Set<ReaderLineEnhancement> selectedEnhancement() => tester
        .widget<CNSegmentedButton<ReaderLineEnhancement>>(enhancement)
        .selected;
    Future<void> openPicturePanel() async {
      await tester.pumpAndSettle();
      await tester.tap(picture);
      await tester.pumpAndSettle();
      expect(picturePanel, findsOneWidget);
      await tester.ensureVisible(enhancement);
      await tester.pumpAndSettle();
    }

    Future<void> closePicturePanel() async {
      await tester.tap(
        find.descendant(of: picturePanel, matching: find.text('完成')),
      );
      await tester.pumpAndSettle();
      expect(picturePanel, findsNothing);
    }

    await openPicturePanel();
    expect(selectedEnhancement(), {ReaderLineEnhancement.off});
    await tester.tap(
      find.descendant(
        of: enhancement,
        matching: find.text(ReaderLineEnhancement.strong.label),
      ),
    );
    await tester.pumpAndSettle();
    expect(selectedEnhancement(), {ReaderLineEnhancement.strong});
    await closePicturePanel();

    await leaveReader();
    await tapLibraryDestination(tester, '主页');
    await tester.pumpAndSettle();
    final resume = find.byKey(
      ValueKey('home-reading-open:${book.series.id.value}'),
    );
    final resumeShelf = find.byKey(const ValueKey('home-shelf-reading'));
    expect(find.descendant(of: resumeShelf, matching: resume), findsOneWidget);
    final activity = find.byKey(const ValueKey('home-activity-summary'));
    expect(
      find.descendant(of: activity, matching: find.text(noteTitle)),
      findsOneWidget,
    );
    await tester.tap(resume.hitTestable());
    await _until(tester, () => reader.evaluate().isNotEmpty);
    expect(tester.widget<ComicReaderScreen>(reader).initialPage, 1);
    await openPicturePanel();
    expect(selectedEnhancement(), {ReaderLineEnhancement.strong});
    await closePicturePanel();
    await leaveReader();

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
          workspace: true,
        );
      }
      await tapLibraryDestination(tester, section);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-window-title')), findsNothing);
      final title = find.byKey(
        ValueKey(
          section == '笔记' ? 'notes-workspace-title' : 'library-page-title',
        ),
      );
      expect(tester.widget<Text>(title).data, heading);
      _expectWindowsFont(tester, title, workspace: section != '笔记');
      if (heading == '文件') {
        _expectWindowsFont(tester, find.text(section));
      }
      if (section == '笔记') {
        final header = find.byKey(const ValueKey('notes-workspace-header'));
        final titleRect = tester.getRect(title);
        final count = tester.getRect(
          find.byKey(const ValueKey('notes-workspace-count')),
        );
        final search = tester.getRect(
          find.byKey(const ValueKey('note-search')),
        );
        final savedViews = tester.getRect(find.byTooltip('已保存视图'));
        final actions = tester.getRect(
          find.byKey(const ValueKey('notes-workspace-actions')),
        );
        expect(find.text(heading), findsOneWidget);
        expect(titleRect.left, greaterThan(tester.getRect(sidebar).right));
        expect(
          titleRect.top,
          greaterThanOrEqualTo(tester.getRect(toolbar).bottom),
        );
        expect(find.descendant(of: header, matching: title), findsOneWidget);
        for (final item in [titleRect, count, savedViews, actions]) {
          expect(item.center.dy, closeTo(search.center.dy, 1));
        }
        expect(count.left, greaterThan(titleRect.right));
        expect(search.left, greaterThan(count.right));
        expect(savedViews.left, greaterThan(search.right));
        expect(actions.left, greaterThan(savedViews.right));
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

  testWidgets(
    'Windows opens a compact detail only for the standalone local CBZ without metadata',
    (tester) async {
      final (:root, :dependencies, :close, library: _) =
          await _isolatedWorkspace(tester);
      final importer = LocalComicImporter(
        catalog: dependencies.catalog,
        directory: dependencies.documentsDirectory,
      );
      final group = await Directory(p.join(root.path, '夜读航线')).create();
      Future<LibraryEntry> importFixture(
        String path,
        int colorOffset, {
        String? comicInfo,
      }) async {
        final file = await _comic(
          path,
          colorOffset: colorOffset,
          comicInfo: comicInfo,
        );
        return (await importer.importFile(file.path)).entry;
      }

      final plain = await importFixture(p.join(root.path, 'scan_0042.cbz'), 0);
      final embedded = await importFixture(
        p.join(root.path, 'scan_0043.cbz'),
        10,
        comicInfo: '<ComicInfo><Imprint>仅存在于文件内</Imprint></ComicInfo>',
      );
      final numbered = await importFixture(
        p.join(root.path, '月光旅程 第01卷.cbz'),
        20,
      );
      final multi = await importFixture(p.join(group.path, '夜读航线 原稿.cbz'), 30);
      final sibling = await importFixture(
        p.join(group.path, '夜读航线 校样.cbz'),
        40,
      );
      final legacy = await importFixture(
        p.join(root.path, 'scan_0044.cbz'),
        50,
      );
      expect(legacy.publication.number, isNull);
      expect(legacy.document.fingerprint, isNotEmpty);
      dependencies.database.execute(
        'UPDATE documents SET fingerprint = NULL WHERE id = ?',
        [legacy.document.id.value],
      );
      expect(
        dependencies.catalog
            .browseDocument(legacy.document.id)!
            .document
            .fingerprint,
        isNull,
      );
      expect(plain.publication.number, isNull);
      expect(embedded.publication.number, isNull);
      expect(embedded.series.author, isNull);
      expect(embedded.series.description, isNull);
      expect(numbered.publication.number, 1);
      expect(multi.publication.number, isNull);
      expect(sibling.publication.number, isNull);
      expect(sibling.series.id, multi.series.id);
      final metadataCopy = await dependencies.openDocument.execute(
        embedded.document.id,
      );
      try {
        expect(metadataCopy.embeddedComicInfo?.imprint, '仅存在于文件内');
      } finally {
        await metadataCopy.close();
      }

      await tester.pumpWidget(buildComicNotesWorkspace(dependencies));
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '漫画');
      await tester.pumpAndSettle();

      final compact = find.byKey(const ValueKey('standalone-comic-detail'));
      final back = find.byTooltip('Back').hitTestable();
      final detailTitlebar = find.byKey(
        const ValueKey('series-window-titlebar'),
      );
      final detailControls = find.descendant(
        of: detailTitlebar,
        matching: find.byKey(const ValueKey('series-window-controls')),
      );
      final detailDrag = find.descendant(
        of: detailTitlebar,
        matching: find.byKey(const ValueKey('series-window-drag-region')),
      );
      final captionSpace = find.descendant(
        of: detailTitlebar,
        matching: find.byKey(const ValueKey('series-window-caption-space')),
      );
      final libraryTitlebar = find.byKey(
        const ValueKey('library-window-toolbar'),
      );
      final libraryDrag = find.descendant(
        of: libraryTitlebar,
        matching: find.byKey(const ValueKey('library-window-drag-region')),
      );
      Finder detailAction(String tooltip) => find.descendant(
        of: detailControls,
        matching: find.byTooltip(tooltip),
      );
      Future<void> expectDetailChrome(List<String> tooltips) async {
        await _until(tester, () => detailDrag.evaluate().isNotEmpty);
        final titlebar = tester.getRect(detailTitlebar);
        final controls = tester.getRect(detailControls);
        final drag = tester.getRect(detailDrag);
        final caption = tester.getRect(captionSpace);
        expect(controls.left - titlebar.left, inInclusiveRange(0, 32));
        expect(controls.right, lessThanOrEqualTo(drag.left));
        expect(drag.width, greaterThan(0));
        expect(drag.right, closeTo(caption.left, 1));
        expect(caption.width, greaterThan(0));
        expect(caption.right, closeTo(titlebar.right, 1));
        var previousX = titlebar.left;
        for (final tooltip in ['Back', ...tooltips]) {
          final action = detailAction(tooltip).hitTestable();
          expect(action, findsOneWidget);
          final center = tester.getCenter(action);
          expect(center.dx, greaterThan(previousX));
          expect(center.dy, closeTo(controls.center.dy, 1));
          previousX = center.dx;
        }
      }

      Future<void> expectLibraryChrome() async {
        await _until(tester, () => libraryDrag.evaluate().isNotEmpty);
        expect(tester.getSize(libraryDrag).width, greaterThan(0));
        expect(detailTitlebar, findsNothing);
      }

      Finder poster(LibraryEntry entry) =>
          find.byKey(ValueKey('media-poster-${entry.series.id.value}'));
      Finder compactText(String text) =>
          find.descendant(of: compact, matching: find.text(text));
      Future<void> openDetail(LibraryEntry entry) async {
        await tester.ensureVisible(poster(entry));
        await tester.pumpAndSettle();
        await tester.tap(poster(entry).hitTestable());
        await tester.pumpAndSettle();
      }

      for (final entry in [embedded, numbered, multi, legacy]) {
        await openDetail(entry);
        if (entry == embedded) {
          final classification = find.descendant(
            of: find.byType(StandaloneComicDetail),
            matching: find.byType(FutureBuilder<ComicInfo?>),
          );
          final metadata = await tester
              .widget<FutureBuilder<ComicInfo?>>(classification)
              .future!
              .timeout(const Duration(seconds: 15));
          expect(metadata?.imprint, '仅存在于文件内');
          await tester.pumpAndSettle();
        }
        final original = seriesDetailTitle(entry.series.title);
        await _until(tester, () => original.evaluate().isNotEmpty);
        expect(compact, findsNothing, reason: entry.series.title);
        await expectDetailChrome(['作品资料', '复制链接']);
        expect(tester.takeException(), isNull, reason: entry.series.title);
        await tester.tap(back);
        await tester.pumpAndSettle();
        await expectLibraryChrome();
      }

      await openDetail(plain);
      await _until(tester, () => compact.evaluate().isNotEmpty);
      expect(compactText('scan_0042'), findsOneWidget);
      expect(find.text('scan_0042'), findsOneWidget);
      expect(compactText('本机文件'), findsOneWidget);
      expect(compactText('CBZ · 3 页'), findsOneWidget);
      await expectDetailChrome(['更多操作']);
      final compactDragBounds = tester.getRect(detailDrag);
      final compactCaptionBounds = tester.getRect(captionSpace);
      await tester.tap(detailAction('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('查看完整作品详情'), findsOneWidget);
      expect(tester.getRect(detailDrag), compactDragBounds);
      expect(tester.getRect(captionSpace), compactCaptionBounds);
      await tester.tapAt(tester.getBottomRight(compact) - const Offset(12, 12));
      await tester.pumpAndSettle();
      expect(find.text('查看完整作品详情'), findsNothing);
      await tester.tap(compactText('文件详情').hitTestable());
      await tester.pumpAndSettle();
      final inspector = find.byType(CNDialog);
      expect(inspector, findsOneWidget);
      expect(
        find.descendant(of: inspector, matching: find.text('scan_0042.cbz')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: inspector, matching: find.text('完成')),
      );
      await tester.pumpAndSettle();
      await tester.tap(compactText('开始阅读').hitTestable());
      final reader = find.byType(ComicReaderScreen);
      await _until(tester, () => reader.evaluate().isNotEmpty);
      expect(
        tester.widget<ComicReaderScreen>(reader).document.id,
        plain.document.id,
      );
      expect(detailTitlebar, findsNothing);
      await tester.tap(back);
      await _until(tester, () => reader.evaluate().isEmpty);
      await tester.pumpAndSettle();
      await expectLibraryChrome();
      expect(tester.takeException(), isNull);
      await close();
    },
  );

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

Future<
  ({
    Directory root,
    Directory library,
    AppDependencies dependencies,
    Future<void> Function() close,
  })
>
_isolatedWorkspace(WidgetTester tester) async {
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
  Future<void> close() async {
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
    dependencies.privacy.dispose();
    dependencies.appPreferences.dispose();
    dependencies.readerPreferences.dispose();
    (dependencies.catalog as SqliteLibraryCatalog).close();
  }

  addTearDown(close);
  return (
    root: root,
    library: library,
    dependencies: dependencies,
    close: close,
  );
}

Future<File> _comic(
  String path, {
  int colorOffset = 0,
  String? comicInfo,
}) async {
  final archive = Archive();
  for (var index = 1; index <= 3; index++) {
    final page = im.Image(width: 80, height: 128)
      ..clear(im.ColorRgb8(index * 75, 88 + colorOffset, 120));
    archive.addFile(ArchiveFile.bytes('00$index.png', im.encodePng(page)));
  }
  if (comicInfo != null) {
    archive.addFile(ArchiveFile.bytes('ComicInfo.xml', utf8.encode(comicInfo)));
  }
  return File(path).writeAsBytes(ZipEncoder().encode(archive));
}

void _expectWindowsFont(
  WidgetTester tester,
  Finder text, {
  bool workspace = false,
}) {
  final richText = find.descendant(of: text, matching: find.byType(RichText));
  final style = tester.widget<RichText>(richText).text.style;
  expect(
    style?.fontFamily,
    workspace ? 'Microsoft YaHei UI' : 'Segoe UI',
    reason: text.describeMatch(Plurality.one),
  );
  expect(
    style?.fontFamilyFallback?.first,
    workspace ? 'Microsoft YaHei' : 'Microsoft YaHei UI',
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
