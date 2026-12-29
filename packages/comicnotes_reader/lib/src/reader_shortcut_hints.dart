import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'reader_shortcuts.dart';

/// Resolve keyboard events, menu captions and the reference panel against the
/// same preferences. A missing override uses defaults; an explicit null unbinds.
final class ReaderKeyBindings {
  const ReaderKeyBindings(this.overrides, {required this.rightToLeft});

  final Map<ReaderShortcut, SingleActivator?> overrides;
  final bool rightToLeft;

  List<SingleActivator> keysFor(ReaderShortcut action) =>
      overrides.containsKey(action)
      ? [?overrides[action]]
      : action.defaults(rightToLeft: rightToLeft);

  ReaderShortcut? resolve(KeyEvent event, HardwareKeyboard keyboard) {
    for (final action in ReaderShortcut.values) {
      if (keysFor(action).any((key) => key.accepts(event, keyboard))) {
        return action;
      }
    }
    return null;
  }

  bool translationAvailable({required bool shift}) =>
      _fallbackAvailable(LogicalKeyboardKey.keyT, shift: shift);

  bool get markChapterAvailable =>
      _fallbackAvailable(LogicalKeyboardKey.keyM, shift: true);

  bool _fallbackAvailable(LogicalKeyboardKey trigger, {required bool shift}) =>
      !ReaderShortcut.values.any(
        (action) => keysFor(action).any(
          (key) =>
              key.trigger == trigger &&
              key.shift == shift &&
              !key.meta &&
              !key.control &&
              !key.alt,
        ),
      );
}

class ReaderShortcutHints extends StatelessWidget {
  const ReaderShortcutHints({
    super.key,
    required this.bindings,
    required this.canAnnotate,
    this.canTranslate = false,
    this.canMarkChapter = false,
  });

  final ReaderKeyBindings bindings;
  final bool canAnnotate;
  final bool canTranslate;
  final bool canMarkChapter;

  String _label(ReaderShortcut action) => switch (action) {
    ReaderShortcut.previousPage => tr('上一阅读步'),
    ReaderShortcut.nextPage => tr('下一阅读步'),
    ReaderShortcut.firstPage => tr('跳到首页'),
    ReaderShortcut.lastPage => tr('跳到末页'),
    ReaderShortcut.navigator => tr('打开目录与书签'),
    ReaderShortcut.focusMode => tr('切换专注阅读'),
    ReaderShortcut.captureRegion => tr('截取选区做笔记'),
    ReaderShortcut.capturePage => tr('截取整页做笔记'),
    ReaderShortcut.zoomIn => tr('放大画面'),
    ReaderShortcut.zoomOut => tr('缩小画面'),
    ReaderShortcut.resetZoom => tr('重置缩放'),
    ReaderShortcut.rotateLeft => tr('向左旋转画面'),
    ReaderShortcut.rotateRight => tr('向右旋转画面'),
  };

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final extras = <(String, String, List<SingleActivator>)>[
      if (canTranslate && bindings.translationAvailable(shift: false))
        (
          'translate-region',
          tr('框选区域翻译'),
          const [SingleActivator(LogicalKeyboardKey.keyT)],
        ),
      if (canTranslate && bindings.translationAvailable(shift: true))
        (
          'translate-page',
          tr('翻译整页'),
          const [SingleActivator(LogicalKeyboardKey.keyT, shift: true)],
        ),
      if (canMarkChapter && bindings.markChapterAvailable)
        (
          'mark-chapter',
          tr('标记为章节'),
          const [SingleActivator(LogicalKeyboardKey.keyM, shift: true)],
        ),
      (
        'escape',
        tr('取消选区 / 退出面板或全屏'),
        const [SingleActivator(LogicalKeyboardKey.escape)],
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final action in ReaderShortcut.values)
          if (canAnnotate ||
              (action != ReaderShortcut.captureRegion &&
                  action != ReaderShortcut.capturePage))
            MergeSemantics(
              key: ValueKey('reader-key-${action.name}'),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 4,
                  children: [Text(_label(action)), _keys(action, palette)],
                ),
              ),
            ),
        for (final (id, label, keys) in extras)
          MergeSemantics(
            key: ValueKey('reader-key-$id'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [Text(label), _keyBadges(keys, palette)],
              ),
            ),
          ),
      ],
    );
  }

  Widget _keys(ReaderShortcut action, CNPalette palette) =>
      _keyBadges(bindings.keysFor(action), palette);

  Widget _keyBadges(List<SingleActivator> keys, CNPalette palette) {
    if (keys.isEmpty) {
      return Text(tr('未设定'), style: TextStyle(color: palette.textSecondary));
    }
    return Wrap(
      spacing: 5,
      runSpacing: 4,
      children: [
        for (final key in keys)
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: palette.separator),
              color: palette.surfaceElevated,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              child: Text(
                describeReaderShortcut(key),
                style: TextStyle(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
