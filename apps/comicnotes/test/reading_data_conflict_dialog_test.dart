import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/sync/epub_study_sync_data.dart';
import 'package:comicnotes/features/sync/reading_data_conflict_dialog.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  EpubStudySyncData device() {
    final data = EpubStudySyncData(
      epub: EpubReaderStateStore(),
      lightNovels: LightNovelStore(),
      catalog: SqliteLibraryCatalog(sqlite3.openInMemory()),
    );
    addTearDown(() {
      data.dispose();
      data.lightNovels.dispose();
      data.catalog.close();
    });
    return data;
  }

  EpubStudySyncData conflict() {
    final a = device(), b = device();
    a.lightNovels.install();
    final note = a.lightNovels.addNote(
      seriesId: const SeriesId('series'),
      publicationId: const PublicationId('publication'),
      anchor: LightNovelTextAnchor(
        documentId: const DocumentId('document'),
        fingerprint: 'epub-text-v1:${'a' * 64}',
        cfi: 'epubcfi(/6/2!/4/2/1:1)',
        href: 'first.xhtml',
        quote: '需要保留的原文',
        chapterTitle: '第一章',
      ),
      kind: LightNovelNoteKind.note,
      body: '最初笔记',
    );
    b.merge(EpubStudySyncData.decode(a.encode()));
    b.lightNovels.install();
    a.lightNovels.updateNote(note.id, body: '第一台设备的完整笔记');
    b.lightNovels.updateNote(note.id, body: '第二台设备的完整笔记');
    a.merge(EpubStudySyncData.decode(b.encode()));
    return a;
  }

  Future<void> show(WidgetTester tester, EpubStudySyncData data) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showReadingDataConflicts(context, data),
              child: const Text('检查冲突'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('检查冲突'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'shows full concurrent content and cancelling keeps every variant',
    (tester) async {
      final data = conflict();
      final before = data.encode();
      await show(tester, data);
      expect(find.text('文字笔记同步冲突'), findsOneWidget);
      expect(find.textContaining('第一台设备的完整笔记'), findsOneWidget);
      expect(find.textContaining('第二台设备的完整笔记'), findsOneWidget);
      await tester.tap(find.text('稍后处理'));
      await tester.pumpAndSettle();
      expect(data.encode(), before);
      expect(data.conflicts.single, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explicit version choice resolves conflict and preserves its text',
    (tester) async {
      final data = conflict();
      final expected = data.conflicts.first.first.value!['body'];
      await show(tester, data);
      await tester.tap(find.text('保留这个版本').first);
      await tester.pumpAndSettle();
      expect(data.conflicts, isEmpty);
      expect(data.lightNovels.notes().single.body, expected);
      expect(find.text('文字笔记同步冲突'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final bookmark in [false, true]) {
    testWidgets(
      'a third ${bookmark ? 'bookmark' : 'note'} candidate invalidates an open choice',
      (tester) async {
        final first = device(), second = device(), third = device();
        final fingerprint = 'epub-text-v1:${'a' * 64}';
        final String id;
        if (bookmark) {
          id = first.epub
              .addBookmark(
                'document',
                fingerprint,
                location: const EpubReaderLocation(
                  cfi: 'epubcfi(/6/2!/4/2:4)',
                  href: 'first.xhtml',
                  spineIndex: 0,
                ),
                title: '最初的书签',
              )
              .id;
        } else {
          first.lightNovels.install();
          id = first.lightNovels
              .addNote(
                seriesId: const SeriesId('series'),
                publicationId: const PublicationId('publication'),
                anchor: LightNovelTextAnchor(
                  documentId: const DocumentId('document'),
                  fingerprint: fingerprint,
                  cfi: 'epubcfi(/6/2!/4/2:4)',
                  href: 'first.xhtml',
                  quote: '共同原文',
                  chapterTitle: '第一章',
                ),
                kind: LightNovelNoteKind.note,
                body: '最初的笔记',
              )
              .id;
        }
        final ancestor = EpubStudySyncData.decode(first.encode());
        second.merge(ancestor);
        third.merge(ancestor);
        void edit(EpubStudySyncData peer, String text) {
          if (bookmark) {
            peer.epub.renameBookmark('document', fingerprint, id, text);
          } else {
            peer.lightNovels.install();
            peer.lightNovels.updateNote(id, body: text);
          }
        }

        edit(first, '设备甲的完整内容');
        edit(second, '设备乙的完整内容');
        first.merge(EpubStudySyncData.decode(second.encode()));
        final opened = first.conflicts.single;
        final selected = opened.first;
        await show(tester, first);
        edit(third, '对话框打开后才收到的第三个候选');
        first.merge(EpubStudySyncData.decode(third.encode()));
        expect(first.conflicts.single, hasLength(3));
        expect(
          first.conflicts.single.any((row) => row.key == selected.key),
          isTrue,
        );
        final beforeChoice = first.encode();
        final choice = find.byKey(ValueKey('reading-conflict-${selected.key}'));
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(find.text('未保存选择'), findsOneWidget);
        expect(find.textContaining('候选已在别处更新'), findsOneWidget);
        expect(first.encode(), beforeChoice);
        expect(first.conflicts.single, hasLength(3));
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('检查冲突'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('保留这个版本').first);
        await tester.pumpAndSettle();
        expect(first.conflicts, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
