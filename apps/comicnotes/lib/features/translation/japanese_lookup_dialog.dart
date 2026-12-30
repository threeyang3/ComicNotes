import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'translation_settings.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef JapanesePhraseTranslate =
    Future<String> Function(String text, TranslationCancellation cancellation);
typedef JapanesePhraseExplain =
    Future<JapanesePhraseExplanation> Function(
      JapaneseLookupRequest request,
      TranslationCancellation cancellation,
    );
typedef SaveJapaneseVocabulary =
    FutureOr<String> Function(
      JapaneseLookupRequest request,
      JapanesePhraseExplanation explanation,
    );
typedef JapanesePhraseSaveNote =
    FutureOr<bool> Function(
      JapaneseLookupRequest request,
      JapanesePhraseExplanation explanation,
    );

Future<void> showJapaneseLookupDialog(
  BuildContext context, {
  required String text,
  String contextText = '',
  JapanesePhraseTranslate? translate,
  JapanesePhraseTranslate? translateDeepL,
  JapanesePhraseTranslate? translateAi,
  JapanesePhraseExplain? explain,
  required SaveJapaneseVocabulary onSave,
  JapanesePhraseSaveNote? onSaveNote,
  ReadingTranslationProvider Function()? preferredProvider,
  String? Function()? settingsWarning,
  Future<void> Function()? onConfigureAi,
  Future<void> Function()? onConfigureDeepL,
  bool Function()? isAiConfigured,
  Future<void> Function(TranslationCancellation)? prepareTranslation,
  bool addOnly = false,
  bool allowParagraph = false,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (_) => JapaneseLookupDialog(
      text: text,
      contextText: contextText,
      translate: translate,
      translateDeepL: translateDeepL,
      translateAi: translateAi,
      explain: explain,
      onSave: onSave,
      onSaveNote: onSaveNote,
      preferredProvider: preferredProvider,
      settingsWarning: settingsWarning,
      onConfigureAi: onConfigureAi,
      onConfigureDeepL: onConfigureDeepL,
      isAiConfigured: isAiConfigured,
      prepareTranslation: prepareTranslation,
      addOnly: addOnly,
      allowParagraph: allowParagraph,
    ),
  );
  await navigator.push(route);
  await route.completed;
}

/// One explicit phrase operation. Changing either input or closing the dialog
/// cancels the active request and prevents its late result from being adopted.
class JapaneseLookupDialog extends StatefulWidget {
  const JapaneseLookupDialog({
    super.key,
    required this.text,
    this.contextText = '',
    this.translate,
    this.translateDeepL,
    this.translateAi,
    this.explain,
    required this.onSave,
    this.onSaveNote,
    this.preferredProvider,
    this.settingsWarning,
    this.onConfigureAi,
    this.onConfigureDeepL,
    this.isAiConfigured,
    this.prepareTranslation,
    this.addOnly = false,
    this.allowParagraph = false,
  });

  final String text;
  final String contextText;
  final JapanesePhraseTranslate? translate;
  final JapanesePhraseTranslate? translateDeepL;
  final JapanesePhraseTranslate? translateAi;
  final JapanesePhraseExplain? explain;
  final SaveJapaneseVocabulary onSave;
  final JapanesePhraseSaveNote? onSaveNote;
  final ReadingTranslationProvider Function()? preferredProvider;
  final String? Function()? settingsWarning;
  final Future<void> Function()? onConfigureAi;
  final Future<void> Function()? onConfigureDeepL;
  final bool Function()? isAiConfigured;
  final Future<void> Function(TranslationCancellation)? prepareTranslation;
  final bool addOnly;
  final bool allowParagraph;

  @override
  State<JapaneseLookupDialog> createState() => _JapaneseLookupDialogState();
}

class _JapaneseLookupDialogState extends State<JapaneseLookupDialog> {
  late final _term = TextEditingController(text: widget.text);
  late final _context = TextEditingController(text: widget.contextText);
  final _translation = TextEditingController();
  final _reading = TextEditingController();
  final _dictionaryForm = TextEditingController();
  final _partOfSpeech = TextEditingController();
  final _explanation = TextEditingController();
  final _example = TextEditingController();
  final _notes = TextEditingController();
  TranslationCancellation? _cancellation;
  int _generation = 0;
  bool _busy = false;
  bool _saving = false;
  bool _notesEdited = false;
  String? _status;
  String? _error;

  List<TextEditingController> get _resultControllers => [
    _translation,
    _reading,
    _dictionaryForm,
    _partOfSpeech,
    _explanation,
    _example,
    _notes,
  ];

  final _detailsController = ExpansibleController();

  @override
  void dispose() {
    _generation++;
    _cancellation?.cancel();
    _detailsController.dispose();
    _term.dispose();
    _context.dispose();
    for (final controller in _resultControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _cancel({String? status}) {
    _generation++;
    _cancellation?.cancel();
    _cancellation = null;
    if (mounted) {
      setState(() {
        _busy = false;
        _status = status;
      });
    }
  }

  void _inputChanged(String _) {
    _cancel();
    setState(() {
      _error = null;
      if (_resultControllers.any((controller) => controller.text.isNotEmpty)) {
        for (final controller in _resultControllers) {
          // Source corrections invalidate generated study results. A reader's
          // personal notes remain their work and must not disappear with them.
          if (controller == _notes && _notesEdited) continue;
          controller.clear();
        }
        _status = _notesEdited
            ? tr('词句或上下文已修改，请重新查询；已保留个人笔记，请核对。')
            : tr('词句或上下文已修改，请重新查询。');
      }
    });
  }

  int get _selectionLimit => widget.allowParagraph
      ? JapaneseLookupRequest.maximumTranslationCharacters
      : JapaneseLookupRequest.maximumTextCharacters;

  JapaneseLookupRequest? _request({int? maximumCharacters}) {
    final text = _term.text.trim();
    final contextText = _context.text.trim();
    final limit = maximumCharacters ?? _selectionLimit;
    if (text.isEmpty || text.length > limit || contextText.length > 8000) {
      setState(() {
        _status = null;
        _error = trf('原文请输入 1–{limit} 个字符，上下文最多 8000 个字符。已保留完整原文，请缩小选区或手动修改。', {
          'limit': limit,
        });
      });
      return null;
    }
    return JapaneseLookupRequest(text: text, context: contextText);
  }

  Future<void> _run(
    Future<JapanesePhraseExplanation?> Function(
      JapaneseLookupRequest,
      TranslationCancellation,
    )
    operation, {
    required String progress,
    required String completed,
    bool translationOnly = false,
    bool requireRequest = true,
    int? maximumCharacters,
  }) async {
    if (_busy || _saving) return;
    final request = requireRequest
        ? _request(maximumCharacters: maximumCharacters)
        : const JapaneseLookupRequest(text: '');
    if (request == null) return;
    final generation = ++_generation;
    final token = TranslationCancellation();
    _cancellation = token;
    setState(() {
      _busy = true;
      _status = progress;
      _error = null;
    });
    try {
      final result = await Future.any([
        operation(request, token),
        token.whenCancelled.then<JapanesePhraseExplanation?>(
          (_) => throw TranslationCancelled(),
        ),
      ]);
      if (!mounted || generation != _generation || token.isCancelled) return;
      if (result != null) {
        _translation.text = result.translation;
        if (!translationOnly) {
          _reading.text = result.reading;
          _dictionaryForm.text = result.dictionaryForm;
          _partOfSpeech.text = result.partOfSpeech;
          _explanation.text = result.explanation;
          _example.text = result.example;
          if (!_notesEdited) _notes.text = result.notes;
          if (result.explanation.isNotEmpty) {
            _detailsController.expand();
          }
        }
      }
      setState(() => _status = completed);
    } on TranslationCancelled {
      if (mounted && generation == _generation) {
        setState(() => _status = tr('本次查询已取消。'));
      }
    } on TranslationFailure catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _status = null;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _status = null;
          _error = tr('查询未完成，请检查设置后重试。');
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _busy = false;
          _cancellation = null;
        });
      }
    }
  }

  Future<void> _configure() async {
    if (_busy || _saving || widget.onConfigureAi == null) return;
    try {
      await widget.onConfigureAi!();
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = tr('未能打开 AI 设置，请重试。'));
    }
  }

  Future<void> _configureDeepL() async {
    if (_busy || _saving || widget.onConfigureDeepL == null) return;
    try {
      await widget.onConfigureDeepL!();
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = tr('未能打开 DeepL 设置，请重试。'));
    }
  }

  Future<void> _save() async {
    if (_busy || _saving) return;
    final request = _request(
      maximumCharacters: widget.allowParagraph ? 2000 : _selectionLimit,
    );
    if (request == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final message = await widget.onSave(request, _editedResult);
      if (mounted) setState(() => _status = message);
    } on TranslationFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr('生词未能保存，请重试。'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  JapanesePhraseExplanation get _editedResult => JapanesePhraseExplanation(
    translation: _translation.text.trim(),
    reading: _reading.text.trim(),
    dictionaryForm: _dictionaryForm.text.trim(),
    partOfSpeech: _partOfSpeech.text.trim(),
    explanation: _explanation.text.trim(),
    example: _example.text.trim(),
    notes: _notes.text.trim(),
  );

  Future<void> _saveNote() async {
    if (_busy || _saving || widget.onSaveNote == null) return;
    final request = _request();
    if (request == null) return;
    setState(() {
      _saving = true;
      _status = null;
      _error = null;
    });
    try {
      final saved = await widget.onSaveNote!(request, _editedResult);
      if (mounted) {
        setState(
          () => _status = saved ? tr('已保存到文字笔记。') : tr('已取消保存，查询结果仍保留。'),
        );
      }
    } on TranslationFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr('文字笔记未能保存，查询结果仍保留，请重试。'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _translationButton({
    required ReadingTranslationProvider provider,
    required String key,
    required String label,
    required JapanesePhraseTranslate? translate,
  }) {
    final VoidCallback? onPressed = _busy || _saving || translate == null
        ? null
        : () => unawaited(
            _run(
              (request, token) async => JapanesePhraseExplanation(
                translation: await translate(request.text, token),
              ),
              progress: trf('正在使用{label}…', {'label': label}),
              completed: trf('{label}已完成，可修改后保存。', {'label': label}),
              translationOnly: true,
            ),
          );
    if (widget.preferredProvider?.call() == provider) {
      return FilledButton(
        key: ValueKey(key),
        onPressed: onPressed,
        child: Text(label),
      );
    }
    return OutlinedButton(
      key: ValueKey(key),
      onPressed: onPressed,
      child: Text(label),
    );
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    int maxLines = 3,
    int? maxLength,
    ValueChanged<String>? onChanged,
    bool allowDuringQuery = false,
    Widget? suffixIcon,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      // Source edits cancel the request. Result fields stay read-only while a
      // reply is pending, so a late reply cannot overwrite a manual edit.
      enabled: !_saving && (allowDuringQuery || !_busy),
      minLines: 1,
      maxLines: maxLines,
      maxLength: maxLength,
      // The input may arrive from a native EPUB selection. Preserve it even
      // when oversized, and explain the limit before sending or saving it.
      maxLengthEnforcement: allowDuringQuery ? MaxLengthEnforcement.none : null,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        alignLabelWithHint: true,
        suffixIcon: suffixIcon,
      ),
      onChanged: onChanged,
    ),
  );

  Future<void> _copyTranslation() async {
    final text = _translation.text.trim();
    if (text.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('已复制译文'), kind: CNNoticeKind.success),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = tr('未能复制，请重试。'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final aiConfigured =
        widget.isAiConfigured?.call() ?? widget.explain != null;
    final palette = CNPalette.of(context);
    final preferred = widget.preferredProvider?.call();
    final translations = [
      if (hasNativeReadingTranslation)
        (
          provider: ReadingTranslationProvider.apple,
          key: 'japanese-ordinary-translate',
          label: usesGoogleReadingTranslation ? tr('用 Google 翻译') : tr('普通翻译'),
          callback: widget.translate,
        ),
      if (widget.translateDeepL != null)
        (
          provider: ReadingTranslationProvider.deepl,
          key: 'japanese-deepl-translate',
          label: tr('DeepL 翻译'),
          callback: widget.translateDeepL,
        ),
      if (widget.translateAi != null)
        (
          provider: ReadingTranslationProvider.online,
          key: 'japanese-ai-translate',
          label: tr('AI 翻译'),
          callback: widget.translateAi,
        ),
    ];
    if (preferred != null) {
      translations.sort((a, b) {
        if (a.provider == b.provider) return 0;
        if (a.provider == preferred) return -1;
        if (b.provider == preferred) return 1;
        return a.provider.index.compareTo(b.provider.index);
      });
    }
    return PopScope(
      canPop: !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel();
      },
      child: CNDialog(
        title: Text(
          widget.addOnly
              ? tr('收藏日语词句')
              : widget.allowParagraph
              ? tr('日语阅读辅助')
              : tr('日语词句查询'),
        ),
        maxWidth: 700,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.settingsWarning?.call() case final warning?)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  warning,
                  key: const ValueKey('japanese-settings-warning'),
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            Text(
              tr('日文 → 简体中文'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
            Text(
              trf('{Google}DeepL 和 AI 翻译仅发送这里的原文；AI 讲解会发送原文和上下文。均由你点击后执行。', {
                'Google': !hasNativeReadingTranslation
                    ? ''
                    : usesGoogleReadingTranslation
                    ? tr('普通翻译由 Google 在本机完成。')
                    : tr('普通翻译使用系统服务。'),
              }),
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
            if (preferred != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  trf('沿用默认翻译：{AI}。也可单次选用其他服务。', {
                    'AI': switch (preferred) {
                      ReadingTranslationProvider.apple =>
                        usesGoogleReadingTranslation
                            ? localTranslationName
                            : tr('系统普通翻译'),
                      ReadingTranslationProvider.deepl => 'DeepL',
                      ReadingTranslationProvider.online => tr('AI 服务'),
                    },
                  }),
                  key: const ValueKey('japanese-preferred-provider'),
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              ),
            const SizedBox(height: 12),
            _field(
              'japanese-query-term',
              widget.allowParagraph ? tr('日语原文（词句或段落）') : tr('日语词句'),
              _term,
              maxLines: widget.allowParagraph ? 6 : 3,
              maxLength: _selectionLimit,
              onChanged: _inputChanged,
              allowDuringQuery: true,
            ),
            if (widget.allowParagraph)
              Text(
                trf('段落翻译最多 8192 字；AI 词句讲解最多 1000 字；生词本最多 2000 字。{null}', {
                  'null': widget.onSaveNote == null ? '' : tr('较长段落可存为文字笔记。'),
                }),
                key: const ValueKey('japanese-selection-limits'),
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(tr('上下文（可编辑或清空）')),
              subtitle: Text(
                _context.text.isEmpty ? tr('未附带上下文') : tr('包含所选文字附近的上下文'),
                style: const TextStyle(fontSize: 12),
              ),
              children: [
                _field(
                  'japanese-query-context',
                  tr('上下文'),
                  _context,
                  maxLines: 6,
                  maxLength: 8000,
                  onChanged: _inputChanged,
                  allowDuringQuery: true,
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final action in translations)
                  _translationButton(
                    provider: action.provider,
                    key: action.key,
                    label: action.label,
                    translate: action.callback,
                  ),
                OutlinedButton(
                  key: const ValueKey('japanese-ai-explain'),
                  onPressed: _busy || _saving || widget.explain == null
                      ? null
                      : () => unawaited(
                          _run(
                            widget.explain!,
                            progress: tr('正在生成 AI 讲解…'),
                            completed: tr('AI 讲解供学习参考；请结合原文语境核对读音和含义。'),
                            maximumCharacters:
                                JapaneseLookupRequest.maximumTextCharacters,
                          ),
                        ),
                  child: Text(tr('AI 讲解')),
                ),
                if (widget.onConfigureAi != null)
                  TextButton(
                    onPressed: _busy || _saving ? null : _configure,
                    child: Text(
                      aiConfigured ? tr('AI 设置与提示词') : tr('配置 AI 服务'),
                    ),
                  ),
                if (widget.onConfigureDeepL != null)
                  TextButton(
                    onPressed: _busy || _saving ? null : _configureDeepL,
                    child: Text(tr('DeepL 设置')),
                  ),
                if (hasNativeReadingTranslation &&
                    widget.prepareTranslation != null)
                  TextButton(
                    onPressed: _busy || _saving
                        ? null
                        : () => unawaited(
                            _run(
                              (_, token) async {
                                await widget.prepareTranslation!(token);
                                return null;
                              },
                              requireRequest: false,
                              progress: usesGoogleReadingTranslation
                                  ? tr('正在下载本机翻译语言包…')
                                  : tr('正在准备系统语言资源…'),
                              completed: usesGoogleReadingTranslation
                                  ? tr('本机翻译语言包已就绪，请点击 Google 翻译。')
                                  : tr('系统语言资源已准备，请点击普通翻译。'),
                            ),
                          ),
                    child: Text(prepareTranslationLabel),
                  ),
                if (_busy)
                  TextButton(
                    onPressed: () => _cancel(status: tr('本次查询已取消。')),
                    child: Text(tr('取消查询')),
                  ),
              ],
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: LinearProgressIndicator(),
              ),
            if (_status != null || _error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  _error ?? _status!,
                  key: const ValueKey('japanese-query-status'),
                  style: TextStyle(
                    fontSize: 12,
                    color: _error != null
                        ? Theme.of(context).colorScheme.error
                        : palette.textSecondary,
                  ),
                ),
              ),
            const SizedBox(height: 10),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _translation,
              builder: (_, value, _) => _field(
                'japanese-query-translation',
                tr('释义 / 译文'),
                _translation,
                maxLength: 16000,
                suffixIcon: value.text.trim().isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('复制译文'),
                        onPressed: _copyTranslation,
                        icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
                      ),
              ),
            ),
            _field(
              'japanese-query-reading',
              tr('读音（假名）'),
              _reading,
              maxLength: 4000,
            ),
            ExpansionTile(
              controller: _detailsController,
              tilePadding: EdgeInsets.zero,
              title: Text(tr('原形、词性与讲解')),
              children: [
                _field(
                  'japanese-query-dictionary-form',
                  tr('辞书形 / 原形'),
                  _dictionaryForm,
                  maxLength: 4000,
                ),
                _field(
                  'japanese-query-part-of-speech',
                  tr('词性 / 表达类型'),
                  _partOfSpeech,
                  maxLength: 1000,
                ),
                _field(
                  'japanese-query-explanation',
                  tr('用法与语法讲解'),
                  _explanation,
                  maxLines: 8,
                  maxLength: 16000,
                ),
                _field(
                  'japanese-query-example',
                  tr('例句'),
                  _example,
                  maxLines: 6,
                  maxLength: 8000,
                ),
              ],
            ),
            _field(
              'japanese-query-notes',
              tr('补充说明 / 我的笔记'),
              _notes,
              maxLines: 5,
              maxLength: 16000,
              onChanged: (_) => _notesEdited = true,
            ),
            Text(
              tr('可以直接收藏原文，稍后在生词本补充。重复收藏会保留原有释义和笔记。'),
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving
                ? null
                : () {
                    _cancel();
                    Navigator.of(context).pop();
                  },
            child: Text(tr('关闭')),
          ),
          if (widget.onSaveNote != null)
            OutlinedButton(
              key: const ValueKey('japanese-query-save-note'),
              onPressed: _busy || _saving ? null : _saveNote,
              child: Text(tr('存为文字笔记')),
            ),
          FilledButton(
            key: const ValueKey('japanese-query-save'),
            onPressed: _busy || _saving ? null : _save,
            child: Text(_saving ? tr('正在保存…') : tr('加入生词本')),
          ),
        ],
      ),
    );
  }
}
