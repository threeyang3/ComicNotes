// Two explicit runs: create drives real UI; restart uses a fresh process and DB.
// Never points at the daily library and never adds fixtures to automatic CI.
import 'dart:convert';
import 'dart:io';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('MANJIAN_LIBRARY_PHASE');
  testWidgets(
    'three real formats retain UI notes across process restart',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final support = await getApplicationSupportDirectory();
      final root = Directory('${support.path}/format-library-smoke');
      await root.create(recursive: true);
      final database = sqlite3.open('${root.path}/library.sqlite');
      final catalog = SqliteLibraryCatalog(database);
      final annotations = SqliteAnnotationStore(database);
      addTearDown(database.dispose);
      final identityFile = File('${root.path}/identity.json');
      List<Object?> identity() => [
        for (final table in [
          'series',
          'publications',
          'documents',
          'document_pages',
          'reading_progress',
          'annotations',
        ])
          [
            for (final row in database.select(
              'SELECT * FROM $table ORDER BY rowid',
            ))
              Map<String, Object?>.from(row),
          ],
      ];
      String? selected;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          annotationStore: annotations,
          documentsDirectory: '${root.path}/documents',
          selectCbzPath: () async => selected,
        ),
      );
      await tester.pump();
      final names = ['kaoru-141', 'kaoru-150-152', 'kaoru-vol01'];
      final extensions = ['pdf', 'epub', 'mobi'];
      if (phase == 'create') {
        expect(
          catalog.entries,
          isEmpty,
          reason: 'Use a fresh isolated fixture library',
        );
        for (var i = 0; i < names.length; i++) {
          final name = names[i];
          selected = '${support.path}/format-samples/$name.${extensions[i]}';
          await tester.tap(find.byTooltip('导入漫画'));
          await _until(
            tester,
            () => catalog.entries.length == i + 1,
            'import $name',
          );
          await tester.tap(find.text(name).first);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, name));
          await _until(
            tester,
            () => find.byType(ComicReaderScreen).evaluate().isNotEmpty,
            'open $name',
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('下一页'));
          await _until(
            tester,
            () =>
                catalog.entries
                    .firstWhere((e) => e.document.title == name)
                    .progress
                    ?.pageIndex ==
                1,
            'progress $name',
          );
          await _until(
            tester,
            () => find
                .byType(AnnotationCanvas)
                .hitTestable()
                .evaluate()
                .isNotEmpty,
            'canvas $name',
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('选择区域添加批注'));
          await tester.pump();
          final rect = tester.getRect(
            find.byType(AnnotationCanvas).hitTestable().first,
          );
          final gesture = await tester.startGesture(
            rect.topLeft + Offset(rect.width * .2, rect.height * .2),
          );
          await gesture.moveBy(Offset(rect.width * .15, rect.height * .15));
          await tester.pump();
          await gesture.moveBy(Offset(rect.width * .15, rect.height * .15));
          await gesture.up();
          await _until(
            tester,
            () => find.text('添加笔记').evaluate().isNotEmpty,
            'note dialog $name',
          );
          await tester.enterText(find.byType(TextField), '真实格式区域笔记 $name');
          await tester.tap(find.text('保存笔记'));
          final entry = catalog.entries.firstWhere(
            (e) => e.document.title == name,
          );
          await _until(
            tester,
            () => annotations.forDocument(entry.document.id.value).length == 1,
            'save note $name',
          );
          final note = annotations.forDocument(entry.document.id.value).single;
          expect(note.pageIndex, 1);
          expect(note.pageId, entry.document.pages[1].id);
          expect(note.region, isNotNull);
          await tester.pumpAndSettle();
          await tester.pageBack();
          await tester.pumpAndSettle();
          debugPrint('LIBRARY_CREATE $name note=true progress=1');
        }
        await identityFile.writeAsString(
          jsonEncode({'pid': pid, 'rows': identity()}),
        );
      } else if (phase == 'restart') {
        final previous =
            jsonDecode(await identityFile.readAsString())
                as Map<String, dynamic>;
        expect(
          previous['pid'],
          isNot(pid),
          reason: 'Must be a separate app process',
        );
        expect(identity(), previous['rows']);
        for (final name in names) {
          await tester.tap(find.text(name).first);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, name));
          await _until(
            tester,
            () => find.byType(ComicReaderScreen).evaluate().isNotEmpty,
            'reopen $name',
          );
          await tester.pumpAndSettle();
          final reader = tester.widget<ComicReaderScreen>(
            find.byType(ComicReaderScreen),
          );
          expect(reader.initialPage, 1);
          expect(reader.annotations.single.body, '真实格式区域笔记 $name');
          expect(
            reader.annotations.single.pageId,
            reader.document.pageAt(1).id,
          );
          await _until(
            tester,
            () => find
                .byType(AnnotationCanvas)
                .hitTestable()
                .evaluate()
                .isNotEmpty,
            'restored region $name',
          );
          final canvas = tester.widget<AnnotationCanvas>(
            find.byType(AnnotationCanvas).hitTestable().first,
          );
          expect(
            canvas.regions.single.toJson(),
            reader.annotations.single.region!.toJson(),
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
          debugPrint('LIBRARY_RESTART $name note=true progress=1');
        }
        expect(
          identity(),
          previous['rows'],
          reason: 'Reopening must not mutate saved identities or notes',
        );
      } else {
        fail('Unknown phase');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    skip: phase.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _until(
  WidgetTester tester,
  bool Function() ready,
  String step,
) async {
  for (var i = 0; i < 200; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (ready()) return;
  }
  fail('Timed out: $step');
}
