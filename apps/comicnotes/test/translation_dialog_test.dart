import 'package:comicnotes/features/translation/translation_dialog.dart';
import 'package:comicnotes/features/translation/translation_session.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes/features/translation/japanese_text_selection.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'Android shows one missing-resource prompt and its download action',
    (tester) async {
      const status = NativeTranslationAvailability.onDevice(
        status: NativeTranslationStatus.supported,
        android: true,
      );
      final session = _DialogSession()
        ..stage = ReaderTranslationStage.unavailable
        ..appleAvailability = status
        ..message = status.message;
      await _open(tester, session, platform: TargetPlatform.android);
      expect(find.text(status.message), findsOneWidget);
      expect(find.text('下载本机翻译语言包'), findsOneWidget);
      expect(find.text('用 Google 翻译'), findsOneWidget);
      expect(find.text('准备系统语言资源'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final failure in ['storage', 'stale']) {
    testWidgets(
      '$failure correction save keeps the editor and its complete draft',
      (tester) async {
        final session = _DialogSession();
        await _open(tester, session);
        await tester.tap(find.text('修订').first);
        await tester.pumpAndSettle();
        final input = find.byKey(
          const ValueKey('translation-correction-input'),
        );
        await tester.enterText(input, '保存失败时仍然保留的完整草稿');
        if (failure == 'storage') {
          session.correctionSaveError = StateError('disk unavailable');
        } else {
          session.correctionRevision++;
          session.notifyListeners();
          await tester.pump();
        }
        await tester.tap(find.text('保存修订'));
        await tester.pumpAndSettle();
        expect(input, findsOneWidget);
        expect(
          tester.widget<TextField>(input).controller!.text,
          '保存失败时仍然保留的完整草稿',
        );
        expect(session.sourceEdits, isEmpty);
        if (failure == 'storage') {
          session.correctionSaveError = null;
          await tester.tap(find.text('保存修订'));
          await tester.pumpAndSettle();
          expect(input, findsNothing);
          expect(session.sourceEdits, [('block-a', '保存失败时仍然保留的完整草稿')]);
        } else {
          expect(find.textContaining('当前草稿仍保留'), findsOneWidget);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('stale reset keeps manual text and the editor open', (
    tester,
  ) async {
    final session = _DialogSession();
    await _open(tester, session);
    await tester.tap(find.text('修订').last);
    await tester.pumpAndSettle();
    session.correctionRevision++;
    await tester.tap(find.text('恢复机器译文'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('translation-correction-input')),
      findsOneWidget,
    );
    expect(find.textContaining('当前草稿仍保留'), findsOneWidget);
    expect(session.entries.single.translationCorrection, '人工译文');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'DeepL is selected and configured independently before translating',
    (tester) async {
      final session = _DialogSession();
      final initial = session.config;
      await _open(tester, session);
      await tester.tap(find.text('Apple 系统翻译（本机）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DeepL（在线文本翻译）').last);
      await tester.pumpAndSettle();
      expect(session.config.provider, ReadingTranslationProvider.deepl);
      expect(session.translations, isEmpty);
      expect(find.text('准备系统语言资源'), findsNothing);
      await _auxiliaryAction(tester, 'DeepL 设置…');
      expect(find.text('DeepL 翻译设置'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('translation-online-key')),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const ValueKey('translation-deepl-key')),
        'test-deepl-only',
      );
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(session.deepLConfigurationWrites, 1);
      expect(session.configurationWrites, 0);
      expect(session.config.provider, ReadingTranslationProvider.deepl);
      expect(session.config.endpoint, initial.endpoint);
      expect(session.config.translationPrompt, initial.translationPrompt);
      expect(session.translations, isEmpty);
      await tester.tap(find.text('翻译'));
      await tester.pump();
      expect(session.translations, [(null, false)]);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      'auxiliary panel keeps secondary actions tucked away in a short ${platform.name} window',
      (tester) async {
        final session = _DialogSession();
        await _open(
          tester,
          session,
          width: 520,
          height: 420,
          platform: platform,
        );
        expect(find.text('AI 服务与提示词…'), findsNothing);
        expect(find.text('生词本…'), findsNothing);
        expect(find.text('重新识别'), findsNothing);
        expect(find.text('关闭').hitTestable(), findsOneWidget);
        expect(find.text('翻译').hitTestable(), findsOneWidget);
        expect(find.text('继续框选').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('阅读辅助操作'));
        await tester.pumpAndSettle();
        expect(find.text('AI 服务与提示词…'), findsOneWidget);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(session.translations, isEmpty);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final processing in [false, true]) {
    testWidgets(
      'continue selection closes the ${processing ? 'busy' : 'ready'} panel before returning to the reader',
      (tester) async {
        final session = _DialogSession()
          ..busy = processing
          ..stage = processing
              ? ReaderTranslationStage.recognizing
              : ReaderTranslationStage.ready;
        var returned = false;
        NormalizedRect? location;
        await _open(
          tester,
          session,
          onResult: (value) {
            returned = true;
            location = value;
            expect(session.disposed, isTrue);
          },
        );
        await tester.tap(
          find.byKey(const ValueKey('translation-continue-selection')),
        );
        await tester.pump();
        expect(session.nextSelections, 1);
        expect(session.continuedBeforeDispose, isTrue);
        expect(session.cancels, greaterThan(0));
        expect(returned, isFalse);
        await tester.pumpAndSettle();
        expect(returned, isTrue);
        expect(location, isNull);
        expect(session.disposed, isTrue);
        expect(session.starts, 1);
        expect(session.translations, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('continue selection is absent without a reader continuation', (
    tester,
  ) async {
    final session = _DialogSession(canContinue: false);
    await _open(tester, session);
    expect(find.text('继续框选'), findsNothing);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(session.nextSelections, 0);
  });

  testWidgets('a stale source cannot request another selection', (
    tester,
  ) async {
    final session = _DialogSession();
    await _open(tester, session);
    session.sourceCurrent = false;
    session.notifyListeners();
    await tester.pump();
    final button = find.byKey(const ValueKey('translation-continue-selection'));
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    await tester.tap(button);
    expect(session.nextSelections, 0);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'reader selection reaches query and durable vocabulary without auto translation',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final vocabulary = SqliteVocabularyStore(database);
      final session = _DialogSession(vocabulary: vocabulary);
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _open(tester, session);
      final source = find.descendant(
        of: find.byType(JapaneseSelectableText),
        matching: find.byType(SelectableText),
      );
      await tester.tap(source);
      final editable = tester.state<EditableTextState>(
        find.descendant(of: source, matching: find.byType(EditableText)),
      );
      editable.userUpdateTextEditingValue(
        editable.textEditingValue.copyWith(
          selection: const TextSelection(baseOffset: 2, extentOffset: 4),
        ),
        SelectionChangedCause.keyboard,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('japanese-selected-copy')));
      await tester.pump();
      expect(copied, ['にち']);
      await tester.tap(find.byKey(const ValueKey('japanese-lookup')));
      await tester.pumpAndSettle();
      expect(find.text('日语词句查询'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('japanese-query-term')),
            )
            .controller!
            .text,
        'にち',
      );
      expect(session.translations, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-translation')),
        '先保存，稍后核对',
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      final saved = vocabulary.list().single;
      expect(saved.term, 'にち');
      expect(saved.context, 'こんにちは');
      expect(saved.translation, '先保存，稍后核对');
      expect(saved.documentId, session.request.documentId.value);
      expect(saved.pageId, session.request.pageId.value);
      expect(saved.pageIndex, 3);
      expect(
        saved.region!.toJson(),
        session.entries.single.block.region.toJson(),
      );
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      await _auxiliaryAction(tester, '生词本…');
      await tester.pumpAndSettle();
      expect(find.text('日语生词本'), findsOneWidget);
      expect(find.text('にち'), findsOneWidget);
      expect(session.translations, isEmpty);
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'manual text stays primary, is copied and survives retranslation',
    (tester) async {
      final session = _DialogSession();
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _open(tester, session);
      expect(session.starts, 1);
      expect(session.translations, isEmpty);
      expect(find.text('第 4 页 · 框选区域 · 日文 → 简体中文'), findsOneWidget);
      expect(_selectable('人工译文'), findsOneWidget);
      expect(_selectable('机器译文'), findsOneWidget);
      expect(find.text('机器译文（供对照）'), findsOneWidget);
      await tester.tap(find.byTooltip('复制中文 · 人工译文'));
      await tester.pump();
      expect(copied, ['人工译文']);
      await tester.tap(find.text('重译此条'));
      await tester.pump();
      expect(session.translations, [('block-a', true)]);
      expect(_selectable('人工译文'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(session.disposed, isTrue);
    },
  );

  testWidgets('source correction is saved without sending a translation', (
    tester,
  ) async {
    final session = _DialogSession();
    await _open(tester, session);
    await tester.tap(find.text('修订').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('translation-correction-input')),
      'こんばんは',
    );
    await tester.tap(find.text('保存修订'));
    await tester.pumpAndSettle();
    expect(session.sourceEdits, [('block-a', 'こんばんは')]);
    expect(session.translations, isEmpty);
    expect(_selectable('こんばんは'), findsOneWidget);
    expect(find.text('原文已修改，请核对人工译文；重译结果显示在下方。'), findsOneWidget);
    expect(_selectable('人工译文'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'online configuration obscures keys and waits for explicit translate',
    (tester) async {
      final session = _DialogSession(online: true);
      await _open(tester, session);
      await _auxiliaryAction(tester, 'AI 服务与提示词…');
      await tester.pumpAndSettle();
      final key = tester.widget<TextField>(
        find.byKey(const ValueKey('translation-online-key')),
      );
      expect(key.obscureText, isTrue);
      expect(key.controller!.text, isEmpty);
      expect(find.text('已保存密钥；留空保留，填写则替换。'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('translation-online-model')),
        'new-test-model',
      );
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(session.configurationWrites, 1);
      expect(session.lastDeleteKey, isFalse);
      expect(session.lastApiKey, isNull);
      expect(session.config.model, 'new-test-model');
      expect(session.translations, isEmpty);
      await tester.tap(find.text('翻译'));
      await tester.pump();
      expect(session.translations, [(null, false)]);
      await _auxiliaryAction(tester, 'AI 服务与提示词…');
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除已保存密钥'));
      await tester.pumpAndSettle();
      expect(session.configurationWrites, 2);
      expect(session.lastDeleteKey, isTrue);
      expect(session.config.model, 'new-test-model');
      expect(
        find.byKey(const ValueKey('translation-online-key')),
        findsOneWidget,
      );
      expect(find.text('删除已保存密钥'), findsNothing);
      expect(session.translations, [(null, false)]);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('locate closes the panel and returns the original source box', (
    tester,
  ) async {
    final session = _DialogSession();
    NormalizedRect? result;
    await _open(tester, session, onResult: (value) => result = value);
    await tester.tap(find.text('定位原文'));
    await tester.pumpAndSettle();
    expect(result, session.entries.single.block.region);
    expect(session.disposed, isTrue);
    expect(session.cancels, greaterThan(0));
    expect(session.reveals, 0);
  });

  testWidgets('busy translation can be closed and cancelled', (tester) async {
    final session = _DialogSession()
      ..busy = true
      ..stage = ReaderTranslationStage.recognizing;
    await _open(tester, session);
    expect(find.text('取消任务'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(session.cancels, greaterThan(0));
    expect(session.disposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('comparison stacks at narrow widths without an overflow', (
    tester,
  ) async {
    final session = _DialogSession();
    await _open(tester, session, width: 620);
    final source = tester.getTopLeft(_selectable('こんにちは'));
    final translated = tester.getTopLeft(_selectable('人工译文'));
    expect(translated.dy, greaterThan(source.dy));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'historical saved results remain readable but cannot be edited',
    (tester) async {
      final session = _DialogSession(historical: true)
        ..stage = ReaderTranslationStage.unavailable
        ..message = '当前系统不支持日文识别，下面是以前保存的结果。';
      await _open(tester, session);
      expect(find.text('以前保存的结果'), findsOneWidget);
      expect(_selectable('こんにちは'), findsOneWidget);
      expect(_selectable('人工译文'), findsOneWidget);
      expect(find.text('以前保存的机器译文'), findsOneWidget);
      final edits = tester.widgetList<TextButton>(
        find.widgetWithText(TextButton, '修订'),
      );
      expect(edits, hasLength(2));
      for (final button in edits) {
        expect(button.onPressed, isNull);
      }
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '重译此条'))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '翻译'))
            .onPressed,
        isNull,
      );
      final copies = tester.widgetList<IconButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              (widget.tooltip?.startsWith('复制') ?? false),
        ),
      );
      expect(copies, hasLength(2));
      expect(copies.every((button) => button.onPressed != null), isTrue);
      await tester.tap(find.text('定位原文'));
      await tester.pumpAndSettle();
      expect(session.disposed, isTrue);
      expect(session.translations, isEmpty);
      expect(session.sourceEdits, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Finder _selectable(String value) => find.byWidgetPredicate(
  (widget) => widget is SelectableText && widget.data == value,
);

Future<void> _auxiliaryAction(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('阅读辅助操作'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  _DialogSession session, {
  double width = 1200,
  double height = 940,
  TargetPlatform? platform,
  ValueChanged<NormalizedRect?>? onResult,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.light().copyWith(platform: platform),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final value = await showReaderTranslationDialog(context, session);
              onResult?.call(value);
            },
            child: const Text('打开翻译'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开翻译'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

class _DialogSession extends ChangeNotifier
    implements ReaderTranslationSession {
  _DialogSession({
    bool online = false,
    bool historical = false,
    this.vocabulary,
    this.canContinue = true,
  }) {
    settings.save(
      TranslationSettings(
        provider: online
            ? ReadingTranslationProvider.online
            : ReadingTranslationProvider.apple,
        endpoint: online
            ? 'https://translator.example/v1/chat/completions'
            : '',
        model: online ? 'test-model' : '',
      ),
    );
    final sourceDigest = translationDigest('こんにちは');
    entries = [
      TranslationEntry(
        block: TranslationBlock(
          id: 'block-a',
          text: 'こんにちは',
          region: NormalizedRect(.1, .2, .4, .6),
        ),
        machineTranslation: MachineTranslation(
          text: '机器译文',
          sourceDigest: sourceDigest,
          engineKey: 'test',
        ),
        translationCorrection: '人工译文',
        correctionSourceDigest: sourceDigest,
        historicalResult: historical,
      ),
    ];
  }

  int starts = 0;
  int cancels = 0;
  int reveals = 0;
  int nextSelections = 0;
  bool continuedBeforeDispose = false;
  bool sourceCurrent = true;
  bool disposed = false;
  final bool canContinue;
  int configurationWrites = 0;
  int deepLConfigurationWrites = 0;
  String? lastApiKey;
  bool lastDeleteKey = false;
  bool savedKey = true;
  @override
  final SqliteVocabularyStore? vocabulary;
  @override
  final credentials = const KeychainCredentialStore();
  final translations = <(String?, bool)>[];
  final sourceEdits = <(String, String?)>[];
  int correctionRevision = 0;
  Object? correctionSaveError;
  @override
  String? get pageDigest => null;
  @override
  String? correctionToken(String blockId) => '$correctionRevision';
  @override
  bool correctionHasConflict(String blockId) => false;
  @override
  void editCorrection(
    String blockId,
    String? text, {
    required bool source,
    String? expectedToken,
  }) {
    if (correctionSaveError case final error?) throw error;
    if (expectedToken != correctionToken(blockId)) {
      throw PersonalDataConflictException();
    }
    if (source) {
      editSource(blockId, text);
    } else {
      editTranslation(blockId, text);
    }
  }

  @override
  final settings = TranslationSettingsStore();
  @override
  TranslationSettings get config => settings.value;
  @override
  late final request = ReaderTranslationRequest(
    documentId: const DocumentId('translation-ui-document'),
    pageId: const PageId('translation-ui-page'),
    pageIndex: 3,
    quarterTurns: 0,
    region: NormalizedRect(.1, .1, .9, .9),
    wholePage: false,
    readPage: () async => Uint8List(0),
    revealRegion: (_) async {
      reveals++;
    },
    isCurrent: () => !disposed && sourceCurrent,
    requestNextSelection: canContinue
        ? () {
            nextSelections++;
            continuedBeforeDispose = !disposed;
          }
        : null,
  );
  @override
  late List<TranslationEntry> entries;
  @override
  bool busy = false;
  @override
  ReaderTranslationStage stage = ReaderTranslationStage.ready;
  @override
  String? message;
  @override
  String? progress;
  @override
  bool ocrCacheHit = false;
  @override
  NativeTranslationAvailability? appleAvailability =
      const NativeTranslationAvailability(
        status: NativeTranslationStatus.installed,
        message: '日文与简体中文语言资源已准备。',
      );

  @override
  Future<void> start({bool forceOcr = false}) async {
    starts++;
  }

  @override
  Future<void> translate({String? blockId, bool force = false}) async {
    translations.add((blockId, force));
    notifyListeners();
  }

  @override
  Future<void> prepareApple() async {}
  @override
  void cancel() {
    cancels++;
    busy = false;
  }

  @override
  void selectProvider(ReadingTranslationProvider provider) {
    settings.save(config.copyWith(provider: provider));
    notifyListeners();
  }

  @override
  void editSource(String blockId, String? text) {
    sourceEdits.add((blockId, text));
    final previous = entries.single;
    entries = [
      TranslationEntry(
        block: previous.block,
        sourceCorrection: text,
        sourceRevision: previous.sourceRevision + 1,
        machineTranslation: previous.machineTranslation,
        translationCorrection: previous.translationCorrection,
        correctionSourceDigest: previous.correctionSourceDigest,
      ),
    ];
    notifyListeners();
  }

  @override
  void editTranslation(String blockId, String? text) {}
  @override
  void clearMachineCaches() {}
  @override
  Future<bool> hasSavedOnlineKey() async => savedKey;
  @override
  Future<bool> hasSavedDeepLKey({String? endpoint}) async => false;
  @override
  Future<void> configureDeepL({
    required String endpoint,
    String? apiKey,
    bool deleteKey = false,
  }) async {
    deepLConfigurationWrites++;
    if (!deleteKey) settings.save(config.copyWith(deeplEndpoint: endpoint));
    notifyListeners();
  }

  @override
  Future<void> configureOnline({
    required String endpoint,
    required String model,
    String? apiKey,
    bool deleteKey = false,
    String? translationPrompt,
    String? explanationPrompt,
  }) async {
    configurationWrites++;
    lastApiKey = apiKey;
    lastDeleteKey = deleteKey;
    if (deleteKey) {
      savedKey = false;
      return;
    }
    settings.save(
      config.copyWith(
        endpoint: endpoint,
        model: model,
        translationPrompt: translationPrompt,
        explanationPrompt: explanationPrompt,
      ),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    disposed = true;
    cancels++;
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
