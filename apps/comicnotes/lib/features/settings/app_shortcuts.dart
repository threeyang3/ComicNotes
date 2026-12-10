import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

enum AppShortcut {
  settings('打开设置'),
  search('搜索书库和笔记'),
  importFiles('导入漫画'),
  previousPage('上一阅读步', ReaderShortcut.previousPage),
  nextPage('下一阅读步', ReaderShortcut.nextPage),
  firstPage('跳到首页', ReaderShortcut.firstPage),
  lastPage('跳到末页', ReaderShortcut.lastPage),
  navigator('打开目录与书签', ReaderShortcut.navigator),
  focusMode('切换专注阅读', ReaderShortcut.focusMode),
  captureRegion('截取选区做笔记', ReaderShortcut.captureRegion),
  capturePage('截取整页做笔记', ReaderShortcut.capturePage),
  zoomIn('放大画面', ReaderShortcut.zoomIn),
  zoomOut('缩小画面', ReaderShortcut.zoomOut),
  resetZoom('重置缩放', ReaderShortcut.resetZoom),
  rotateLeft('向左旋转画面', ReaderShortcut.rotateLeft),
  rotateRight('向右旋转画面', ReaderShortcut.rotateRight);

  const AppShortcut(this._label, [this.reader]);
  final String _label;
  String get label => tr(_label);
  final ReaderShortcut? reader;
  String get settingId => 'shortcut.$name';

  static AppShortcut? forSetting(String id) =>
      values.where((action) => action.settingId == id).firstOrNull;

  List<SingleActivator> defaults({bool rightToLeft = false}) =>
      reader?.defaults(rightToLeft: rightToLeft) ??
      switch (this) {
        settings => const [
          SingleActivator(LogicalKeyboardKey.comma, meta: true),
          SingleActivator(LogicalKeyboardKey.comma, control: true),
        ],
        search => const [
          SingleActivator(LogicalKeyboardKey.keyF, meta: true, shift: true),
          SingleActivator(LogicalKeyboardKey.keyF, meta: true),
          SingleActivator(LogicalKeyboardKey.keyF, control: true),
          SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true),
        ],
        importFiles => const [
          SingleActivator(LogicalKeyboardKey.keyO, meta: true),
          SingleActivator(LogicalKeyboardKey.keyO, control: true),
        ],
        _ => const [],
      };

  List<SingleActivator> bindings(
    Map<AppShortcut, String> changes, {
    bool rightToLeft = false,
  }) {
    final value = changes[this];
    if (value == null) return defaults(rightToLeft: rightToLeft);
    final binding = ShortcutChord.decode(value);
    return binding == null ? const [] : [binding];
  }

  String display(Map<AppShortcut, String> changes) {
    if (changes[this] == ShortcutChord.disabled) return tr('未设定');
    if (changes[this] == null && reader == ReaderShortcut.previousPage) {
      return '← / → · Page Up';
    }
    if (changes[this] == null && reader == ReaderShortcut.nextPage) {
      return tr('→ / ← · Page Down · 空格');
    }
    final keys = bindings(changes);
    if (reader == null) {
      final key = defaultTargetPlatform == TargetPlatform.windows
          ? keys.firstWhere((key) => key.control, orElse: () => keys.first)
          : keys.first;
      return ShortcutChord.display(key);
    }
    return keys.map(ShortcutChord.display).join(' · ');
  }

  static Map<ReaderShortcut, SingleActivator?> readerBindings(
    Map<AppShortcut, String> changes,
  ) => {
    for (final entry in changes.entries)
      ?entry.key.reader: ShortcutChord.decode(entry.value),
  };

  static Map<String, Object?> nativeMenu(Map<AppShortcut, String> changes) => {
    for (final action in values)
      if (action.reader == null)
        action.name: switch (action.bindings(changes).firstOrNull) {
          final chord? => ShortcutChord.nativeRegistration(chord),
          null => {'key': '', 'modifiers': <String>[]},
        },
  };

  static Map<AppShortcut, String> change(
    Map<AppShortcut, String> current,
    AppShortcut action,
    Object? value,
  ) {
    if (value == ShortcutChord.useDefaults) {
      final next = {...current}..remove(action);
      // A default may be in use by another customized shortcut.
      for (final entry in next.entries) {
        final binding = ShortcutChord.decode(entry.value);
        if (binding != null && action._reserves(binding)) {
          throw FormatException(
            trf('此快捷键已用于“{label}”。', {'label': entry.key.label}),
          );
        }
      }
      return Map.unmodifiable(next);
    }
    if (value == ShortcutChord.disabled) {
      return Map.unmodifiable({...current, action: ShortcutChord.disabled});
    }
    final chord = ShortcutChord.decode(value);
    if (chord == null) throw FormatException(tr('请使用可识别的按键组合。'));
    if (action.reader == null && !(chord.meta || chord.control || chord.alt)) {
      throw FormatException(tr('应用快捷键需要组合 ⌘、Control 或 Option。'));
    }
    final encoded = ShortcutChord.encode(chord)!;
    if (ShortcutChord.reserved.contains(encoded)) {
      throw FormatException(tr('此组合键由系统或文本编辑使用。'));
    }
    for (final other in values) {
      if (action == other) continue;
      final otherChange = current[other];
      final conflict = otherChange == null
          ? other._reserves(chord)
          : otherChange == encoded;
      if (conflict) {
        throw FormatException(trf('此快捷键已用于“{label}”。', {'label': other.label}));
      }
    }
    return Map.unmodifiable({...current, action: encoded});
  }

  bool _reserves(SingleActivator chord) =>
      [
        ...defaults(),
        if (reader == ReaderShortcut.previousPage ||
            reader == ReaderShortcut.nextPage)
          ...defaults(rightToLeft: true),
      ].any(
        (binding) =>
            ShortcutChord.encode(binding) == ShortcutChord.encode(chord),
      );

  static Map<AppShortcut, String> fromJson(Object? value) {
    if (value is! Map) return const {};
    // Load disables first so reassigned default keys remain available.
    var result = <AppShortcut, String>{
      for (final action in values)
        if (value[action.name] == ShortcutChord.disabled)
          action: ShortcutChord.disabled,
    };
    // Each saved custom binding replaces an existing default. Revalidate
    // conflicts against the saved map, not against the order of assignments.
    for (final action in values) {
      if (ShortcutChord.decode(value[action.name]) != null) {
        result[action] = ShortcutChord.disabled;
      }
    }
    for (final action in values) {
      final raw = value[action.name];
      if (ShortcutChord.decode(raw) == null) continue;
      try {
        result = Map.of(change(result, action, raw));
      } on FormatException {
        // Retain a disabled action when corrupt settings reserve its default.
      }
    }
    return Map.unmodifiable(result);
  }
}

abstract final class ShortcutChord {
  static const useDefaults = 'default';
  static const disabled = 'disabled';

  static const reserved = {
    'meta+space',
    'control+space',
    'meta+enter',
    'control+enter',
    'alt+f4',
    'meta+q',
    'meta+h',
    'alt+meta+h',
    'meta+m',
    'meta+w',
    'meta+z',
    'meta+shift+z',
    'meta+x',
    'meta+c',
    'meta+v',
    'meta+a',
    'alt+meta+shift+v',
    'control+meta+f',
    'control+z',
    'control+shift+z',
    'control+y',
    'control+x',
    'control+c',
    'control+v',
    'control+a',
  };

  static final _specialKeys = <String, (LogicalKeyboardKey, String, String)>{
    'left': (LogicalKeyboardKey.arrowLeft, '\uf702', '←'),
    'right': (LogicalKeyboardKey.arrowRight, '\uf703', '→'),
    'up': (LogicalKeyboardKey.arrowUp, '\uf700', '↑'),
    'down': (LogicalKeyboardKey.arrowDown, '\uf701', '↓'),
    'pageUp': (LogicalKeyboardKey.pageUp, '\uf72c', 'Page Up'),
    'pageDown': (LogicalKeyboardKey.pageDown, '\uf72d', 'Page Down'),
    'home': (LogicalKeyboardKey.home, '\uf729', 'Home'),
    'end': (LogicalKeyboardKey.end, '\uf72b', 'End'),
    'space': (LogicalKeyboardKey.space, ' ', '空格'),
    'enter': (LogicalKeyboardKey.enter, '\r', 'Return'),
    'backspace': (LogicalKeyboardKey.backspace, '\u007f', '⌫'),
    'delete': (LogicalKeyboardKey.delete, '\uf728', '⌦'),
    for (final (index, key) in const [
      LogicalKeyboardKey.f1,
      LogicalKeyboardKey.f2,
      LogicalKeyboardKey.f3,
      LogicalKeyboardKey.f4,
      LogicalKeyboardKey.f5,
      LogicalKeyboardKey.f6,
      LogicalKeyboardKey.f7,
      LogicalKeyboardKey.f8,
      LogicalKeyboardKey.f9,
      LogicalKeyboardKey.f10,
      LogicalKeyboardKey.f11,
      LogicalKeyboardKey.f12,
    ].indexed)
      'f${index + 1}': (
        key,
        String.fromCharCode(0xf704 + index),
        'F${index + 1}',
      ),
  };
  static const _characters = "abcdefghijklmnopqrstuvwxyz0123456789,-=./;'[]\\`";
  // The plus and minus on the number pad are built-in aliases.
  static final _keys = <String, LogicalKeyboardKey>{
    for (final char in _characters.split(''))
      char: LogicalKeyboardKey.findKeyByKeyId(char.codeUnitAt(0))!,
    for (final entry in _specialKeys.entries) entry.key: entry.value.$1,
  };
  static final _tokens = {
    for (final entry in _keys.entries) entry.value: entry.key,
  };
  static final nativeCaptureKeys = <String, String>{
    for (final char in _characters.split('')) char: char,
    for (final entry in _specialKeys.entries) entry.value.$2: entry.key,
  };

  static SingleActivator? decode(Object? value) {
    if (value is! String) return null;
    final parts = value.split('+');
    final key = _keys[parts.removeLast()];
    if (key == null ||
        parts.toSet().length != parts.length ||
        parts.any(
          (part) => !const {'control', 'alt', 'meta', 'shift'}.contains(part),
        )) {
      return null;
    }
    return SingleActivator(
      key,
      control: parts.contains('control'),
      alt: parts.contains('alt'),
      meta: parts.contains('meta'),
      shift: parts.contains('shift'),
      includeRepeats: false,
    );
  }

  static List<String> _modifiers(SingleActivator chord) => [
    if (chord.control) 'control',
    if (chord.alt) 'alt',
    if (chord.meta) 'meta',
    if (chord.shift) 'shift',
  ];

  static String? encode(SingleActivator chord) {
    final key = _tokens[chord.trigger];
    return key == null ? null : [..._modifiers(chord), key].join('+');
  }

  static String? record(KeyEvent event) {
    if (!_tokens.containsKey(event.logicalKey)) return null;
    final keyboard = HardwareKeyboard.instance;
    return encode(
      SingleActivator(
        event.logicalKey,
        control: keyboard.isControlPressed,
        alt: keyboard.isAltPressed,
        meta: keyboard.isMetaPressed,
        shift: keyboard.isShiftPressed,
      ),
    );
  }

  static String display(SingleActivator chord) {
    final key = _tokens[chord.trigger];
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    return [
      if (chord.control) 'Ctrl+',
      if (chord.alt) windows ? 'Alt+' : '⌥',
      if (chord.shift) windows ? 'Shift+' : '⇧',
      if (chord.meta) windows ? 'Win+' : '⌘',
      key == 'space'
          ? tr('空格')
          : _specialKeys[key]?.$3 ??
                key?.toUpperCase() ??
                chord.trigger.keyLabel,
    ].join();
  }

  static Map<String, Object?> nativeRegistration(SingleActivator chord) {
    final key = _tokens[chord.trigger];
    return {
      'key': _specialKeys[key]?.$2 ?? key ?? '',
      'modifiers': _modifiers(chord),
    };
  }
}
