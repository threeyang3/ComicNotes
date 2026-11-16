import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

// Send Manga LAN Fixture.cbz from the Mac when the iPad reports the URL.
// Its PNG pages are red and blue, both portrait, at widths 80 and 81.
// MANJIAN_LAN_INCLUDE_PDF also expects Manga LAN Fixture.pdf with a red
// portrait page and a blue landscape page.
const _includePdf = bool.fromEnvironment('MANJIAN_LAN_INCLUDE_PDF');
const _holdResult = bool.fromEnvironment('MANJIAN_LAN_HOLD_RESULT');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final format in [
    DocumentFormat.cbz,
    if (_includePdf) DocumentFormat.pdf,
  ]) {
    _testTransfer(format);
  }
}

void _testTransfer(DocumentFormat format) {
  final fixtureName = 'Manga LAN Fixture.${format.name}';
  testWidgets(
    'Read a ${format.name} received from a computer on the iPad LAN',
    (tester) async {
      expect(Platform.isIOS, isTrue);
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-lan-smoke-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final catalog = MemoryLibraryCatalog();
      final checkpoint = File(p.join(workspace.path, 'lan-acceptance.json'));
      Future<void> report(String status, {Uri? url, Object? error}) async {
        final pending = File('${checkpoint.path}.pending');
        await pending.writeAsString(
          jsonEncode({
            'format': format.name,
            'status': status,
            if (url != null) 'url': url.toString(),
            if (error != null) 'error': error.toString(),
          }),
          flush: true,
        );
        await pending.rename(checkpoint.path);
      }

      Object? failure;
      try {
        await tester.pumpWidget(
          ComicNotesApp(
            catalog: catalog,
            documentsDirectory: p.join(workspace.path, 'documents'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('library-import-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('从电脑接收…'));

        final address = find.byWidgetPredicate(
          (widget) =>
              widget is SelectableText &&
              (widget.data?.startsWith('http://') ?? false),
        );
        await _waitFor(tester, '接收网址', () => address.evaluate().isNotEmpty);
        final url = Uri.parse(tester.widget<SelectableText>(address).data!);
        expect(InternetAddress(url.host).isLoopback, isFalse);
        await report('ready', url: url);
        debugPrint('MANJIAN_LAN_ACCEPTANCE_FORMAT=${format.name}');
        debugPrint('MANJIAN_LAN_ACCEPTANCE_URL=$url');

        final received = find.text(fixtureName);
        await _waitFor(
          tester,
          'Mac 发送文件',
          () => received.evaluate().isNotEmpty,
          timeout: const Duration(minutes: 3),
        );
        expect(find.text('已接收 1 个文件'), findsOneWidget);
        expect(catalog.entries, isEmpty);
        await report('received');
        debugPrint('MANJIAN_LAN_ACCEPTANCE_RECEIVED=$fixtureName');
        await tester.tap(find.text('检查并导入'));
        final import = find.text('导入所选 1 本');
        await _waitFor(tester, '导入确认', () => import.evaluate().isNotEmpty);
        expect(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.textContaining(fixtureName),
          ),
          findsWidgets,
        );
        await tester.tap(import);
        await _waitFor(
          tester,
          '入库结果',
          () => find.textContaining('已导入 1 本').evaluate().isNotEmpty,
        );

        final entry = catalog.entries.single;
        expect(entry.document.format, format);
        expect(entry.document.pageCount, 2);
        expect(entry.replica?.kind, DocumentReplicaKind.managedLocal);
        final managed = File(entry.replica!.locator.value);
        expect(p.isWithin(workspace.path, managed.path), isTrue);
        expect(await managed.length(), greaterThan(0));
        await report('imported');
        debugPrint('MANJIAN_LAN_ACCEPTANCE_IMPORTED=1');
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();

        final navigation = find.byTooltip('打开导航').hitTestable();
        if (navigation.evaluate().isNotEmpty) {
          await tester.tap(navigation);
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.widgetWithText(CNSidebarItem, '全部').hitTestable(),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CNPosterCard, entry.series.title));
        await tester.pumpAndSettle();
        final volume = find.widgetWithText(
          ListTile,
          volumeDisplayName(entry, includeVolumeTitle: true),
        );
        await tester.ensureVisible(volume);
        final openVolume = tester.widget<ListTile>(volume).onTap;
        expect(openVolume, isNotNull);
        openVolume!();
        final reader = find.byType(ComicReaderScreen);
        await _waitFor(tester, '打开卷册阅读器', () => reader.evaluate().isNotEmpty);
        await report('reading');
        final document = tester.widget<ComicReaderScreen>(reader).document;
        expect(document.id, entry.document.id);

        Finder pageImage(int index) => find.descendant(
          of: reader,
          matching: find.byWidgetPredicate((widget) {
            if (widget is! RawImage || widget.image == null) return false;
            final image = widget.image!;
            if (format == DocumentFormat.cbz) {
              return image.width == 80 + index;
            }
            return index == 0
                ? image.height > image.width
                : image.width > image.height;
          }),
        );
        bool showsPageNumber(int index) => find
            .descendant(of: reader, matching: find.text('${index + 1} / 2'))
            .evaluate()
            .isNotEmpty;
        bool showsPage(int index) {
          if (!showsPageNumber(index)) return false;
          final area = tester.getRect(
            find.byKey(const ValueKey('reader-trackpad')),
          );
          return pageImage(index).evaluate().any((element) {
            final box = element.renderObject;
            return box is RenderBox &&
                box.hasSize &&
                !box.size.isEmpty &&
                area.contains(box.localToGlobal(box.size.center(Offset.zero)));
          });
        }

        await _waitFor(tester, '显示第一页图像', () => showsPage(0));
        final first = img.decodePng(await document.readPage(0))!;
        expect(first.height, greaterThan(first.width));
        final red = first.getPixel(first.width ~/ 2, first.height ~/ 2);
        expect(red.r, greaterThan(200));
        expect(red.b, lessThan(50));
        await report('page-one');
        final next = find.descendant(
          of: reader,
          matching: find.byWidgetPredicate(
            (widget) => widget is IconButton && widget.tooltip == '下一页',
          ),
        );
        final turnPage = tester.widget<IconButton>(next).onPressed;
        expect(turnPage, isNotNull);
        turnPage!();
        await _waitFor(tester, '切换到第二页', () => showsPageNumber(1));
        await report('page-two-number');
        await _waitFor(tester, '显示第二页图像', () => showsPage(1));
        final second = img.decodePng(await document.readPage(1))!;
        if (format == DocumentFormat.pdf) {
          expect(second.width, greaterThan(second.height));
        }
        final blue = second.getPixel(second.width ~/ 2, second.height ~/ 2);
        expect(blue.b, greaterThan(200));
        expect(blue.r, lessThan(50));
        expect(tester.takeException(), isNull);
      } catch (error) {
        failure = error;
        debugPrint('MANJIAN_LAN_ACCEPTANCE_FAILED=$error');
        rethrow;
      } finally {
        try {
          final navigators = find.byType(Navigator);
          if (navigators.evaluate().isNotEmpty) {
            final navigator = tester.state<NavigatorState>(navigators.first);
            while (navigator.canPop()) {
              navigator.pop();
              await tester.pumpAndSettle();
            }
          }
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: Text(failure == null ? '漫笺验收已完成' : '漫笺验收已停止'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        } catch (error) {
          failure ??= error;
          rethrow;
        } finally {
          await report(failure == null ? 'passed' : 'failed', error: failure);
          if (_holdResult) {
            await Future<void>.delayed(const Duration(seconds: 25));
          }
        }
      }
      debugPrint('MANJIAN_LAN_ACCEPTANCE_PASSED=2 pages rendered');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _waitFor(
  WidgetTester tester,
  String step,
  bool Function() ready, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(ready(), isTrue, reason: '局域网传书验收超时：$step');
}
