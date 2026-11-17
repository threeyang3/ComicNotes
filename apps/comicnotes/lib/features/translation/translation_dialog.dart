import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'translation_session.dart';
import 'translation_settings.dart';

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
    final result = await showDialog<_TranslationEditResult>(
      context: context,
      builder: (_) => _TranslationTextEditor(
        source: source,
        initialText: source
            ? entry.effectiveSource
            : entry.effectiveTranslation ?? '',
        hasCorrection: source
            ? entry.sourceCorrection != null
            : entry.translationCorrection != null,
      ),
    );
    if (!mounted || result == null || session.busy) return;
    _perform(() {
      final value = result.reset ? null : result.text;
      if (source) {
        session.editSource(entry.block.id, value);
      } else {
        session.editTranslation(entry.block.id, value);
      }
    });
  }

  Future<void> _configureOnline() async {
    if (session.busy) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _OnlineTranslationSettingsDialog(session: session),
    );
  }

  String get _stageLabel => switch (session.stage) {
    ReaderTranslationStage.checking => '正在检查日文识别与翻译能力…',
    ReaderTranslationStage.recognizing => '正在识别所选页面的日文…',
    ReaderTranslationStage.translating => '正在翻译日文…',
    ReaderTranslationStage.preparing => '正在准备系统语言资源，请留意系统提示。',
    ReaderTranslationStage.ready => '修订会自动保存到本机。',
    ReaderTranslationStage.empty => '未识别到文字。可以关闭面板后缩小框选范围，再试一次。',
    ReaderTranslationStage.cancelled => '本次任务已取消，已有结果和人工修订仍然保留。',
    ReaderTranslationStage.unavailable => '当前设备暂时无法完成这项操作。',
    ReaderTranslationStage.unconfigured => '请先配置在线文本服务，再点击翻译。',
    ReaderTranslationStage.failed => '本次处理未完成，可以重试。',
  };

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final request = session.request;
    final online = session.config.provider == ReadingTranslationProvider.online;
    final canPrepare =
        !online &&
        session.appleAvailability?.status == NativeTranslationStatus.supported;
    final message = _localError ?? session.message ?? _stageLabel;
    final error =
        _localError != null || session.stage == ReaderTranslationStage.failed;
    return CNDialog(
      maxWidth: 920,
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
        width: 860,
        height: 590,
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
                    items: const [
                      DropdownMenuItem(
                        value: ReadingTranslationProvider.apple,
                        child: Text('Apple 系统翻译（本机）'),
                      ),
                      DropdownMenuItem(
                        value: ReadingTranslationProvider.online,
                        child: Text('在线文本服务'),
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
                if (online)
                  TextButton.icon(
                    onPressed: session.busy ? null : _configureOnline,
                    icon: const Icon(Icons.settings_outlined, size: 17),
                    label: const Text('配置服务'),
                  ),
                if (canPrepare)
                  OutlinedButton(
                    onPressed: session.busy
                        ? null
                        : () => unawaited(_run(session.prepareApple)),
                    child: const Text('准备系统语言资源'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              online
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
          tooltip: '翻译数据操作',
          enabled: !session.busy,
          icon: const Icon(Icons.more_horiz),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'clear', child: Text('清理机器缓存（保留人工修订）')),
          ],
          onSelected: (_) => _perform(session.clearMachineCaches),
        ),
        TextButton(
          onPressed: session.busy
              ? null
              : () => unawaited(_run(() => session.start(forceOcr: true))),
          child: const Text('重新识别'),
        ),
        if (session.busy)
          OutlinedButton(onPressed: session.cancel, child: const Text('取消任务'))
        else
          FilledButton(
            onPressed: !session.entries.any((entry) => !entry.historicalResult)
                ? null
                : () => unawaited(_run(() => session.translate())),
            child: const Text('翻译'),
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
          Icon(Icons.translate, size: 36, color: palette.textTertiary),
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
                icon: const Icon(Icons.my_location, size: 15),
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
          if (entry.translationIsStale)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                entry.historicalResult
                    ? '保存时的译文已标记为待核对。'
                    : entry.translationCorrection != null
                    ? '原文已修改，请核对人工译文；重译结果显示在下方。'
                    : '原文已修改，旧译文需要更新。',
                style: const TextStyle(fontSize: 12, color: CNColors.warning),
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
                icon: const Icon(Icons.copy_outlined, size: 16),
              ),
              TextButton(
                onPressed: session.busy || !editable ? null : onEdit,
                child: const Text('修订'),
              ),
            ],
          ),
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
  TranslationFailure() => error.message,
  FormatException() => error.message,
  _ => '操作未完成，请重试。已有结果和人工修订仍然保留。',
};

class _TranslationEditResult {
  const _TranslationEditResult({this.text, this.reset = false});
  final String? text;
  final bool reset;
}

class _TranslationTextEditor extends StatefulWidget {
  const _TranslationTextEditor({
    required this.source,
    required this.initialText,
    required this.hasCorrection,
  });
  final bool source;
  final String initialText;
  final bool hasCorrection;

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
    Navigator.of(context).pop(_TranslationEditResult(text: value));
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
        TextField(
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
      ],
    ),
    actions: [
      if (widget.hasCorrection)
        TextButton(
          onPressed: () => Navigator.of(
            context,
          ).pop(const _TranslationEditResult(reset: true)),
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

class _OnlineTranslationSettingsDialog extends StatefulWidget {
  const _OnlineTranslationSettingsDialog({required this.session});
  final ReaderTranslationSession session;

  @override
  State<_OnlineTranslationSettingsDialog> createState() =>
      _OnlineTranslationSettingsDialogState();
}

class _OnlineTranslationSettingsDialogState
    extends State<_OnlineTranslationSettingsDialog> {
  late final _endpoint = TextEditingController(
    text: widget.session.config.endpoint,
  );
  late final _model = TextEditingController(text: widget.session.config.model);
  final _key = TextEditingController();
  bool _hasSavedKey = false;
  bool _checkingKey = true;
  bool _saving = false;
  String? _error;

  bool get _endpointChanged =>
      _endpoint.text.trim() != widget.session.config.endpoint.trim();

  @override
  void initState() {
    super.initState();
    unawaited(_checkSavedKey());
  }

  Future<void> _checkSavedKey() async {
    try {
      final hasKey = await widget.session.hasSavedOnlineKey();
      if (mounted) setState(() => _hasSavedKey = hasKey);
    } catch (_) {
      if (mounted) setState(() => _error = '暂时无法读取密钥状态，请重试或重新填写。');
    } finally {
      if (mounted) setState(() => _checkingKey = false);
    }
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.session.configureOnline(
        endpoint: _endpoint.text.trim(),
        model: _model.text.trim(),
        apiKey: _key.text.trim().isEmpty ? null : _key.text.trim(),
      );
      if (!mounted) return;
      widget.session.selectProvider(ReadingTranslationProvider.online);
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = _operationError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteSavedKey() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.session.configureOnline(
        endpoint: widget.session.config.endpoint,
        model: widget.session.config.model,
        deleteKey: true,
      );
      if (mounted) {
        setState(() {
          _hasSavedKey = false;
          _key.clear();
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _operationError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final keyHint = _checkingKey
        ? '正在检查已保存的密钥…'
        : _endpointChanged
        ? '修改服务地址后请重新填写密钥。'
        : _hasSavedKey
        ? '已保存密钥；留空保留，填写则替换。'
        : '密钥将保存在此设备的安全存储中。';
    return PopScope(
      canPop: !_saving,
      child: CNDialog(
        title: const Text('在线文本翻译服务'),
        maxWidth: 620,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '使用兼容 Chat Completions 的文本接口。只发送识别文字和翻译指令；服务可能收费。保存配置后，点击“翻译”才会发送请求。',
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('translation-online-endpoint'),
              controller: _endpoint,
              enabled: !_saving,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: '完整接口地址',
                hintText: 'https://服务地址/v1/chat/completions',
                helperText: '使用 HTTPS；本机服务可使用 localhost HTTP。',
                helperMaxLines: 2,
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('translation-online-model'),
              controller: _model,
              enabled: !_saving,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '模型名称',
                helperText: '填写服务提供方给出的模型标识。',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('translation-online-key'),
              controller: _key,
              enabled: !_saving,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'API Key',
                helperText: keyHint,
                helperMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
            ),
            if (_hasSavedKey)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _saving ? null : _deleteSavedKey,
                  child: const Text('删除已保存密钥'),
                ),
              ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_saving) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(minHeight: 2),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存配置'),
          ),
        ],
      ),
    );
  }
}
