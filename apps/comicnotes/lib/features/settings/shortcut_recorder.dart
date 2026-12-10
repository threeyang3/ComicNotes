import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_shortcuts.dart';

Future<String?> showShortcutRecorder(
  BuildContext context,
  AppShortcut action,
  Map<AppShortcut, String> current,
) => showDialog<String>(
  context: context,
  builder: (_) => _ShortcutRecorder(action, current),
);

class _ShortcutRecorder extends StatefulWidget {
  const _ShortcutRecorder(this.action, this.current);
  final AppShortcut action;
  final Map<AppShortcut, String> current;

  @override
  State<_ShortcutRecorder> createState() => _ShortcutRecorderState();
}

class _ShortcutRecorderState extends State<_ShortcutRecorder> {
  String? _draft;
  String? _error;

  KeyEventResult _record(FocusNode _, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.escape ||
        event.logicalKey == LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      final raw = ShortcutChord.record(event);
      if (raw != null) {
        try {
          AppShortcut.change(widget.current, widget.action, raw);
          setState(() {
            _draft = raw;
            _error = null;
          });
        } on FormatException catch (error) {
          setState(() {
            _draft = null;
            _error = error.message;
          });
        }
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final chord = ShortcutChord.decode(_draft);
    return CNDialog(
      title: Text(widget.action.label),
      content: Focus(
        autofocus: true,
        onKeyEvent: _record,
        child: SizedBox(
          width: 360,
          child: Text(
            _error ??
                (chord == null
                    ? tr('按下要使用的组合键。')
                    : ShortcutChord.display(chord)),
            style: TextStyle(
              color: _error == null
                  ? null
                  : Theme.of(context).colorScheme.error,
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ShortcutChord.useDefaults),
          child: Text(tr('恢复默认')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, ShortcutChord.disabled),
          child: Text(tr('停用')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: chord == null
              ? null
              : () => Navigator.pop(context, _draft),
          child: Text(tr('保存')),
        ),
      ],
    );
  }
}
