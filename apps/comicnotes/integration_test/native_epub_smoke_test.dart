import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/windows_platform_semantics.dart';

const _first = 'OPS/first.xhtml';
const _second = 'OPS/second.xhtml';
const _image = 'OPS/illustration.webp';
const _style = 'OPS/styles/排版.css';
const _font = 'OPS/fonts/正文字体.ttf';

Future<File> _writeBook(Directory workspace) async {
  final windows = Platform.isWindows;
  final paragraphs = List.generate(
    180,
    (index) =>
        '<p id="paragraph-$index">第$index段。<ruby>読<rt>よ</rt></ruby>む。'
        '${'日本語の文章を読みながら、この段落の位置を覚えます。' * 8}'
        '${windows ? ' III lili illi ili lili lili lili lili.' * 8 : ''}</p>',
  ).join();
  final members = <String, List<int>>{
    'mimetype': utf8.encode('application/epub+zip'),
    'META-INF/container.xml': utf8.encode('''
      <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="OPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles>
      </container>'''),
    'OPS/package.opf': utf8.encode('''
      <package version="3.0" unique-identifier="id" xmlns="http://www.idpf.org/2007/opf">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
          <dc:identifier id="id">pr93-synthetic</dc:identifier>
          <dc:title>検証用</dc:title><dc:language>ja</dc:language>
          <meta property="rendition:layout">reflowable</meta>
        </metadata>
        <manifest>
          <item id="first" href="first.xhtml" media-type="application/xhtml+xml"/>
          <item id="second" href="second.xhtml" media-type="application/xhtml+xml"/>
          <item id="image" href="illustration.webp" media-type="image/webp"/>
          ${windows ? '''
          <item id="style" href="styles/排版.css" media-type="text/css"/>
          <item id="font" href="fonts/正文字体.ttf" media-type="font/ttf"/>''' : ''}
        </manifest>
        <spine><itemref idref="first"/><itemref idref="second"/></spine>
      </package>'''),
    _first: utf8.encode('''
      <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="ja">
        <head><title>第一章</title>
          ${windows ? '<link rel="stylesheet" href="styles/排版.css"/>' : ''}
        </head><body>
          <h1>第一章</h1><img alt="検証用の画像" src="illustration.webp"/>
          $paragraphs
        </body>
      </html>'''),
    _second: utf8.encode('''
      <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="ja">
        <head><title>第二章</title></head><body><p id="note">第二章です。</p></body>
      </html>'''),
    _image: base64Decode(
      'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEAAUAmJaQAA3AA/v89WAAAAA==',
    ),
    if (windows) ...{
      _style: utf8.encode('''
        @font-face {
          font-family: "Manjian QA font";
          src: url("../fonts/正文字体.ttf") format("truetype");
        }
        body, h1 { font-family: "Manjian QA font", monospace; }
      '''),
      // Use a system font only in the isolated copy. No font is distributed
      // with Manjian or checked into the test fixtures.
      _font: await File(
        '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}/Fonts/cour.ttf',
      ).readAsBytes(),
    },
  };
  final archive = Archive();
  for (final member in members.entries) {
    archive.addFile(ArchiveFile(member.key, member.value.length, member.value));
  }
  return File(
    '${workspace.path}/book.epub',
  ).writeAsBytes(ZipEncoder().encode(archive));
}

void main() {
  stabilizeWindowsPlatformSemantics(
    IntegrationTestWidgetsFlutterBinding.ensureInitialized(),
  );
  testWidgets('native EPUB ZIP layout, reflow and CFI resume', (tester) async {
    final workspace = await Directory.systemTemp.createTemp(
      'manjian-epub-native.',
    );
    addTearDown(() => workspace.delete(recursive: true));
    final book = await _writeBook(workspace);
    final document = await EpubDocument.openSource(
      await LocalFileDataSource.open(book.path),
      id: const DocumentId('pr93-synthetic'),
    );
    addTearDown(document.close);
    expect(document, isA<EpubTextDocument>());
    final errors = <String>[];
    final reads = <String>{};
    final events = <Map<String, Object?>>[];
    final surfaceVisible = ValueNotifier(true);
    addTearDown(surfaceVisible.dispose);

    Future<NativeEpubController> open(
      Map<String, Object?> initialLocation,
    ) async {
      final controller = NativeEpubController();
      addTearDown(controller.dispose);
      var ready = false;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder(
            valueListenable: surfaceVisible,
            builder: (context, visible, _) => SizedBox.expand(
              child: NativeEpubView(
                key: ObjectKey(controller),
                controller: controller,
                packagePath: document.epubPublication!.packagePath,
                initialLocation: initialLocation,
                desktopVisible: visible,
                onReady: () => ready = true,
                onError: errors.add,
                onLocation: events.add,
                readResource: (path) async {
                  reads.add(path);
                  final entry = await document.readEpubResource(path);
                  return NativeEpubResource(
                    bytes: Uint8List.fromList(entry.bytes),
                    mimeType: entry.mediaType,
                  );
                },
              ),
            ),
          ),
        ),
      );
      final limit = Stopwatch()..start();
      while (!ready &&
          errors.isEmpty &&
          limit.elapsed < const Duration(seconds: 25)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
      expect(
        errors,
        isEmpty,
        reason: 'Native EPUB startup, resources read $reads',
      );
      expect(
        ready,
        isTrue,
        reason: 'Native EPUB ready event, resources read $reads',
      );
      return controller;
    }

    final controller = await open({'href': _first});
    final first = (await controller.location())!;
    expect(first['href'], _first);
    expect(first['cfi'], startsWith('epubcfi('));
    expect(first['pageCount'], greaterThan(1));
    expect(reads, containsAll(['OPS/package.opf', _first, _image]));
    await controller.next();
    final saved = (await controller.location())!;
    expect(saved['href'], _first);
    expect(saved['page'], greaterThan(first['page'] as num));
    await controller.updateSettings({'fontSize': 32, 'lineHeight': 2.1});
    final reflowed = (await controller.location())!;
    expect(reflowed['href'], _first);
    expect(reflowed['page'], greaterThan(first['page'] as num));
    expect(reflowed['pageCount'], greaterThan(first['pageCount'] as num));
    await controller.display('$_second#note');
    final second = (await controller.location())!;
    expect(second['href'], _second);
    expect(second['spineIndex'], 1);
    await controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());

    final resumed = await open(saved);
    final restored = (await resumed.location())!;
    await resumed.display(saved['cfi']! as String);
    final jumped = (await resumed.location())!;
    expect(restored['href'], _first);
    expect(
      restored['page'],
      saved['page'],
      reason: 'saved $saved, restored $restored, explicit jump $jumped',
    );
    expect(jumped['page'], saved['page']);
    if (Platform.isWindows) {
      // The source stylesheet and its font must cross the native archive
      // bridge and affect pagination. The narrow Flutter settings panel may
      // cover the viewport while these commands run.
      expect(reads, containsAll([_style, _font]));
      surfaceVisible.value = false;
      await tester.pump();
      await resumed.updateSettings({'fontFamily': 'publisher'});
      final publisher = (await resumed.location())!;
      expect(publisher['href'], _first);
      expect(publisher['pageCount'], isNot(restored['pageCount']));
      await resumed.display('$_second#note');
      expect((await resumed.location())!['href'], _second);
      surfaceVisible.value = true;
      await tester.pump();
      expect((await resumed.location())!['href'], _second);
    }
    expect(events, isNotEmpty);
    expect(errors, isEmpty);
    await resumed.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    debugPrint(
      'Native EPUB passed: ${first['pageCount']} initial pages, '
      '${reflowed['pageCount']} after reflow, resumed page ${restored['page']}.',
    );
  });
}
