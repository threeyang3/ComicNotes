import 'dart:async';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'translation_session.dart';
import 'translation_settings.dart';
import 'translation_settings_dialog.dart';
import 'japanese_text_selection.dart';
import 'reading_study_dialog.dart';
import 'vocabulary_dialog.dart';
import 'deepl_settings_dialog.dart';

/// The dialog owns the session. Waiting for the route's departing animation
/// ensures cancellation and disposal happen before the reader reveals a box.
Future<NormalizedRect?> showReaderTranslationDialog(
  BuildContext context,
  ReaderTranslationSession session,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<NormalizedRect>(
    context: context,
    barrierDismissible: false,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (_) => ReaderTranslationDialog(session: session),
  );
  final result = await navigator.push(route);
  await route.completed;
  return result;
}

class ReaderTranslationDialog extends StatefulWidget {
  const ReaderTranslationDialog({super.key, required this.session});
  final ReaderTranslationSession session;

  @override
  State<ReaderTranslationDialog> createState() =>
      _ReaderTranslationDialogState();
}

class _ReaderTranslationDialogState extends State<ReaderTranslationDialog> {
  ReaderTranslationSession get session => widget.session;
  String? _localError;

  @override
  void initState() {
    super.initState();
    session.addListener(_changed);
    unawaited(_run(() => session.start()));
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    session.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_localError != null && mounted) setState(() => _localError = null);
    try {
      await operation();
    } catch (error) {
      if (mounted) setState(() => _localError = _operationError(error));
    }
  }

  void _perform(void Function() operation) {
    try {
      setState(() => _localError = null);
      operation();
    } catch (error) {
      if (mounted) setState(() => _localError = _operationError(error));
    }
  }

  void _close([NormalizedRect? region]) {
    session.cancel();
    Navigator.of(context).pop(region);
  }

  void _continueSelection() {
    final next = session.request.requestNextSelection;
    if (next == null || !session.request.isCurrent()) return;
    // The reader records this intent and waits for this route to finish and
    // dispose its session before enabling the next selection.
    next();
    _close();
  }

  Future<void> _copy(String text, String label) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      cnShowNotice(
        context,
        CNNotice(title: '已复制$label', kind: CNNoticeKind.success),
        fallbackDuration: const Duration(seconds: 2),
      );
    } catch (_) {
      if (mounted) setState(() => _localError = '未能复制，请重新尝试。');
    }
  }

  Future<void> _edit(TranslationEntry entry, {required bool source}) async {
    if (session.busy || entry.historicalResult) return;
    try {
      final token = session.correctionToken(entry.block.id);
      setState(() => _localError = null);
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _TranslationTextEditor(
          source: source,
          initialText: source
              ? entry.effectiveSource
              : entry.effectiveTranslation ?? '',
          hasCorrection: source
              ? entry.sourceCorrection != null
              : entry.translationCorrection != null,
          onSave: (value) => session.editCorrection(
            entry.block.id,
            value,
            source: source,
            expectedToken: token,
          ),
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _localError = _operationError(error));
    }
  }

  Future<void> _configureOnline() => _run(() async {
    if (session.busy) return;
    await showOnlineTranslationSettingsDialog(
      context,
      initialSettings: session.config,
      loadWarning: session.settings.loadWarning,
      hasSavedKey: session.hasSavedOnlineKey,
      onSave: (edit) => session.configureOnline(
        endpoint: edit.endpoint,
        model: edit.model,
        apiKey: edit.apiKey,
        deleteKey: edit.deleteKey,
        translationPrompt: edit.translationPrompt,
        explanationPrompt: edit.explanationPrompt,
      ),
    );
  });

  Future<void> _configureDeepL() => _run(() async {
    if (session.busy) return;
    await showDeepLSettingsDialog(
      context,
      initialSettings: session.config,
      loadWarning: session.settings.loadWarning,
      hasSavedKey: (endpoint) => session.hasSavedDeepLKey(endpoint: endpoint),
      onSave: (edit) => session.configureDeepL(
        endpoint: edit.endpoint,
        apiKey: edit.apiKey,
        deleteKey: edit.deleteKey,
      ),
    );
  });

  Future<void> _study(
    TranslationEntry entry,
    String text, {
    bool addOnly = false,
  }) => _run(() async {
    final vocabulary = session.vocabulary;
    if (session.busy || vocabulary == null) return;
    await showReadingStudyDialog(
      context,
      text: text,
      contextText: entry.effectiveSource,
      settings: session.settings,
      vocabulary: vocabulary,
      documentId: session.request.documentId.value,
      pageId: session.request.pageId.value,
      pageIndex: session.request.pageIndex,
      region: entry.block.region,
      pageDigest: session.pageDigest,
      addOnly: addOnly,
      credentials: session.credentials,
      isCurrent: () => mounted && session.request.isCurrent(),
      onConfigureAi: _configureOnline,
      onConfigureDeepL: _configureDeepL,
    );
  });

  Future<void> _copyAll({required bool translation}) => _run(() async {
    final lines = [
      for (final entry in session.entries)
        if ((translation
                ? (entry.effectiveTranslation ?? '')
                : entry.effectiveSource)
            .trim()
            .isNotEmpty)
          (translation ? entry.effectiveTranslation! : entry.effectiveSource)
              .trim(),
    ];
    if (lines.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: lines.join('\n\n')));
    if (mounted) {
      cnShowNotice(
        context,
        CNNotice(
          title: translation ? '已复制全部译文' : '已复制全部原文',
          kind: CNNoticeKind.success,
        ),
      );
    }
  });

  String get _stageLabel => switch (session.stage) {
    ReaderTranslationStage.checking => '正在检查日文识别与翻译能力…',
    ReaderTranslationStage.recognizing => '正在识别所选页面的日文…',
    ReaderTranslationStage.translating => '正在翻译日文…',
    ReaderTranslationStage.preparing => '正在准备系统语言资源，请留意系统提示。',
    ReaderTranslationStage.ready => '修订会自动保存到本机。',
    ReaderTranslationStage.empty => '未识别到文字。请缩小框选范围后重试。',
    ReaderTranslationStage.cancelled => '本次任务已取消，已有结果和人工修订仍然保留。',
    ReaderTranslationStage.unavailable => '当前设备暂时无法完成这项操作。',
    ReaderTranslationStage.unconfigured =>
      session.config.provider == ReadingTranslationProvider.deepl
          ? '请先配置 DeepL API 密钥，再点击翻译。'
          : '请先配置在线文本服务，再点击翻译。',
    ReaderTranslationStage.failed => '本次处理未完成，可以重试。',
  };

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final request = session.request;
    final online = session.config.provider != ReadingTranslationProvider.apple;
    final deepl = session.config.provider == ReadingTranslationProvider.deepl;
    final canPrepare =
        !online &&
        session.appleAvailability?.status == NativeTranslationStatus.supported;
    final message = _localError ?? session.message ?? _stageLabel;
    final error =
        _localError != null || session.stage == ReaderTranslationStage.failed;
    return CNDialog(
      maxWidth: 840,
      scrollable: false,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('日文阅读翻译'),
          const SizedBox(height: 5),
          Text(
            '第 ${request.pageIndex + 1} 页 · '
            '${request.wholePage ? '原始整页' : '框选区域'} · 日文 → 简体中文',
            key: const ValueKey('translation-source-page'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 780,
        height: (MediaQuery.sizeOf(context).height * 0.65).clamp(280.0, 560.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 280,
                  child: CNDropdownButtonFormField<ReadingTranslationProvider>(
                    key: ValueKey(
                      'translation-provider-${session.config.provider.name}',
                    ),
                    initialValue: session.config.provider,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '翻译服务',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      if (hasNativeReadingTranslation)
                        DropdownMenuItem(
                          value: ReadingTranslationProvider.apple,
                          child: Text(localTranslationName),
                        ),
                      const DropdownMenuItem(
                        value: ReadingTranslationProvider.deepl,
                        child: Text('DeepL（在线文本翻译）'),
                      ),
                      const DropdownMenuItem(
                        value: ReadingTranslationProvider.online,
                        child: Text('AI 翻译（在线文本服务）'),
                      ),
                    ],
                    onChanged: session.busy
                        ? null
                        : (provider) {
                            if (provider != null) {
                              _perform(() => session.selectProvider(provider));
                            }
                          },
                  ),
                ),
                if (canPrepare)
                  OutlinedButton(
                    onPressed: session.busy
                        ? null
                        : () => unawaited(_run(session.prepareApple)),
                    child: Text(Platform.isAndroid ? '下载本机翻译语言包' : '准备系统语言资源'),
                  ),
                if (session.stage == ReaderTranslationStage.unconfigured &&
                    (online || deepl))
                  OutlinedButton(
                    onPressed: session.busy
                        ? null
                        : () => unawaited(
                            deepl ? _configureDeepL() : _configureOnline(),
                          ),
                    child: Text(deepl ? '配置 DeepL' : '配置 AI 服务'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              deepl
                  ? '仅将识别出的日文发送给 DeepL，使用你的 API 额度；不使用 AI 提示词。'
                  : online
                  ? '仅发送识别出的日文和必要翻译指令，费用由所选服务提供方收取。'
                  : session.appleAvailability?.message ?? '识别和系统翻译在本机进行。',
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
            const SizedBox(height: 10),
            if (session.busy) ...[
              const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 8),
            ],
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                key: const ValueKey('translation-status'),
                style: TextStyle(
                  fontSize: 13,
                  color: error
                      ? Theme.of(context).colorScheme.error
                      : palette.textSecondary,
                ),
              ),
            ),
            if (session.progress case final progress?)
              Text(
                progress,
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
            if (session.ocrCacheHit && session.entries.isNotEmpty)
              Text(
                '已复用本机识别结果',
                style: TextStyle(fontSize: 11, color: palette.textTertiary),
              ),
            if (request.wholePage && session.entries.length > 1)
              Text(
                '条目按基础位置排列，可点“定位原文”核对阅读顺序。',
                style: TextStyle(fontSize: 11, color: palette.textTertiary),
              ),
            const SizedBox(height: 12),
            Expanded(
              child: session.entries.isEmpty
                  ? _emptyState(palette)
                  : ListView.separated(
                      key: const ValueKey('translation-entries'),
                      itemCount: session.entries.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (_, index) =>
                          _entry(session.entries[index], index),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        CNPopupMenuButton<String>(
          tooltip: '阅读辅助操作',
          enabled: !session.busy,
          icon: const CNSystemSymbol(
            'ellipsis',
            fallback: CupertinoIcons.ellipsis,
            size: 18,
          ),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'settings', child: Text('AI 服务与提示词…')),
            const PopupMenuItem(value: 'deepl', child: Text('DeepL 设置…')),
            if (session.vocabulary != null)
              const PopupMenuItem(value: 'vocabulary', child: Text('生词本…')),
            if (session.entries.isNotEmpty) ...[
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'copy_source', child: Text('复制全部原文')),
              if (session.entries.any(
                (entry) => (entry.effectiveTranslation ?? '').trim().isNotEmpty,
              ))
                const PopupMenuItem(
                  value: 'copy_translation',
                  child: Text('复制全部译文'),
                ),
            ],
            const PopupMenuDivider(),
            const PopupMenuItem(value: 'recognize', child: Text('重新识别')),
            const PopupMenuItem(
              value: 'clear',
              child: Text('清理机器缓存（保留人工修订和生词本）'),
            ),
          ],
          onSelected: (action) {
            switch (action) {
              case 'settings':
                unawaited(_configureOnline());
              case 'deepl':
                unawaited(_configureDeepL());
              case 'vocabulary':
                final vocabulary = session.vocabulary;
                if (vocabulary != null) {
                  unawaited(
                    _run(
                      () => showVocabularyDialog(context, store: vocabulary),
                    ),
                  );
                }
              case 'copy_source':
                unawaited(_copyAll(translation: false));
              case 'copy_translation':
                unawaited(_copyAll(translation: true));
              case 'recognize':
                unawaited(_run(() => session.start(forceOcr: true)));
              case 'clear':
                _perform(session.clearMachineCaches);
            }
          },
        ),
        if (request.requestNextSelection != null)
          Tooltip(
            message: '关闭当前结果并框选下一处',
            child: TextButton.icon(
              key: const ValueKey('translation-continue-selection'),
              onPressed: request.isCurrent() ? _continueSelection : null,
              icon: const CNSystemSymbol(
                'viewfinder',
                fallback: CupertinoIcons.viewfinder,
                size: 16,
              ),
              label: const Text('继续框选'),
            ),
          ),
        if (session.busy)
          OutlinedButton(onPressed: session.cancel, child: const Text('取消任务'))
        else if (session.entries.isEmpty &&
            (session.stage == ReaderTranslationStage.failed ||
                session.stage == ReaderTranslationStage.empty ||
                session.stage == ReaderTranslationStage.cancelled))
          FilledButton(
            onPressed: () =>
                unawaited(_run(() => session.start(forceOcr: true))),
            child: const Text('重试识别'),
          )
        else
          FilledButton(
            onPressed: !session.entries.any((entry) => !entry.historicalResult)
                ? null
                : () => unawaited(_run(() => session.translate())),
            child: Text(Platform.isAndroid && !online ? '用 Google 翻译' : '翻译'),
          ),
        TextButton(onPressed: _close, child: const Text('关闭')),
      ],
    );
  }

  Widget _emptyState(CNPalette palette) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CNSystemSymbol(
            'translate',
            fallback: CupertinoIcons.globe,
            size: 36,
            color: palette.textTertiary,
          ),
          const SizedBox(height: 12),
          Text(
            session.busy ? '结果将在这里显示' : _stageLabel,
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.textSecondary),
          ),
        ],
      ),
    ),
  );

  Widget _entry(TranslationEntry entry, int index) {
    final palette = CNPalette.of(context);
    final translation = entry.effectiveTranslation;
    return Container(
      key: ValueKey('translation-entry-${entry.block.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        border: Border.all(color: palette.separator),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 4,
            children: [
              Text(
                '${index + 1}'.padLeft(2, '0'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (entry.retainedCorrection)
                Text(
                  '保留的人工修订',
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              if (entry.historicalResult)
                Text(
                  '以前保存的结果',
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              TextButton.icon(
                onPressed: session.busy
                    ? null
                    : () => _close(entry.block.region),
                icon: const CNSystemSymbol(
                  'scope',
                  fallback: CupertinoIcons.scope,
                  size: 15,
                ),
                label: const Text('定位原文'),
              ),
              TextButton(
                onPressed: session.busy || entry.historicalResult
                    ? null
                    : () => unawaited(
                        _run(
                          () => session.translate(
                            blockId: entry.block.id,
                            force: true,
                          ),
                        ),
                      ),
                child: const Text('重译此条'),
              ),
            ],
          ),
          if (session.correctionHasConflict(entry.block.id))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '此条有并发修订，请在同步设置核对保留的版本后再编辑。',
                style: TextStyle(fontSize: 12, color: palette.warning),
              ),
            ),
          if (entry.translationIsStale)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                entry.historicalResult
                    ? '保存时的译文已标记为待核对。'
                    : entry.translationCorrection != null
                    ? '原文已修改，请核对人工译文；重译结果显示在下方。'
                    : '原文已修改，旧译文需要更新。',
                style: TextStyle(fontSize: 12, color: palette.warning),
              ),
            ),
          LayoutBuilder(
            builder: (_, constraints) {
              final sourcePanel = _textPanel(
                title: entry.sourceCorrection != null ? '日文 · 已修订' : '日文',
                text: entry.effectiveSource,
                onCopy: () => unawaited(_copy(entry.effectiveSource, '原文')),
                onEdit: () => unawaited(_edit(entry, source: true)),
                editable: !entry.historicalResult,
                studyEntry: entry,
                children: [
                  if (entry.sourceCorrection != null)
                    _reference('原始识别', entry.block.text),
                ],
              );
              final translatedPanel = _textPanel(
                title: entry.translationCorrection != null ? '中文 · 人工译文' : '中文',
                text: translation ?? '尚未翻译',
                onCopy: translation == null
                    ? null
                    : () => unawaited(_copy(translation, '译文')),
                onEdit: () => unawaited(_edit(entry, source: false)),
                editable: !entry.historicalResult,
                children: [
                  if (entry.translationCorrection != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        entry.historicalResult
                            ? '此条为以前保存的结果，当前仅供查阅。'
                            : '重译会保留这份人工译文。',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    if (entry.machineTranslation case final machine?)
                      _reference(
                        entry.historicalResult
                            ? '以前保存的机器译文'
                            : entry.machineTranslationIsCurrent
                            ? '机器译文（供对照）'
                            : '旧机器译文（原文已修改）',
                        machine.text,
                      ),
                  ],
                ],
              );
              if (constraints.maxWidth < 600) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    sourcePanel,
                    const SizedBox(height: 10),
                    translatedPanel,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: sourcePanel),
                  const SizedBox(width: 12),
                  Expanded(child: translatedPanel),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _textPanel({
    required String title,
    required String text,
    required VoidCallback? onCopy,
    required VoidCallback onEdit,
    bool editable = true,
    TranslationEntry? studyEntry,
    required List<Widget> children,
  }) {
    final palette = CNPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.canvas,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontSize: 12, color: palette.textSecondary),
                ),
              ),
              IconButton(
                tooltip: '复制$title',
                onPressed: onCopy,
                icon: const CNSystemSymbol(
                  'doc.on.doc',
                  fallback: CupertinoIcons.doc_on_doc,
                  size: 15,
                ),
              ),
              TextButton(
                onPressed: session.busy || !editable ? null : onEdit,
                child: const Text('修订'),
              ),
            ],
          ),
          if (studyEntry != null && session.vocabulary != null)
            JapaneseSelectableText(
              key: ValueKey('translation-japanese-${studyEntry.block.id}'),
              text: text,
              enabled: !session.busy,
              style: const TextStyle(fontSize: 15, height: 1.55),
              onLookup: (text) => _study(studyEntry, text),
              onAddVocabulary: (text) =>
                  _study(studyEntry, text, addOnly: true),
            )
          else
            SelectableText(
              text,
              style: const TextStyle(fontSize: 15, height: 1.55),
            ),
          ...children,
        ],
      ),
    );
  }

  Widget _reference(String title, String text) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 11,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        SelectableText(
          text,
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
      ],
    ),
  );
}

String _operationError(Object error) => switch (error) {
  PersonalDataConflictException() => '${error.message} 当前草稿仍保留，可先复制后核对。',
  TranslationFailure() => error.message,
  FormatException() => error.message,
  _ => '操作未完成，请重试。已有结果和人工修订仍然保留。',
};

class _TranslationTextEditor extends StatefulWidget {
  const _TranslationTextEditor({
    required this.source,
    required this.initialText,
    required this.hasCorrection,
    required this.onSave,
  });
  final bool source;
  final String initialText;
  final bool hasCorrection;
  final void Function(String?) onSave;

  @override
  State<_TranslationTextEditor> createState() => _TranslationTextEditorState();
}

class _TranslationTextEditorState extends State<_TranslationTextEditor> {
  late final _text = TextEditingController(text: widget.initialText);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final value = _text.text.trim();
    final limit = widget.source ? 8000 : 16000;
    if (value.isEmpty || value.length > limit) {
      setState(() => _error = '请输入 1–$limit 个字符。');
      return;
    }
    _commit(value);
  }

  void _commit(String? value) {
    try {
      widget.onSave(value);
      Navigator.of(context).pop();
    } catch (error) {
      setState(() => _error = _operationError(error));
    }
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(widget.source ? '修订日文原文' : '修订中文译文'),
    maxWidth: 620,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.source ? '保存后，关联的旧译文会标记为待更新。' : '人工译文优先显示，重新翻译会另外保留机器结果供你对照。',
          style: TextStyle(
            fontSize: 12,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                _save,
          },
          child: TextField(
            key: const ValueKey('translation-correction-input'),
            controller: _text,
            autofocus: true,
            minLines: 5,
            maxLines: 12,
            maxLength: widget.source ? 8000 : 16000,
            decoration: InputDecoration(
              labelText: widget.source ? '日文原文' : '中文译文',
              errorText: _error,
              border: const OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ),
      ],
    ),
    actions: [
      if (widget.hasCorrection)
        TextButton(
          onPressed: () => _commit(null),
          child: Text(widget.source ? '恢复原始识别' : '恢复机器译文'),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('保存修订')),
    ],
  );
}
