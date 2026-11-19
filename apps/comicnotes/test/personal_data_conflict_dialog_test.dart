import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/sync/icloud_drive_sync.dart';
import 'package:comicnotes/features/sync/icloud_drive_sync_panel.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/nutstore_sync.dart';
import 'package:comicnotes/features/sync/nutstore_sync_panel.dart';
import 'package:comicnotes/features/sync/personal_data_conflict_dialog.dart';
import 'package:comicnotes/features/sync/personal_data_sync_data.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _time = DateTime.utc(2026, 11, 19, 12);
final _target = ReviewTarget.series(const SeriesId('original-series'));

class _Peer {
  _Peer({int untracked = 0}) {
    journal = SqlitePersonalDataStore(db, now: () => _time);
    reviews = PersonalReviewStore(db, personalData: journal, now: () => _time);
    vocabulary = SqliteVocabularyStore(db, personalData: journal);
    SqliteTranslationStore(db, personalData: journal);
    data = PersonalDataSyncData(journal, untrackedCorrections: () => untracked);
  }
  final db = sqlite3.openInMemory();
  late final SqlitePersonalDataStore journal;
  late final PersonalReviewStore reviews;
  late final SqliteVocabularyStore vocabulary;
  late final PersonalDataSyncData data;

  void save(String comment) => reviews.save(
    _target,
    rating: 8.5,
    comment: comment,
    expectedRevision: reviews.get(_target)?.revision ?? 0,
  );

  Future<void> close() async {
    reviews.dispose();
    await journal.dispose();
    db.dispose();
  }
}

_Peer _peer({int untracked = 0}) {
  final peer = _Peer(untracked: untracked);
  addTearDown(peer.close);
  return peer;
}

(_Peer, _Peer) _reviewConflict({int untracked = 0}) {
  final first = _peer(untracked: untracked), second = _peer();
  first.save('第一台设备的完整短评。\n下一段也应保留。甲的结尾。');
  second.save('第二台设备的完整短评。乙的结尾。');
  first.data.merge(second.journal.allVersions());
  return (first, second);
}

Future<void> _show(
  WidgetTester tester,
  PersonalDataSyncData data, {
  bool Function()? canResolve,
}) async {
  tester.view.physicalSize = const Size(1000, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showPersonalDataConflicts(
              context,
              data,
              canResolve: canResolve,
            ),
            child: const Text('检查冲突'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('检查冲突'));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, PersonalDataVersion version) async {
  final button = find.byKey(ValueKey('personal-conflict-${version.key}'));
  final scrollable = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(button, 200, scrollable: scrollable);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

class _Panels {
  _Panels(PersonalDataSyncData data) {
    final db = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(db);
    final annotations = SqliteAnnotationStore(db);
    final accounts = SqliteSourceAccountStore(db);
    final registry = SourceRegistry();
    final notes = NotesSyncData(
      store: annotations,
      attachments: NoteAttachments('${directory.path}/attachments'),
    );
    nutstore = NutstoreSyncController(
      settings: File('${directory.path}/nutstore.json'),
      notes: notes,
      catalog: catalog,
      accounts: accounts,
      registry: registry,
    )..attachPersonalData(data);
    iCloud = ICloudDriveSyncController(
      settings: File('${directory.path}/icloud.json'),
      notes: notes,
      catalog: catalog,
      accounts: accounts,
      registry: registry,
      nutstore: nutstore,
    )..attachPersonalData(data);
    sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      describeSources: () => const [],
    );
  }
  final directory = Directory.systemTemp.createTempSync(
    'personal-conflict-panels-',
  );
  late final SqliteLibraryCatalog catalog;
  late final NutstoreSyncController nutstore;
  late final ICloudDriveSyncController iCloud;
  late final SourcesController sources;
  void close() {
    sources.dispose();
    iCloud.dispose();
    nutstore.dispose();
    catalog.close();
    directory.deleteSync(recursive: true);
  }
}

Future<void> _openPanel(
  WidgetTester tester,
  _Panels panels,
  bool iCloud,
) async {
  tester.view.physicalSize = const Size(1000, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              if (iCloud) {
                await showICloudDriveSyncPanel(context, panels.iCloud);
              } else {
                await showNutstoreSyncPanel(
                  context,
                  panels.nutstore,
                  sources: panels.sources,
                );
              }
            },
            child: const Text('同步设置'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('同步设置'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'full review text is readable and cancel retains all candidates',
    (tester) async {
      final (first, _) = _reviewConflict();
      final before = first.data.encode();
      await _show(tester, first.data);
      expect(find.text('个人评价同步冲突'), findsOneWidget);
      expect(find.textContaining('第一台设备的完整短评。\n下一段也应保留。甲的结尾。'), findsOneWidget);
      expect(find.textContaining('第二台设备的完整短评。乙的结尾。'), findsOneWidget);
      expect(find.textContaining('"clock"'), findsNothing);
      expect(find.textContaining('"rating"'), findsNothing);
      await tester.tap(find.text('稍后处理'));
      await tester.pumpAndSettle();
      expect(first.data.encode(), before);
      expect(first.data.conflicts.single, hasLength(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a candidate received while the modal is open invalidates its choice',
    (tester) async {
      final (first, second) = _reviewConflict();
      final selected = first.data.conflicts.single.firstWhere(
        (row) => row.value!['comment'].toString().contains('甲的结尾'),
      );
      await _show(tester, first.data);
      second.save('第二台设备在对话框打开后修改的内容');
      first.data.merge(second.journal.allVersions());
      final latest = first.data.encode();
      await _choose(tester, selected);
      expect(find.text('未保存选择'), findsOneWidget);
      expect(find.textContaining('候选已在别处更新'), findsOneWidget);
      expect(first.data.encode(), latest);
      expect(first.data.conflicts.single, hasLength(2));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a busy or replaced sync scope preserves candidates after selection',
    (tester) async {
      final (first, _) = _reviewConflict();
      var allowed = true;
      final before = first.data.encode();
      await _show(tester, first.data, canResolve: () => allowed);
      allowed = false;
      await _choose(tester, first.data.conflicts.single.first);
      expect(find.text('暂时无法保存'), findsOneWidget);
      expect(first.data.encode(), before);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'vocabulary keeps complete study text and exact EPUB context when selected',
    (tester) async {
      final first = _peer(), second = _peer();
      const source = VocabularyTextSource(
        fingerprint: 'epub-text-v1:known-document',
        href: 'Text/chapter.xhtml',
        cfi: 'epubcfi(/6/2!/4/2:3)',
        quote: 'もう遅いから、帰ろう。',
        bookTitle: '学习读本',
        chapterTitle: '第二章',
      );
      final word = first.vocabulary.add(
        term: '帰ろう',
        context: 'もう遅いから、帰ろう。',
        translation: '回去吧',
        reading: 'かえろう',
        dictionaryForm: '帰る',
        partOfSpeech: '动词',
        explanation: '意志形，用来提议。',
        example: '一緒に帰ろう。',
        notes: '原始备注',
        documentId: 'epub-original',
        textSource: source,
      );
      second.data.merge(first.journal.allVersions());
      first.vocabulary.update(
        first.vocabulary.get(word.id)!.copyWith(notes: '第一台设备的备注\n完整结尾甲。'),
      );
      second.vocabulary.update(
        second.vocabulary.get(word.id)!.copyWith(notes: '第二台设备的备注\n完整结尾乙。'),
      );
      first.data.merge(second.journal.allVersions());
      final selected = first.data.conflicts.single.first;
      await _show(tester, first.data);
      expect(find.text('词汇收藏同步冲突'), findsOneWidget);
      final detail = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .firstWhere((widget) => (widget.data ?? '').contains('词汇\n帰ろう'));
      for (final expected in [
        '原文上下文\nもう遅いから、帰ろう。',
        '译文\n回去吧',
        '读音\nかえろう',
        '原形\n帰る',
        '词性\n动词',
        '释义\n意志形，用来提议。',
        '例句\n一緒に帰ろう。',
        '我的备注\n',
        '书名\n学习读本',
        '章节\n第二章',
        '原文摘录\nもう遅いから、帰ろう。',
      ]) {
        expect(detail.data, contains(expected));
      }
      expect(detail.maxLines, isNull);
      await _choose(tester, selected);
      expect(first.data.conflicts, isEmpty);
      expect(first.vocabulary.get(word.id)!.notes, selected.value!['notes']);
      expect(
        first.vocabulary.get(word.id)!.textSource!.toJson(),
        source.toJson(),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'translation reset and full human corrections remain explicit choices',
    (tester) async {
      final peer = _peer();
      final id = jsonEncode(['document', 'page', 'a' * 64, 1, 'box']);
      final human = PersonalDataVersion(
        kind: 'translation-correction',
        id: id,
        clock: const {'00000000-0000-4000-8000-000000000001': 1},
        updatedAt: _time,
        value: {
          'version': 1,
          'documentId': 'document',
          'pageId': 'page',
          'pageDigest': 'a' * 64,
          'coordinateVersion': 1,
          'block': {
            'id': 'box',
            'text': '最初识别的完整上下文',
            'region': {'left': .1, 'top': .2, 'right': .8, 'bottom': .5},
          },
          'sourceCorrection': '人工校正的原文\n原文完整结尾。',
          'translationCorrection': '人工校正的译文\n译文完整结尾。',
          'correctionSourceDigest': 'b' * 64,
          'updatedAt': _time.toIso8601String(),
        },
      );
      final deletion = PersonalDataVersion(
        kind: human.kind,
        id: id,
        clock: const {'00000000-0000-4000-8000-000000000002': 1},
        updatedAt: _time,
        value: null,
      );
      peer.data.merge([human, deletion]);
      await _show(tester, peer.data);
      expect(find.text('人工翻译校正同步冲突'), findsOneWidget);
      final full = find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            (widget.data ?? '').contains('识别原文\n最初识别的完整上下文'),
      );
      await tester.scrollUntilVisible(
        full,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final detail = tester.widget<SelectableText>(full);
      expect(detail.data, contains('人工原文校正\n人工校正的原文\n原文完整结尾。'));
      expect(detail.data, contains('人工译文\n人工校正的译文\n译文完整结尾。'));
      expect(detail.maxLines, isNull);
      await _choose(tester, human);
      expect(peer.data.conflicts, isEmpty);
      final row = peer.db
          .select(
            'SELECT source_correction,translation_correction FROM translation_regions',
          )
          .single;
      expect(row['source_correction'], human.value!['sourceCorrection']);
      expect(
        row['translation_correction'],
        human.value!['translationCorrection'],
      );
      expect(peer.data.merge([deletion]), isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final iCloud in [false, true]) {
    testWidgets('sync panel explains a durable personal-data pause ($iCloud)', (
      tester,
    ) async {
      final (first, _) = _reviewConflict();
      const reason = '个人资料同步已暂停。本机修改均已保留，当前不会上传旧记录。';
      final paused = PersonalDataSyncData(
        first.journal,
        unavailableReason: reason,
      );
      final panels = _Panels(paused);
      addTearDown(panels.close);
      await _openPanel(tester, panels, iCloud);
      expect(find.text(reason), findsOneWidget);
      expect(find.text('检查个人资料冲突…'), findsNothing);
      expect(paused.hasRecords, isFalse);
      expect(paused.conflicts, isEmpty);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets(
      'sync panel exposes conflicts and pending legacy corrections ($iCloud)',
      (tester) async {
        final (first, _) = _reviewConflict(untracked: 2);
        final panels = _Panels(first.data);
        addTearDown(panels.close);
        await _openPanel(tester, panels, iCloud);
        expect(find.textContaining('个人评分和短评、阅读时长、词汇收藏及人工翻译校正'), findsOneWidget);
        expect(
          find.text(personalDataUntrackedCorrectionsNotice),
          findsOneWidget,
        );
        await tester.tap(find.text('检查个人资料冲突…'));
        await tester.pumpAndSettle();
        expect(find.text('个人评价同步冲突'), findsOneWidget);
        await tester.tap(find.text('稍后处理'));
        await tester.pumpAndSettle();
        expect(first.data.conflicts.single, hasLength(2));
        expect(find.text(iCloud ? 'iCloud Drive 同步' : '坚果云同步'), findsOneWidget);
        expect(panels.nutstore.target, isNull);
        expect(panels.iCloud.enabled, isFalse);
        expect(panels.nutstore.message, isNull);
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'native iCloud conflict review closes its parent panel before opening',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final (first, _) = _reviewConflict();
        final before = first.data.encode();
        final panels = _Panels(first.data);
        addTearDown(panels.close);
        const channel = MethodChannel('comicnotes/panel');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final opened = <MethodCall>[];
        Completer<String?>? active;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'show') {
            expect(active, isNull);
            opened.add(call);
            final completion = Completer<String?>();
            active = completion;
            return completion.future;
          }
          if (call.method == 'close') {
            final completion = active!;
            active = null;
            completion.complete((call.arguments as Map)['result'] as String?);
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        Future<void> action(String id) async {
          final completed = Completer<void>();
          // ignore: deprecated_member_use
          messenger.handlePlatformMessage(
            'comicnotes/panel',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('action', {'id': id}),
            ),
            (reply) {
              try {
                const StandardMethodCodec().decodeEnvelope(reply!);
                completed.complete();
              } catch (error, stack) {
                completed.completeError(error, stack);
              }
            },
          );
          await completed.future;
          await tester.pumpAndSettle();
        }

        await _openPanel(tester, panels, true);
        expect(opened.single.arguments['title'], 'iCloud Drive 同步');
        await action('personalDataConflicts');
        expect(opened.last.arguments['title'], '个人评价同步冲突');
        final items = (opened.last.arguments['items'] as List).cast<Map>();
        expect(
          items.any(
            (item) => (item['label'] as String? ?? '').contains('甲的结尾。'),
          ),
          isTrue,
        );
        expect(
          items.any(
            (item) => (item['label'] as String? ?? '').contains('乙的结尾。'),
          ),
          isTrue,
        );
        await action('defer');
        expect(opened.map((call) => call.arguments['title']), [
          'iCloud Drive 同步',
          '个人评价同步冲突',
          'iCloud Drive 同步',
        ]);
        expect(first.data.encode(), before);
        final completion = active!;
        active = null;
        completion.complete(null);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
