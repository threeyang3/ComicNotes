import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:comicnotes/features/translation/translation_geometry.dart';
import 'package:comicnotes/features/translation/translation_session.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';

void main() {
  testWidgets(
    'Windows points to Japanese OCR installation and sends no text',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.ocr.available = false;
      final session = fixture.session();
      await session.start();
      expect(session.stage, ReaderTranslationStage.unavailable);
      expect(session.message, contains('安装日语光学字符识别'));
      expect(fixture.ocr.calls, 0);
      expect(fixture.online.calls, 0);
      expect(fixture.deepl.calls, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final provider in [
    ReadingTranslationProvider.deepl,
    ReadingTranslationProvider.online,
  ]) {
    for (final phase in ['ocr', 'prepare', 'cancel', 'retry']) {
      test(
        'independent settings change to ${provider.name} during $phase needs a new click',
        () async {
          final dir = Directory.systemTemp.createTempSync(
            'translation-consent-',
          );
          addTearDown(() => dir.deleteSync(recursive: true));
          final file = File('${dir.path}/settings.json');
          final settings = TranslationSettingsStore(file: file);
          final other = TranslationSettingsStore(file: file);
          final fixture = _Fixture();
          addTearDown(fixture.dispose);
          void changeProvider() =>
              other.save(settings.value.copyWith(provider: provider));
          final session = fixture.session(
            settings: settings,
            onRecognized: (_, _) {
              if (phase == 'ocr') changeProvider();
            },
          );
          await session.configureOnline(
            endpoint: 'https://example.test/v1/chat/completions',
            model: 'text-model',
            apiKey: 'ai-fixture',
          );
          await session.configureDeepL(
            endpoint: DeepLTranslationProvider.apiEndpoint,
            apiKey: 'deepl-fixture',
          );
          await session.start();
          if (phase == 'prepare' || phase == 'cancel') {
            session.editSource(session.entries.single.block.id, 'こんにちは！');
            fixture.apple.preparing = Completer<void>();
            final preparing = session.prepareApple();
            await fixture.apple.prepareStarted.future;
            changeProvider();
            if (phase == 'cancel') session.cancel();
            fixture.apple.preparing!.complete();
            await preparing;
            if (phase == 'cancel') {
              expect(session.stage, ReaderTranslationStage.cancelled);
              await session.translate(force: true);
            }
          } else if (phase == 'retry') {
            changeProvider();
            await session.translate(force: true);
          }
          expect(session.message, contains('翻译服务已改变'));
          expect(session.config.provider, provider);
          expect(fixture.online.calls, 0);
          expect(fixture.deepl.calls, 0);
          final source = session.entries.single.effectiveSource;
          await session.translate();
          expect(
            fixture.online.calls,
            provider == ReadingTranslationProvider.online ? 1 : 0,
          );
          expect(
            fixture.deepl.calls,
            provider == ReadingTranslationProvider.deepl ? 1 : 0,
          );
          final chosen = provider == ReadingTranslationProvider.deepl
              ? fixture.deepl
              : fixture.online;
          expect(chosen.lastItems!.single.text, source);
        },
      );
    }
  }

  test(
    'incoming authored corrections refresh an open session and invalidate its draft',
    () async {
      final first = _Fixture(sync: true), second = _Fixture(sync: true);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final observed = <List<String>>[];
      final a = first.session(),
          b = second.session(
            onRecognized: (_, blocks) {
              observed.add([for (final block in blocks) block.text]);
            },
          );
      await a.start();
      await b.start();
      final id = a.entries.single.block.id;
      expect(b.pageDigest, a.pageDigest);
      final draft = b.correctionToken(id);
      a.editSource(id, '遠端で修訂した原文');
      second.data!.merge(first.data!.allVersions());
      await Future<void>.delayed(Duration.zero);
      expect(b.entries.single.effectiveSource, '遠端で修訂した原文');
      expect(observed.last, ['遠端で修訂した原文']);
      expect(
        () => b.editCorrection(id, '旧草稿', source: true, expectedToken: draft),
        throwsA(isA<PersonalDataConflictException>()),
      );
      expect(b.entries.single.effectiveSource, '遠端で修訂した原文');
      final observationCount = observed.length;
      a.editTranslation(id, '远端人工译文');
      second.data!.merge(first.data!.allVersions());
      await Future<void>.delayed(Duration.zero);
      expect(b.entries.single.translationCorrection, '远端人工译文');
      expect(observed.length, observationCount);
      expect(observed.expand((texts) => texts), isNot(contains('远端人工译文')));
      b.editCorrection(
        id,
        '按新版本保存的人工译文',
        source: false,
        expectedToken: b.correctionToken(id),
      );
      expect(b.entries.single.translationCorrection, '按新版本保存的人工译文');
    },
  );

  test(
    'incoming source change during translation rejects the old pending result',
    () async {
      final first = _Fixture(sync: true), second = _Fixture(sync: true);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final a = first.session(), b = second.session();
      await a.start();
      await b.start();
      final id = a.entries.single.block.id;
      a.editSource(id, '共有した原文');
      second.data!.merge(first.data!.allVersions());
      await Future<void>.delayed(Duration.zero);
      second.apple.pending = Completer<Map<String, String>>();
      final running = b.translate(force: true);
      await Future<void>.delayed(Duration.zero);
      expect(second.apple.lastItems!.values.single, '共有した原文');
      a.editSource(id, '処理中に修訂された原文');
      second.data!.merge(first.data!.allVersions());
      await Future<void>.delayed(Duration.zero);
      expect(b.entries.single.effectiveSource, '処理中に修訂された原文');
      second.apple.pending!.complete({id: '不能覆盖的新旧混淆译文'});
      await running;
      expect(b.entries.single.effectiveSource, '処理中に修訂された原文');
      expect(b.entries.single.machineTranslation?.text, isNot('不能覆盖的新旧混淆译文'));
    },
  );

  test('source boxes round trip through all displayed rotations', () {
    final source = NormalizedRect(.12, .23, .48, .79);
    for (var turns = 0; turns < 4; turns++) {
      final display = rotateTranslationRegion(source, turns);
      final original = rotateTranslationRegion(display, (4 - turns) % 4);
      expect(original.left, closeTo(source.left, 1e-12));
      expect(original.top, closeTo(source.top, 1e-12));
      expect(original.right, closeTo(source.right, 1e-12));
      expect(original.bottom, closeTo(source.bottom, 1e-12));
      final blocks = translationBlocksFromOcr(
        _result(
          turns: turns,
          lines: [
            OcrLine(
              text: 'こんにちは',
              confidence: .9,
              box: translationVisionRegion(source, turns),
            ),
          ],
        ),
      );
      expect(blocks.single.region.left, closeTo(source.left, 1e-12));
      expect(blocks.single.region.top, closeTo(source.top, 1e-12));
      expect(blocks.single.id, translationBlockId(source));
    }
  });

  test('basic column order and duplicate boxes have stable editable IDs', () {
    final blocks = translationBlocksFromOcr(
      _result(
        lines: [
          OcrLine(text: '左', confidence: .9, box: [.1, .1, .1, .2]),
          OcrLine(text: '右下', confidence: .9, box: [.8, .5, .1, .2]),
          OcrLine(text: '右上', confidence: .9, box: [.8, .1, .1, .2]),
          OcrLine(text: '右上', confidence: .9, box: [.8, .1, .1, .2]),
        ],
      ),
    );
    expect(blocks.map((block) => block.text), ['右上', '右下', '左']);
    expect(blocks.map((block) => block.id).toSet(), hasLength(3));
  });

  test(
    'reader entry is lazy and reopened content reuses both caches',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final first = fixture.session();
      expect(fixture.ocr.calls, 0);
      expect(fixture.apple.calls, 0);
      await first.start();
      expect(first.stage, ReaderTranslationStage.ready);
      expect(first.entries.single.effectiveTranslation, '译：こんにちは');
      expect(fixture.ocr.calls, 1);
      expect(fixture.apple.calls, 1);
      final reopened = fixture.session();
      await reopened.start();
      expect(reopened.ocrCacheHit, isTrue);
      expect(fixture.ocr.calls, 1);
      expect(fixture.apple.calls, 1);
    },
  );

  test(
    'source changes mark stale text and retranslation preserves human text',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final session = fixture.session();
      await session.start();
      final id = session.entries.single.block.id;
      session.editTranslation(id, '你好呀');
      session.editSource(id, 'こんばんは');
      expect(session.entries.single.translationIsStale, isTrue);
      await session.translate(blockId: id, force: true);
      expect(session.entries.single.effectiveTranslation, '你好呀');
      expect(session.entries.single.machineTranslation?.text, '译：こんばんは');
      expect(session.entries.single.translationIsStale, isTrue);
      session.editTranslation(id, null);
      expect(session.entries.single.effectiveTranslation, '译：こんばんは');
      expect(session.entries.single.translationIsStale, isFalse);
      session.clearMachineCaches();
      expect(session.entries.single.effectiveSource, 'こんばんは');
      expect(session.entries.single.sourceCorrection, 'こんばんは');
    },
  );

  test('cancelled late response does not enter the persistent cache', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    fixture.apple.pending = Completer<Map<String, String>>();
    final session = fixture.session();
    final running = session.start();
    await fixture.apple.started.future;
    session.cancel();
    await running;
    fixture.apple.pending!.complete({
      fixture.apple.lastItems!.keys.single: '迟到',
    });
    await Future<void>.delayed(Duration.zero);
    expect(session.stage, ReaderTranslationStage.cancelled);
    expect(session.entries.single.machineTranslation, isNull);
    fixture.apple.pending = null;
    await session.translate();
    expect(session.entries.single.effectiveTranslation, '译：こんにちは');
    expect(fixture.apple.calls, 2);
  });

  test(
    'page invalidation prevents a successful old-page reply from saving',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.apple.pending = Completer<Map<String, String>>();
      final session = fixture.session();
      final running = session.start();
      await fixture.apple.started.future;
      fixture.current = false;
      fixture.apple.pending!.complete({
        fixture.apple.lastItems!.keys.single: '旧页译文',
      });
      await running;
      expect(session.stage, ReaderTranslationStage.cancelled);
      expect(session.entries.single.machineTranslation, isNull);
    },
  );

  test(
    'a source edit in another window defeats the old translation revision',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.apple.pending = Completer<Map<String, String>>();
      final first = fixture.session();
      final running = first.start();
      await fixture.apple.started.future;
      final settings = TranslationSettingsStore()
        ..save(
          const TranslationSettings(
            provider: ReadingTranslationProvider.online,
          ),
        );
      final second = fixture.session(settings: settings);
      await second.start();
      second.editSource(second.entries.single.block.id, '校正后的原文');
      fixture.apple.pending!.complete({
        fixture.apple.lastItems!.keys.single: '旧原文的译文',
      });
      await running;
      expect(first.entries.single.effectiveSource, '校正后的原文');
      expect(first.entries.single.machineTranslation, isNull);
      expect(first.message, contains('旧译文未采用'));
    },
  );

  test(
    'configuring AI retains system provider and its visible cached results',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final session = fixture.session();
      await session.start();
      final engine = session.config.engine.cacheKey;
      expect(session.entries.single.effectiveTranslation, '译：こんにちは');
      await session.configureOnline(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'text-model',
        apiKey: 'phrase-explanation-test-key',
        explanationPrompt: '给初学者解释活用。',
      );
      expect(session.config.provider, ReadingTranslationProvider.apple);
      expect(session.config.engine.cacheKey, engine);
      expect(session.entries.single.effectiveTranslation, '译：こんにちは');
      expect(fixture.online.calls, 0);
      expect(fixture.apple.calls, 1);
      final reopened = fixture.session(settings: session.settings);
      await reopened.start();
      expect(reopened.entries.single.effectiveTranslation, '译：こんにちは');
      expect(fixture.online.calls, 0);
      expect(fixture.apple.calls, 1);
    },
  );

  test('configured online provider waits for explicit translate', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final session = fixture.session();
    await session.configureOnline(
      endpoint: 'https://example.test/v1/chat/completions',
      model: 'text-model',
      apiKey: 'saved-secret',
    );
    session.selectProvider(ReadingTranslationProvider.online);
    expect(fixture.online.calls, 0);
    await session.start();
    expect(fixture.online.calls, 0);
    expect(fixture.apple.calls, 0);
    await session.translate();
    expect(fixture.online.calls, 1);
    expect(session.entries.single.effectiveTranslation, '在线：こんにちは');
    expect(session.config.toJson().toString(), isNot(contains('saved-secret')));
    await expectLater(
      session.configureOnline(
        endpoint: 'https://different.test/v1/chat/completions',
        model: 'text-model',
      ),
      throwsA(isA<TranslationFailure>()),
    );
    expect(session.config.endpoint, 'https://example.test/v1/chat/completions');
  });

  test(
    'DeepL settings preserve system results and wait for explicit page or line translation',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final session = fixture.session();
      await session.start();
      final appleEngine = session.config.engine.cacheKey;
      await session.configureDeepL(
        endpoint: DeepLTranslationProvider.apiEndpoint,
        apiKey: 'deepl-test-key',
      );
      expect(session.config.provider, ReadingTranslationProvider.apple);
      expect(session.config.engine.cacheKey, appleEngine);
      expect(session.entries.single.effectiveTranslation, '译：こんにちは');
      expect(await session.hasSavedDeepLKey(), isTrue);
      expect(
        await session.hasSavedDeepLKey(
          endpoint: DeepLTranslationProvider.freeApiEndpoint,
        ),
        isFalse,
      );
      expect(
        session.config.deeplEndpoint,
        DeepLTranslationProvider.apiEndpoint,
      );
      expect(fixture.deepl.calls, 0);

      session.selectProvider(ReadingTranslationProvider.deepl);
      await session.start();
      expect(session.entries.single.machineTranslation, isNull);
      expect(fixture.deepl.calls, 0);
      expect(fixture.apple.calls, 1);
      await session.translate();
      expect(fixture.deepl.calls, 1);
      expect(fixture.deepLKeys, ['deepl-test-key']);
      expect(session.entries.single.effectiveTranslation, 'DeepL：こんにちは');
      final id = session.entries.single.block.id;
      session.editSource(id, 'こんばんは');
      session.editTranslation(id, '我的译文');
      await session.translate(blockId: id, force: true);
      expect(fixture.deepl.calls, 2);
      expect(session.entries.single.machineTranslation?.text, 'DeepL：こんばんは');
      expect(session.entries.single.effectiveTranslation, '我的译文');
      expect(fixture.online.calls, 0);
    },
  );

  test('DeepL cannot use the separately saved AI credential', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final session = fixture.session();
    await session.configureOnline(
      endpoint: 'https://example.test/v1/chat/completions',
      model: 'model-a',
      apiKey: 'ai-only-key',
    );
    session.selectProvider(ReadingTranslationProvider.deepl);
    await session.start();
    expect(session.stage, ReaderTranslationStage.ready);
    expect(await session.hasSavedDeepLKey(), isFalse);
    await session.translate();
    expect(session.stage, ReaderTranslationStage.unconfigured);
    expect(session.message, contains('DeepL'));
    expect(session.message, contains('密钥'));
    expect(fixture.deepl.calls, 0);
    expect(fixture.online.calls, 0);
    expect(fixture.apple.calls, 0);
  });

  test(
    'AI prompt edits do not invalidate DeepL cache or switch its provider',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final session = fixture.session();
      await session.configureDeepL(
        endpoint: DeepLTranslationProvider.freeApiEndpoint,
        apiKey: 'deepl-test-key:fx',
      );
      session.selectProvider(ReadingTranslationProvider.deepl);
      await session.start();
      await session.translate();
      final deeplEngine = session.config.engine.cacheKey;
      await session.configureOnline(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'model-a',
        apiKey: 'ai-test-key',
        translationPrompt: '采用简洁口语。',
        explanationPrompt: '解释活用。',
      );
      expect(session.config.provider, ReadingTranslationProvider.deepl);
      expect(session.config.engine.cacheKey, deeplEngine);
      expect(session.message, contains('页面仍使用 DeepL'));
      expect(session.entries.single.effectiveTranslation, 'DeepL：こんにちは');
      expect(session.entries.single.machineTranslationIsCurrent, isTrue);
      final reopened = fixture.session(settings: session.settings);
      await reopened.start();
      await reopened.translate();
      expect(reopened.entries.single.effectiveTranslation, 'DeepL：こんにちは');
      expect(fixture.deepl.calls, 1);
      expect(fixture.online.calls, 0);
      reopened.selectProvider(ReadingTranslationProvider.online);
      expect(reopened.entries.single.machineTranslation, isNull);
      reopened.selectProvider(ReadingTranslationProvider.deepl);
      expect(reopened.entries.single.effectiveTranslation, 'DeepL：こんにちは');
    },
  );

  test('cancelled DeepL reply cannot write a late translation', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final session = fixture.session();
    await session.configureDeepL(
      endpoint: DeepLTranslationProvider.apiEndpoint,
      apiKey: 'deepl-test-key',
    );
    session.selectProvider(ReadingTranslationProvider.deepl);
    await session.start();
    fixture.deepl.pending = Completer<Map<String, String>>();
    final running = session.translate();
    await fixture.deepl.started.future;
    session.cancel();
    await running;
    fixture.deepl.pending!.complete({
      fixture.deepl.lastItems!.single.id: '迟到 DeepL 译文',
    });
    await Future<void>.delayed(Duration.zero);
    expect(session.stage, ReaderTranslationStage.cancelled);
    expect(session.entries.single.machineTranslation, isNull);
    expect(fixture.deepl.closes, greaterThan(0));
    fixture.deepl.pending = null;
    await session.translate();
    expect(session.entries.single.effectiveTranslation, 'DeepL：こんにちは');
    expect(fixture.deepl.calls, 2);
  });

  test('system preparation cannot implicitly request DeepL', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final session = fixture.session();
    await session.start();
    await session.configureDeepL(
      endpoint: DeepLTranslationProvider.apiEndpoint,
      apiKey: 'deepl-test-key',
    );
    fixture.apple.preparing = Completer<void>();
    final preparing = session.prepareApple();
    await fixture.apple.prepareStarted.future;
    session.settings.save(
      session.config.copyWith(provider: ReadingTranslationProvider.deepl),
    );
    fixture.apple.preparing!.complete();
    await preparing;
    expect(fixture.deepl.calls, 0);
    expect(session.message, contains('翻译服务已改变'));
    expect(session.stage, ReaderTranslationStage.ready);
    await session.prepareApple();
    expect(fixture.apple.prepares, 1);
    expect(fixture.deepl.calls, 0);
    await session.translate();
    expect(fixture.deepl.calls, 1);
  });

  test(
    'prompt changes invalidate only matching machine results and preserve human translation',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final session = fixture.session();
      await session.configureOnline(
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'text-model',
        apiKey: 'test-key',
      );
      session.selectProvider(ReadingTranslationProvider.online);
      await session.start();
      await session.translate();
      await session.translate();
      expect(fixture.online.calls, 1);
      await session.configureOnline(
        endpoint: session.config.endpoint,
        model: session.config.model,
        explanationPrompt: '重点解释日语活用。',
      );
      expect(session.entries.single.machineTranslationIsCurrent, isTrue);
      await session.translate();
      expect(fixture.online.calls, 1);
      await session.configureOnline(
        endpoint: session.config.endpoint,
        model: session.config.model,
        translationPrompt: '采用简洁的中文口语。',
      );
      expect(fixture.online.calls, 1);
      expect(session.entries.single.machineTranslationIsCurrent, isFalse);
      await session.translate();
      expect(fixture.online.calls, 2);
      session.editTranslation(session.entries.single.block.id, '我的人工译文');
      await session.configureOnline(
        endpoint: session.config.endpoint,
        model: session.config.model,
        translationPrompt: '保留原文的敬语层次。',
      );
      await session.translate(force: true);
      expect(fixture.online.calls, 3);
      expect(session.entries.single.effectiveTranslation, '我的人工译文');
      expect(session.config.explanationPrompt, '重点解释日语活用。');
    },
  );

  test('empty OCR results are saved without starting translation', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    fixture.ocr.lines = const [];
    final session = fixture.session();
    await session.start();
    expect(session.stage, ReaderTranslationStage.empty);
    expect(session.entries, isEmpty);
    expect(fixture.apple.calls, 0);
    final reopened = fixture.session();
    await reopened.start();
    expect(reopened.stage, ReaderTranslationStage.empty);
    expect(reopened.ocrCacheHit, isTrue);
    expect(fixture.ocr.calls, 1);
  });

  test(
    'disposing a pending operation prevents notifications and late writes',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      fixture.apple.pending = Completer<Map<String, String>>();
      final session = fixture.session();
      var notifications = 0;
      session.addListener(() => notifications++);
      final running = session.start();
      await fixture.apple.started.future;
      session.dispose();
      final before = notifications;
      await running;
      fixture.apple.pending!.complete({
        fixture.apple.lastItems!.keys.single: '迟到',
      });
      await Future<void>.delayed(Duration.zero);
      expect(notifications, before);
      fixture.apple.pending = null;
      await fixture.session().start();
      expect(fixture.apple.calls, 2);
    },
  );

  test(
    'unsupported Japanese OCR keeps prior machine results readable only',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      await fixture.session().start();
      fixture.ocr.available = false;
      final reopened = fixture.session();
      await reopened.start();
      expect(reopened.stage, ReaderTranslationStage.unavailable);
      expect(reopened.entries.single.historicalResult, isTrue);
      expect(reopened.entries.single.effectiveTranslation, '译：こんにちは');
      expect(reopened.entries.single.machineTranslationIsCurrent, isFalse);
      reopened.editSource(reopened.entries.single.block.id, '不会写入');
      expect(reopened.entries.single.effectiveSource, 'こんにちは');
      await reopened.translate(force: true);
      expect(fixture.apple.calls, 1);
      reopened.selectProvider(ReadingTranslationProvider.online);
      expect(reopened.entries.single.effectiveTranslation, '译：こんにちは');
      expect(reopened.entries.single.historicalResult, isTrue);
    },
  );

  test('settings persist without secrets in an isolated directory', () async {
    final directory = await Directory.systemTemp.createTemp(
      'manjian-translation-settings-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/settings.json');
    final settings = TranslationSettingsStore(file: file);
    settings.save(
      const TranslationSettings(
        provider: ReadingTranslationProvider.online,
        endpoint: 'https://example.test/v1/chat/completions',
        model: 'model-a',
      ),
    );
    final restored = TranslationSettingsStore(file: file);
    expect(restored.value.model, 'model-a');
    expect(restored.value.provider, ReadingTranslationProvider.online);
    expect(file.readAsStringSync(), isNot(contains('apiKey')));
    expect(directory.listSync(), hasLength(1));
  });
}

OcrResult _result({int turns = 0, List<OcrLine>? lines}) => OcrResult(
  requestId: 'fixture',
  revision: 3,
  configurationVersion: 2,
  quarterTurns: turns,
  pixelWidth: 1200,
  pixelHeight: 1800,
  languages: ['ja-JP'],
  region: [0, 0, 1, 1],
  lines:
      lines ??
      [
        OcrLine(text: 'こんにちは', confidence: .95, box: [.2, .1, .3, .2]),
      ],
);

class _FakeOcr extends NativeEditorial {
  int calls = 0;
  bool available = true;
  List<OcrLine>? lines;
  @override
  Future<NativeEditorialCapabilities> capabilities() async => available
      ? const NativeEditorialCapabilities(
          available: true,
          languages: ['ja-JP'],
          cbzCopy: false,
          revision: 3,
          configurationVersion: 2,
          maximumRegionEdge: 4096,
        )
      : const NativeEditorialCapabilities.unavailable();
  @override
  Future<OcrResult> recognize({
    required Uint8List bytes,
    required String language,
    int quarterTurns = 0,
    List<double> region = const [0, 0, 1, 1],
    String? requestId,
  }) async {
    calls++;
    return _result(turns: quarterTurns, lines: lines);
  }

  @override
  Future<void> cancel([String? requestId]) async {}
}

class _FakeApple extends NativeTranslation {
  int calls = 0;
  int prepares = 0;
  final started = Completer<void>();
  final prepareStarted = Completer<void>();
  Completer<Map<String, String>>? pending;
  Completer<void>? preparing;
  Map<String, String>? lastItems;
  @override
  Future<NativeTranslationAvailability> availability({
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
  }) async => const NativeTranslationAvailability(
    status: NativeTranslationStatus.installed,
    message: '已安装',
  );
  @override
  Future<Map<String, String>> translate({
    required Map<String, String> items,
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
    String? requestId,
  }) async {
    calls++;
    lastItems = items;
    if (!started.isCompleted) started.complete();
    return pending == null
        ? {for (final item in items.entries) item.key: '译：${item.value}'}
        : await pending!.future;
  }

  @override
  Future<void> cancel([String? requestId]) async {}

  @override
  Future<void> prepare({
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
    String? requestId,
  }) async {
    prepares++;
    if (!prepareStarted.isCompleted) prepareStarted.complete();
    await preparing?.future;
  }
}

class _Credentials extends KeychainCredentialStore {
  final values = <String, String>{};
  @override
  Future<String?> readSecret(String reference) async => values[reference];
  @override
  Future<void> writeSecret(String reference, String value) async {
    values[reference] = value;
  }

  @override
  Future<void> delete(String reference) async {
    values.remove(reference);
  }
}

class _Online implements TranslationProvider {
  _Online({this.prefix = '在线'});
  final String prefix;
  int calls = 0;
  int closes = 0;
  final started = Completer<void>();
  Completer<Map<String, String>>? pending;
  List<TranslationText>? lastItems;
  @override
  TranslationEngine get engine => const TranslationEngine(
    id: 'test-online',
    model: 'test',
    promptVersion: 'test',
  );
  @override
  Future<Map<String, String>> translate(
    List<TranslationText> items, {
    required TranslationCancellation cancellation,
  }) async {
    calls++;
    lastItems = items;
    if (!started.isCompleted) started.complete();
    cancellation.throwIfCancelled();
    return pending == null
        ? {for (final item in items) item.id: '$prefix：${item.text}'}
        : await pending!.future;
  }

  @override
  void close() => closes++;
}

class _Fixture {
  _Fixture({this.sync = false});
  final bool sync;
  final database = sqlite3.openInMemory();
  late final data = sync ? SqlitePersonalDataStore(database) : null;
  late final store = SqliteTranslationStore(database, personalData: data);
  final ocr = _FakeOcr();
  final apple = _FakeApple();
  final credentials = _Credentials();
  final online = _Online();
  final deepl = _Online(prefix: 'DeepL');
  final deepLKeys = <String>[];
  final sessions = <ReaderTranslationSession>[];
  bool current = true;
  ReaderTranslationSession session({
    TranslationSettingsStore? settings,
    void Function(TranslationOcrKey, List<TranslationBlock>)? onRecognized,
  }) {
    final session = ReaderTranslationSession(
      request: ReaderTranslationRequest(
        documentId: const DocumentId('book-a'),
        pageId: const PageId('page-a'),
        pageIndex: 2,
        quarterTurns: 0,
        region: NormalizedRect(0, 0, 1, 1),
        wholePage: true,
        readPage: () async => Uint8List.fromList([1, 2, 3]),
        revealRegion: (_) async {},
        isCurrent: () => current,
      ),
      store: store,
      onRecognized: onRecognized,
      settings: settings ?? TranslationSettingsStore(),
      ocr: ocr,
      apple: apple,
      credentials: credentials,
      onlineFactory: (_, _) => online,
      deeplFactory: (_, key) {
        deepLKeys.add(key);
        return deepl;
      },
    );
    sessions.add(session);
    return session;
  }

  Future<void> dispose() async {
    for (final session in sessions) {
      session.dispose();
    }
    await data?.dispose();
    database.dispose();
  }
}
