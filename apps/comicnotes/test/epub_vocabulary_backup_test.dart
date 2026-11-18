import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'full backup restores EPUB vocabulary, text notes and shared settings',
    () async {
      final root = Directory.systemTemp.createTempSync('epub-study-backup-');
      Database? database;
      LightNovelStore? novels;
      addTearDown(() {
        novels?.dispose();
        database?.dispose();
        root.deleteSync(recursive: true);
      });
      final platformCalls = <String>[];
      const channel = MethodChannel('comicnotes/platform');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            platformCalls.add(call.method);
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      final data = Directory('${root.path}/data')..createSync();
      final backups = Directory('${root.path}/backups')..createSync();
      final databasePath = '${data.path}/comicnotes.sqlite';
      database = sqlite3.open(databasePath);
      final catalog = SqliteLibraryCatalog(database);
      database.execute('PRAGMA journal_mode=WAL');
      const seriesId = SeriesId('novel-series');
      const publicationId = PublicationId('novel-volume');
      const documentId = DocumentId('novel-document');
      const fingerprint = 'epub-text-v1:fixture-revision';
      catalog.add(
        LibraryEntry(
          series: Series(id: seriesId, title: 'ある物語'),
          publication: const Publication(
            id: publicationId,
            seriesId: seriesId,
            title: '第 1 巻',
          ),
          document: Document(
            id: documentId,
            format: DocumentFormat.epub,
            fingerprint: fingerprint,
            pageCount: 3,
          ),
        ),
      );
      const source = VocabularyTextSource(
        fingerprint: fingerprint,
        href: 'OEBPS/Text/chapter.xhtml',
        cfi: 'epubcfi(/6/4!/4/2,/1:0,/1:3)',
        quote: '帰ろう',
        prefix: 'もう遅いから、',
        suffix: '。',
        chapterTitle: '第二章',
        bookTitle: 'ある物語 第 1 巻',
      );
      final vocabulary = catalog.vocabulary;
      final initial = vocabulary.add(
        term: '帰ろう',
        context: 'もう遅いから、帰ろう。',
        translation: '回去吧',
        documentId: documentId.value,
        textSource: source,
      );
      final edited = vocabulary.update(
        initial.copyWith(
          context: '我补充的故事语境',
          translation: '我们回去吧',
          reading: 'かえろう',
          explanation: '「帰る」的意志形，用于提议。',
          notes: '这是我校订过的词条。',
        ),
      );
      novels = LightNovelStore(
        file: File('${data.path}/${LightNovelStore.fileName}'),
      )..install();
      novels.setSeriesIds([seriesId]);
      final note = novels.addNote(
        seriesId: seriesId,
        publicationId: publicationId,
        anchor: const LightNovelTextAnchor(
          documentId: documentId,
          fingerprint: fingerprint,
          href: 'OEBPS/Text/chapter.xhtml',
          cfi: 'epubcfi(/6/4!/4/2,/1:0,/1:3)',
          quote: '帰ろう',
          prefix: 'もう遅いから、',
          suffix: '。',
          chapterTitle: '第二章',
        ),
        kind: LightNovelNoteKind.note,
        body: '译文：我们回去吧。\n我的解释：这里是邀请对方一起回去。',
        tags: ['日语学习'],
      );
      final preferences = File('${data.path}/reader-preferences.json')
        ..writeAsStringSync('{"series":{}}');
      final settings = TranslationSettingsStore.forPreferencesFile(preferences);
      const originalSettings = TranslationSettings(
        provider: ReadingTranslationProvider.online,
        endpoint: 'https://translation.example/v1/chat/completions',
        model: 'my-existing-model',
        translationPrompt: '保留我的自定义翻译规则。',
        explanationPrompt: '保留我的自定义语法讲解规则。',
      );
      settings.save(originalSettings);
      final settingsBytes = settings.file!.readAsBytesSync();
      final backupService = LibraryBackup(data.path);
      final snapshot = await backupService.create(backups.path);
      final manifest = await backupService.inspect(snapshot);
      final files = manifest['files'] as Map;
      expect(
        files.keys,
        containsAll([
          'comicnotes.sqlite',
          LightNovelStore.fileName,
          'translation-settings.json',
        ]),
      );
      expect(
        files.keys.where((name) => name.toString().contains('translation')),
        ['translation-settings.json'],
      );
      expect(manifest['includesCredentials'], isFalse);
      expect(
        jsonDecode(
          File('$snapshot/translation-settings.json').readAsStringSync(),
        ),
        originalSettings.toJson(),
      );
      expect(settings.file!.readAsBytesSync(), settingsBytes);

      await backupService.prepareRestore(snapshot);
      vocabulary.update(edited.copyWith(notes: '备份之后的修改'));
      novels.updateNote(note.id, body: '备份之后的文字笔记');
      settings.save(originalSettings.copyWith(model: 'changed-after-backup'));
      novels.dispose();
      novels = null;
      database.dispose();
      database = null;

      final previous = await backupService.applyPendingRestore();
      expect(previous, isNotNull);
      database = sqlite3.open(databasePath);
      final restoredStore = SqliteLibraryCatalog(database).vocabulary;
      final restored = restoredStore.get(edited.id)!;
      expect(database.userVersion, comicNotesSchemaVersion);
      expect(restored.textSource!.toJson(), source.toJson());
      expect(restored.context, edited.context);
      expect(restored.translation, edited.translation);
      expect(restored.reading, edited.reading);
      expect(restored.explanation, edited.explanation);
      expect(restored.notes, edited.notes);
      expect(restored.createdAt, edited.createdAt);
      expect(restored.updatedAt, edited.updatedAt);
      expect(
        restoredStore
            .add(
              term: '帰ろう',
              context: initial.context,
              translation: '新的机器结果',
              documentId: documentId.value,
              textSource: source,
            )
            .notes,
        edited.notes,
      );
      novels = LightNovelStore(
        file: File('${data.path}/${LightNovelStore.fileName}'),
      );
      expect(novels.noteFor(note.id)!.toJson(), note.toJson());
      final restoredSettings = TranslationSettingsStore.forPreferencesFile(
        preferences,
      );
      expect(restoredSettings.value.toJson(), originalSettings.toJson());
      expect(restoredSettings.file!.readAsBytesSync(), settingsBytes);
      expect(
        restoredSettings.value.credentialReference,
        originalSettings.credentialReference,
      );
      expect(
        restoredSettings.value.deeplCredentialReference,
        originalSettings.deeplCredentialReference,
      );
      expect(
        data
            .listSync()
            .where((entry) => entry.path.contains('translation'))
            .map((entry) => entry.uri.pathSegments.last),
        ['translation-settings.json'],
      );
      // Neither backup nor restore asks Keychain to read, duplicate or replace
      // keys. Both reader types keep the same existing credential references.
      expect(platformCalls, isEmpty);
      expect(backupService.hasPendingRestore, isFalse);
      expect(database.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'older backups without translation settings migrate vocabulary safely',
    () async {
      final root = Directory.systemTemp.createTempSync('old-study-backup-');
      Database? database;
      addTearDown(() {
        database?.dispose();
        root.deleteSync(recursive: true);
      });
      final data = Directory('${root.path}/data')..createSync();
      final backups = Directory('${root.path}/backups')..createSync();
      final databasePath = '${data.path}/comicnotes.sqlite';
      database = sqlite3.open(databasePath);
      final saved = SqliteVocabularyStore(database).add(
        term: '猫',
        translation: '我编辑过的释义',
        notes: '旧版生词本',
        documentId: 'comic',
        pageId: 'page',
        pageIndex: 2,
      );
      database.execute(
        'ALTER TABLE reading_vocabulary DROP COLUMN text_source_json',
      );
      database.userVersion = 38;
      final backup = LibraryBackup(data.path);
      final snapshot = await backup.create(backups.path);
      final manifest = await backup.inspect(snapshot);
      expect(
        (manifest['files'] as Map).containsKey('translation-settings.json'),
        isFalse,
      );
      await backup.prepareRestore(snapshot);
      database.dispose();
      database = null;
      await backup.applyPendingRestore();
      database = sqlite3.open(databasePath);
      final restored = SqliteVocabularyStore(database).get(saved.id)!;
      expect(database.userVersion, comicNotesSchemaVersion);
      expect(restored.translation, saved.translation);
      expect(restored.notes, saved.notes);
      expect(restored.pageId, saved.pageId);
      expect(restored.pageIndex, saved.pageIndex);
      expect(restored.textSource, isNull);
      final settings = TranslationSettingsStore.forPreferencesFile(
        File('${data.path}/reader-preferences.json'),
      );
      expect(settings.loadWarning, isNull);
      expect(settings.value.toJson(), const TranslationSettings().toJson());
      expect(settings.file!.existsSync(), isFalse);
      expect(database.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );
}
