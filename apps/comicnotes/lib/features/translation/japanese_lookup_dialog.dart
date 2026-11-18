import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';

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

Future<void> showJapaneseLookupDialog(
  BuildContext context, {
  required String text,
  String contextText = '',
  JapanesePhraseTranslate? translate,
  JapanesePhraseTranslate? translateDeepL,
  JapanesePhraseExplain? explain,
  required SaveJapaneseVocabulary onSave,
  Future<void> Function()? onConfigureAi,
  Future<void> Function()? onConfigureDeepL,
  bool Function()? isAiConfigured,
  Future<void> Function(TranslationCancellation)? prepareTranslation,
  bool addOnly = false,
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
      explain: explain,
      onSave: onSave,
      onConfigureAi: onConfigureAi,
      onConfigureDeepL: onConfigureDeepL,
      isAiConfigured: isAiConfigured,
      prepareTranslation: prepareTranslation,
      addOnly: addOnly,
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
    this.explain,
    required this.onSave,
    this.onConfigureAi,
    this.onConfigureDeepL,
    this.isAiConfigured,
    this.prepareTranslation,
    this.addOnly = false,
  });

  final String text;
  final String contextText;
  final JapanesePhraseTranslate? translate;
  final JapanesePhraseTranslate? translateDeepL;
  final JapanesePhraseExplain? explain;
  final SaveJapaneseVocabulary onSave;
  final Future<void> Function()? onConfigureAi;
  final Future<void> Function()? onConfigureDeepL;
  final bool Function()? isAiConfigured;
  final Future<void> Function(TranslationCancellation)? prepareTranslation;
  final bool addOnly;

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
  bool _showDetails = false;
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

  @override
  void dispose() {
    _generation++;
    _cancellation?.cancel();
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
          // OCR corrections invalidate generated study results. A reader's
          // personal notes remain their work and must not disappear with them.
          if (controller == _notes && _notesEdited) continue;
          controller.clear();
        }
        _status = _notesEdited
            ? '词句或上下文已修改，请重新查询；已保留个人笔记，请核对。'
            : '词句或上下文已修改，请重新查询。';
      }
    });
  }

  JapaneseLookupRequest? _request() {
    final text = _term.text.trim();
    final contextText = _context.text.trim();
    if (text.isEmpty || text.length > 1000 || contextText.length > 8000) {
      setState(() => _error = '词句请输入 1–1000 个字符，上下文最多 8000 个字符。');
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
  }) async {
    if (_busy || _saving) return;
    final request = _request();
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
          (_) => throw const TranslationCancelled(),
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
          _showDetails = result.explanation.isNotEmpty;
        }
      }
      setState(() => _status = completed);
    } on TranslationCancelled {
      if (mounted && generation == _generation) {
        setState(() => _status = '本次查询已取消。');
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
          _error = '查询未完成，请检查设置后重试。';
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
      if (mounted) setState(() => _error = '未能打开 AI 设置，请重试。');
    }
  }

  Future<void> _configureDeepL() async {
    if (_busy || _saving || widget.onConfigureDeepL == null) return;
    try {
      await widget.onConfigureDeepL!();
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = '未能打开 DeepL 设置，请重试。');
    }
  }

  Future<void> _save() async {
    if (_busy || _saving) return;
    final request = _request();
    if (request == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final message = await widget.onSave(
        request,
        JapanesePhraseExplanation(
          translation: _translation.text.trim(),
          reading: _reading.text.trim(),
          dictionaryForm: _dictionaryForm.text.trim(),
          partOfSpeech: _partOfSpeech.text.trim(),
          explanation: _explanation.text.trim(),
          example: _example.text.trim(),
          notes: _notes.text.trim(),
        ),
      );
      if (mounted) setState(() => _status = message);
    } on TranslationFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '生词未能保存，请重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    int maxLines = 3,
    int? maxLength,
    ValueChanged<String>? onChanged,
    bool allowDuringQuery = false,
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
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        alignLabelWithHint: true,
      ),
      onChanged: onChanged,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final aiConfigured =
        widget.isAiConfigured?.call() ?? widget.explain != null;
    final palette = CNPalette.of(context);
    return PopScope(
      canPop: !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel();
      },
      child: CNDialog(
        title: Text(widget.addOnly ? '收藏日语词句' : '日语词句查询'),
        maxWidth: 700,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.translateDeepL == null
                  ? '先核对识别文字。普通翻译使用系统服务；AI 讲解仅在点击后发送这里的词句和上下文。'
                  : '普通翻译使用系统服务；DeepL 仅发送这里的词句；AI 讲解会发送词句和上下文。均由你点击后执行。',
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
            const SizedBox(height: 12),
            _field(
              'japanese-query-term',
              '日语词句',
              _term,
              maxLength: 1000,
              onChanged: _inputChanged,
              allowDuringQuery: true,
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('上下文（可编辑或清空）'),
              subtitle: Text(
                _context.text.isEmpty ? '未附带上下文' : '包含当前识别段落',
                style: const TextStyle(fontSize: 12),
              ),
              children: [
                _field(
                  'japanese-query-context',
                  '上下文',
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
                OutlinedButton(
                  key: const ValueKey('japanese-ordinary-translate'),
                  onPressed: _busy || _saving || widget.translate == null
                      ? null
                      : () => unawaited(
                          _run(
                            (request, token) async => JapanesePhraseExplanation(
                              translation: await widget.translate!(
                                request.text,
                                token,
                              ),
                            ),
                            progress: '正在翻译词句…',
                            completed: '普通翻译已完成，可修改后收藏。',
                            translationOnly: true,
                          ),
                        ),
                  child: const Text('普通翻译'),
                ),
                if (widget.translateDeepL != null)
                  OutlinedButton(
                    key: const ValueKey('japanese-deepl-translate'),
                    onPressed: _busy || _saving
                        ? null
                        : () => unawaited(
                            _run(
                              (request, token) async =>
                                  JapanesePhraseExplanation(
                                    translation: await widget.translateDeepL!(
                                      request.text,
                                      token,
                                    ),
                                  ),
                              progress: '正在使用 DeepL 翻译词句…',
                              completed: 'DeepL 翻译已完成，可修改后收藏。',
                              translationOnly: true,
                            ),
                          ),
                    child: const Text('DeepL 翻译'),
                  ),
                OutlinedButton(
                  key: const ValueKey('japanese-ai-explain'),
                  onPressed: _busy || _saving || widget.explain == null
                      ? null
                      : () => unawaited(
                          _run(
                            widget.explain!,
                            progress: '正在生成 AI 讲解…',
                            completed: 'AI 讲解供学习参考；请结合漫画语境核对读音和含义。',
                          ),
                        ),
                  child: const Text('AI 讲解'),
                ),
                if (widget.onConfigureAi != null)
                  TextButton(
                    onPressed: _busy || _saving ? null : _configure,
                    child: Text(aiConfigured ? 'AI 设置与提示词' : '配置 AI 服务'),
                  ),
                if (widget.onConfigureDeepL != null)
                  TextButton(
                    onPressed: _busy || _saving ? null : _configureDeepL,
                    child: const Text('DeepL 设置'),
                  ),
                if (widget.prepareTranslation != null)
                  TextButton(
                    onPressed: _busy || _saving
                        ? null
                        : () => unawaited(
                            _run(
                              (_, token) async {
                                await widget.prepareTranslation!(token);
                                return null;
                              },
                              progress: '正在准备系统语言资源…',
                              completed: '系统语言资源已准备，请点击普通翻译。',
                            ),
                          ),
                    child: const Text('准备系统语言资源'),
                  ),
                if (_busy)
                  TextButton(
                    onPressed: () => _cancel(status: '本次查询已取消。'),
                    child: const Text('取消查询'),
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
            _field(
              'japanese-query-translation',
              '释义 / 译文',
              _translation,
              maxLength: 16000,
            ),
            _field(
              'japanese-query-reading',
              '读音（假名）',
              _reading,
              maxLength: 4000,
            ),
            ExpansionTile(
              key: ValueKey(_showDetails),
              initiallyExpanded: _showDetails,
              tilePadding: EdgeInsets.zero,
              title: const Text('原形、词性与讲解'),
              children: [
                _field(
                  'japanese-query-dictionary-form',
                  '辞书形 / 原形',
                  _dictionaryForm,
                  maxLength: 4000,
                ),
                _field(
                  'japanese-query-part-of-speech',
                  '词性 / 表达类型',
                  _partOfSpeech,
                  maxLength: 1000,
                ),
                _field(
                  'japanese-query-explanation',
                  '用法与语法讲解',
                  _explanation,
                  maxLines: 8,
                  maxLength: 16000,
                ),
                _field(
                  'japanese-query-example',
                  '例句',
                  _example,
                  maxLines: 6,
                  maxLength: 8000,
                ),
              ],
            ),
            _field(
              'japanese-query-notes',
              '补充说明 / 我的笔记',
              _notes,
              maxLines: 5,
              maxLength: 16000,
              onChanged: (_) => _notesEdited = true,
            ),
            Text(
              '可以直接收藏原文，稍后在生词本补充。重复收藏会保留原有释义和笔记。',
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
            child: const Text('关闭'),
          ),
          FilledButton(
            key: const ValueKey('japanese-query-save'),
            onPressed: _busy || _saving ? null : _save,
            child: Text(_saving ? '正在保存…' : '加入生词本'),
          ),
        ],
      ),
    );
  }
}
