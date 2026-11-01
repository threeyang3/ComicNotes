import 'dart:io';
import 'dart:ui' as ui;
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes/features/accounts/account_sheet.dart';
import 'package:comicnotes/features/backup/backup_sheet.dart';
import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'account_ui_test.dart' show UiModel;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const capture = bool.fromEnvironment('UI_CAPTURE');
  setUpAll(() async {
    if (capture && File('/System/Library/Fonts/SFNS.ttf').existsSync()) {
      final loader = FontLoader('.AppleSystemUIFont');
      loader.addFont(
        Future.value(
          ByteData.sublistView(
            File('/System/Library/Fonts/STHeiti Medium.ttc').readAsBytesSync(),
          ),
        ),
      );
      await loader.load();
      final icons = FontLoader('MaterialIcons');
      icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });
  for (final dark in [false, true]) {
    for (final compact in [false, true]) {
      for (final name in ['note', 'account', 'backup', 'form']) {
        final label =
            '$name${dark ? '-dark' : '-light'}${compact ? '-compact' : ''}';
        testWidgets('$label has reachable actions', (tester) async {
          tester.view.physicalSize = compact
              ? const Size(480, 420)
              : const Size(900, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final key = GlobalKey();
          final model = UiModel()..authorization = null;
          addTearDown(model.dispose);
          final note = Annotation(
            id: 'note',
            documentId: 'document',
            pageId: 'page',
            kind: AnnotationKind.region,
            body: '这一格的留白，让停顿有了重量。',
            tags: ['分镜', '留白'],
            region: NormalizedRect(.1, .1, .8, .8),
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          );
          final sheet = switch (name) {
            'note' => NoteEditor(note: note),
            'account' => AccountSheet(model: model),
            'backup' => BackupSheet(
              backup: LibraryBackup('/synthetic-ui-review'),
              isDownloading: () => false,
            ),
            _ => CNDialog(
              title: const Text('编辑系列'),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 8; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: TextField(
                          decoration: InputDecoration(
                            labelText: '系列信息 ${i + 1}',
                            errorText: i == 0 ? '请输入系列名称' : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () {}, child: const Text('取消')),
                FilledButton(onPressed: () {}, child: const Text('保存')),
              ],
            ),
          };
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: dark ? CNTheme.dark() : CNTheme.light(),
                home: Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: FilledButton(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => sheet,
                        ),
                        child: const Text('Open'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final action = find.text(
            name == 'account' || name == 'backup' ? '关闭' : '保存',
          );
          expect(action.hitTestable(), findsOneWidget);
          if (capture && !compact) {
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final root = Directory('/tmp/manjian-ui-review')
                ..createSync(recursive: true);
              File(
                '${root.path}/$label.png',
              ).writeAsBytesSync(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
