import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A factual initial name that can be kept without interrupting the reader.
String defaultCaptureTitle({
  required AnnotationKind kind,
  required int pageIndex,
  NormalizedRect? region,
}) {
  final label = switch (kind) {
    AnnotationKind.bookmark => tr('页面书签'),
    AnnotationKind.region => tr('画面收藏'),
    AnnotationKind.pageNote => tr('整页笔记'),
  };
  final position = region == null ? null : _regionPosition(region);
  return [
    label,
    trf('第 {page} 页', {'page': pageIndex + 1}),
    ?position,
  ].join(' · ');
}

String _regionPosition(NormalizedRect region) {
  final x = ((region.left + region.right) * 1.5).floor().clamp(0, 2);
  final y = ((region.top + region.bottom) * 1.5).floor().clamp(0, 2);
  return tr(
    const [
      ['左上', '上方', '右上'],
      ['左侧', '中央', '右侧'],
      ['左下', '下方', '右下'],
    ][y][x],
  );
}

/// A reader-owned prompt, so changing volumes or leaving disposes its timer
/// and input along with the reading route. It never pushes a modal route.
class NoteCapturePromptHost extends StatefulWidget {
  const NoteCapturePromptHost({
    super.key,
    required this.child,
    this.onInputFocusChanged,
    this.duration = const Duration(seconds: 6),
  });

  final Widget child;
  final ValueChanged<bool>? onInputFocusChanged;
  final Duration duration;

  @override
  State<NoteCapturePromptHost> createState() => NoteCapturePromptHostState();
}

class NoteCapturePromptHostState extends State<NoteCapturePromptHost> {
  _CapturePrompt? _prompt;
  _CapturePrompt? _pendingPrompt;
  bool _editing = false;
  Timer? _timer;

  void show({
    required Annotation note,
    required FutureOr<Annotation> Function(String) rename,
    required ValueChanged<Annotation> onRenamed,
    required VoidCallback returnFocus,
  }) {
    if (!mounted) return;
    final prompt = _CapturePrompt(note, rename, onRenamed, returnFocus);
    if (_editing) {
      // New captures already have durable default names. Keep the current
      // input intact and offer the most recent capture when it is finished.
      _pendingPrompt = prompt;
      return;
    }
    _present(prompt);
  }

  void _present(_CapturePrompt prompt) {
    _timer?.cancel();
    setState(() => _prompt = prompt);
    _timer = Timer(widget.duration, () => _dismiss(prompt));
  }

  void _dismiss(_CapturePrompt prompt) {
    if (!mounted || !identical(prompt, _prompt)) return;
    _timer?.cancel();
    _timer = null;
    _editing = false;
    final pending = _pendingPrompt;
    _pendingPrompt = null;
    if (pending != null) {
      _present(pending);
    } else {
      setState(() => _prompt = null);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_prompt case final prompt?)
        Positioned(
          left: 16,
          right: 16,
          // Leave the page scrubber and volume controls available beneath it.
          bottom:
              82 +
              MediaQuery.paddingOf(context).bottom +
              MediaQuery.viewInsetsOf(context).bottom,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _CaptureNameBar(
                key: ObjectKey(prompt),
                prompt: prompt,
                onStartEditing: () {
                  _editing = true;
                  _timer?.cancel();
                  _timer = null;
                },
                onDismiss: () => _dismiss(prompt),
                onInputFocusChanged: widget.onInputFocusChanged,
              ),
            ),
          ),
        ),
    ],
  );
}

class _CapturePrompt {
  const _CapturePrompt(
    this.note,
    this.rename,
    this.onRenamed,
    this.returnFocus,
  );

  final Annotation note;
  final FutureOr<Annotation> Function(String) rename;
  final ValueChanged<Annotation> onRenamed;
  final VoidCallback returnFocus;
}

class _CaptureNameBar extends StatefulWidget {
  const _CaptureNameBar({
    super.key,
    required this.prompt,
    required this.onStartEditing,
    required this.onDismiss,
    this.onInputFocusChanged,
  });

  final _CapturePrompt prompt;
  final VoidCallback onStartEditing, onDismiss;
  final ValueChanged<bool>? onInputFocusChanged;

  @override
  State<_CaptureNameBar> createState() => _CaptureNameBarState();
}

class _CaptureNameBarState extends State<_CaptureNameBar> {
  late final _title = TextEditingController(text: widget.prompt.note.title);
  final _focus = FocusNode();
  bool _editing = false, _saving = false, _reportedFocus = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    final focused = _focus.hasFocus;
    if (focused == _reportedFocus) return;
    _reportedFocus = focused;
    widget.onInputFocusChanged?.call(focused);
  }

  void _edit() {
    widget.onStartEditing();
    setState(() => _editing = true);
    _title.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _title.text.length,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _dismiss() {
    if (_saving) return;
    widget.onDismiss();
    if (_editing) widget.prompt.returnFocus();
  }

  Future<void> _save() async {
    if (_saving) return;
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = tr('请输入名称，或取消以保留原名称。'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.prompt.rename(title);
      widget.prompt.onRenamed(saved);
      if (!mounted) return;
      widget.onDismiss();
      widget.prompt.returnFocus();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('名称未能保存，输入已保留。请重试或稍后在笔记中修改。');
        });
      }
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    if (_reportedFocus) widget.onInputFocusChanged?.call(false);
    _focus.dispose();
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bookmark = widget.prompt.note.kind == AnnotationKind.bookmark;
    final palette = CNPalette.of(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _dismiss},
      child: Material(
        key: const ValueKey('note-capture-prompt'),
        color: palette.surfaceElevated,
        elevation: 8,
        shadowColor: Colors.black.withValues(alpha: .18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.separator),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    bookmark
                        ? CupertinoIcons.bookmark_fill
                        : CupertinoIcons.checkmark_circle,
                    size: 19,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: !_editing,
                      child: Text(
                        _editing
                            ? tr('修改名称')
                            : bookmark
                            ? tr('已添加页面书签')
                            : tr('已收藏画面'),
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  if (!_editing)
                    TextButton(
                      key: const ValueKey('note-capture-name'),
                      onPressed: _edit,
                      child: Text(tr('命名')),
                    ),
                  IconButton(
                    tooltip: _editing ? tr('取消命名') : tr('关闭命名提示'),
                    onPressed: _saving ? null : _dismiss,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: const EdgeInsets.all(6),
                    icon: const Icon(CupertinoIcons.xmark, size: 15),
                  ),
                ],
              ),
              if (_editing) ...[
                TextField(
                  key: const ValueKey('note-capture-title'),
                  controller: _title,
                  focusNode: _focus,
                  enabled: !_saving,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  decoration: InputDecoration(
                    labelText: bookmark ? tr('书签名称') : tr('画面名称'),
                    isDense: true,
                    errorText: _error,
                    errorMaxLines: 3,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _saving ? null : _dismiss,
                      child: Text(tr('取消')),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const ValueKey('note-capture-save'),
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? tr('保存中…') : tr('保存')),
                    ),
                  ],
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.only(left: 27, right: 6),
                  child: Text(
                    widget.prompt.note.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.textPrimary, fontSize: 14),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
