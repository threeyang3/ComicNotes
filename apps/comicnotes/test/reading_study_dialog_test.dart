import 'dart:io';

import 'package:comicnotes/features/translation/reading_study_dialog.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _source = VocabularyTextSource(
  fingerprint: 'book-revision-a',
  href: 'OEBPS/Text/chapter.xhtml',
  cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
  quote: '静かな朝だった。',
  prefix: '窓を開けると、',
  suffix: '彼女はまだ眠っていた。',
  chapterTitle: '第一章',
  bookTitle: '合成テスト小説',
);

void main() {
  testWidgets(
    'EPUB workflow reuses saved translation settings and stores immutable provenance',
    (tester) async {
      final work = Directory.systemTemp.createTempSync(
        'manjian-reading-study-',
      );
      final database = sqlite3.openInMemory();
      addTearDown(() {
        database.dispose();
        work.deleteSync(recursive: true);
      });
      final preferences = File('${work.path}/reader-preferences.json');
      final originalSettings = TranslationSettingsStore.forPreferencesFile(
        preferences,
      );
      originalSettings.save(
        const TranslationSettings(
          provider: ReadingTranslationProvider.apple,
          endpoint: 'https://translation.example/v1/chat/completions',
          model: 'existing-model',
          translationPrompt: '保留人名。',
          explanationPrompt: '解释口语缩约。',
        ),
      );
      final sharedSettings = TranslationSettingsStore.forPreferencesFile(
        preferences,
      );
      // A mounted reader may own a store that predates another reader's edit.
      originalSettings.save(
        originalSettings.value.copyWith(
          provider: ReadingTranslationProvider.deepl,
        ),
      );
      final vocabulary = SqliteVocabularyStore(database);
      final credentials = _Credentials();
      await _open(
        tester,
        (context) => showReadingStudyDialog(
          context,
          text: _source.quote,
          contextText: '${_source.prefix}${_source.quote}${_source.suffix}',
          settings: sharedSettings,
          vocabulary: vocabulary,
          credentials: credentials,
          documentId: 'epub-document',
          textSource: _source,
          allowParagraph: true,
          onConfigureAi: () async {
            expect(sharedSettings.value.model, 'model-from-other-reader');
            sharedSettings.save(
              sharedSettings.value.copyWith(
                provider: ReadingTranslationProvider.online,
              ),
            );
          },
        ),
      );
      expect(credentials.reads, isEmpty);
      expect(
        tester.widget(find.byKey(const ValueKey('japanese-deepl-translate'))),
        isA<FilledButton>(),
      );
      expect(sharedSettings.value.translationPrompt, '保留人名。');
      expect(sharedSettings.value.explanationPrompt, '解释口语缩约。');

      originalSettings.save(
        originalSettings.value.copyWith(model: 'model-from-other-reader'),
      );
      await tester.tap(find.text('AI 设置与提示词'));
      await tester.pumpAndSettle();
      expect(credentials.reads, isEmpty);
      expect(
        tester.widget(find.byKey(const ValueKey('japanese-ai-translate'))),
        isA<FilledButton>(),
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-term')),
        '朝',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-query-translation')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-translation')),
        '早晨（手动修订）',
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      final entry = vocabulary.list().single;
      expect(entry.term, '朝');
      expect(entry.translation, '早晨（手动修订）');
      expect(entry.documentId, 'epub-document');
      expect(entry.pageId, isNull);
      expect(entry.textSource!.toJson(), _source.toJson());
      expect(credentials.reads, isEmpty);

      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-translation')),
        '后来的机器释义',
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      expect(vocabulary.list(), hasLength(1));
      expect(vocabulary.get(entry.id)!.translation, '早晨（手动修订）');
      expect(find.text('此词句已收藏，保留原有释义和笔记。可在生词本中编辑。'), findsOneWidget);
      await _close(tester);
      final persisted = TranslationSettingsStore.forPreferencesFile(
        preferences,
      );
      expect(persisted.value.provider, ReadingTranslationProvider.online);
      expect(
        persisted.value.endpoint,
        'https://translation.example/v1/chat/completions',
      );
      expect(persisted.value.translationPrompt, '保留人名。');
      expect(persisted.value.model, 'model-from-other-reader');
    },
  );

  testWidgets(
    'closed EPUB source cannot save vocabulary or invoke note editor',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final vocabulary = SqliteVocabularyStore(database);
      var current = true;
      var noteEditors = 0;
      await _open(
        tester,
        (context) => showReadingStudyDialog(
          context,
          text: _source.quote,
          contextText: '',
          settings: TranslationSettingsStore(),
          vocabulary: vocabulary,
          credentials: _Credentials(),
          documentId: 'epub-document',
          textSource: _source,
          allowParagraph: true,
          isCurrent: () => current,
          onSaveNote: (_, _) {
            noteEditors++;
            return true;
          },
        ),
      );
      current = false;
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      expect(vocabulary.list(), isEmpty);
      expect(find.text('原页面已关闭，请重新打开后收藏。'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(noteEditors, 0);
      expect(find.text('原页面已关闭，请重新打开后保存文字笔记。'), findsOneWidget);
      await _close(tester);
    },
  );
}

final class _Credentials extends KeychainCredentialStore {
  final reads = <String>[];

  @override
  Future<String?> readSecret(String reference) async {
    reads.add(reference);
    return null;
  }
}

Future<void> _open(
  WidgetTester tester,
  Future<void> Function(BuildContext) open,
) async {
  tester.view.physicalSize = const Size(1100, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.tap(find.text('关闭'));
  await tester.pumpAndSettle();
}
