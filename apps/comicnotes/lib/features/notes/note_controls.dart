import 'dart:convert';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A compact pop-up row, using an AppKit menu when native controls are present.
class NotePopup<T> extends StatelessWidget {
  const NotePopup({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onSelected,
  });
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    List<PopupMenuEntry<T>> entries(BuildContext _) => [
      for (final option in options.entries)
        CNCheckedMenuItem<T>(
          value: option.key,
          checked: option.key == value,
          child: Text(option.value),
        ),
    ];
    final text = Text(
      options[value] ?? '',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13),
    );
    final field = Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(color: CNPalette.of(context).separator, width: .5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Expanded(child: text),
          const Icon(CupertinoIcons.chevron_down, size: 11),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        if (CNNativeGlass.available)
          _NativeNotePopup<T>(
            label: label,
            value: value,
            options: options,
            onSelected: onSelected,
          )
        else
          CNPopupMenuButton<T>(
            tooltip: label,
            onSelected: onSelected,
            itemBuilder: entries,
            child: field,
          ),
      ],
    );
  }
}

/// The full field is an NSPopUpButton, including its label and keyboard focus.
class _NativeNotePopup<T> extends StatefulWidget {
  const _NativeNotePopup({
    required this.label,
    required this.value,
    required this.options,
    required this.onSelected,
  });
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onSelected;
  @override
  State<_NativeNotePopup<T>> createState() => _NativeNotePopupState<T>();
}

class _NativeNotePopupState<T> extends State<_NativeNotePopup<T>> {
  MethodChannel? _channel;
  VoidCallback? _releaseMenu;
  List<T>? _menuOptions;
  ValueChanged<T>? _menuSelection;
  Object? _menuSession;
  bool _pendingUpdate = false;

  void _menuClosed({bool flushUpdate = true}) {
    _releaseMenu?.call();
    _releaseMenu = null;
    _menuOptions = null;
    _menuSelection = null;
    _menuSession = null;
    if (_pendingUpdate && flushUpdate) {
      _pendingUpdate = false;
      _channel?.invokeMethod<void>('update', _params(widget));
    }
  }

  Map<String, Object?> _params(_NativeNotePopup<T> popup) => {
    'background': false,
    'radius': 6,
    'items': [
      {
        'id': 'popup',
        'kind': 'menu',
        'presentation': 'popup',
        'label': popup.label,
        'symbol': 'chevron.down',
        'enabled': true,
        'options': [
          for (final (index, entry) in popup.options.entries.indexed)
            {
              'id': '$index',
              'label': entry.value,
              'checked': entry.key == popup.value,
              'enabled': true,
            },
        ],
      },
    ],
  };
  @override
  void didUpdateWidget(covariant _NativeNotePopup<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (jsonEncode(_params(oldWidget)) != jsonEncode(_params(widget))) {
      if (_releaseMenu != null) {
        _pendingUpdate = true;
      } else {
        _channel?.invokeMethod<void>('update', _params(widget));
      }
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _menuClosed(flushUpdate: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 34,
    child: AppKitView(
      viewType: 'comicnotes/native-glass',
      creationParams: _params(widget),
      creationParamsCodec: const StandardMessageCodec(),
      onPlatformViewCreated: (id) {
        _channel = MethodChannel('comicnotes/native-glass/$id');
        _channel!.setMethodCallHandler((call) async {
          if (!mounted) return;
          final arguments = call.arguments;
          final session = arguments is Map ? arguments['session'] : null;
          if (call.method == 'menuOpened') {
            final previous = _releaseMenu;
            if (previous != null && _menuSession == session) return;
            _releaseMenu = CNModalActivity.begin();
            _menuSession = session;
            if (previous == null) {
              _menuOptions = widget.options.keys.toList(growable: false);
              _menuSelection = widget.onSelected;
            }
            previous?.call();
            return;
          }
          if (call.method == 'menuClosed') {
            if (_releaseMenu == null || session != _menuSession) return;
            _menuClosed();
            return;
          }
          if (call.method != 'action' || call.arguments is! Map) {
            return;
          }
          if (session != null && session != _menuSession) return;
          final options = _menuOptions ?? widget.options.keys.toList();
          final onSelected = _menuSelection ?? widget.onSelected;
          final index = int.tryParse('${(call.arguments as Map)['id']}');
          if (index == null || index < 0 || index >= options.length) {
            return;
          }
          onSelected(options[index]);
        });
      },
    ),
  );
}

InputDecoration noteFieldDecoration(
  BuildContext context, {
  String? hintText,
  Widget? prefixIcon,
  Widget? suffixIcon,
}) => InputDecoration(
  hintText: hintText,
  prefixIcon: prefixIcon,
  suffixIcon: suffixIcon,
  isDense: true,
  filled: true,
  fillColor: Theme.of(context).colorScheme.surface,
  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
  hintStyle: TextStyle(fontSize: 12, color: CNPalette.of(context).textTertiary),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: CNPalette.of(context).separator),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: CNPalette.of(context).separator),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: CNPalette.of(context).accent, width: 1.5),
  ),
);

ButtonStyle notePrimaryButtonStyle() => FilledButton.styleFrom(
  minimumSize: const Size(68, 30),
  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
);

ButtonStyle noteSecondaryButtonStyle() => TextButton.styleFrom(
  minimumSize: const Size(60, 30),
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
);

/// Rich-content sheets share the same hierarchy as the AppKit forms: a clear
/// heading, scrollable content, and a persistent trailing action row.
class NoteSheet extends StatelessWidget {
  const NoteSheet({
    super.key,
    required this.title,
    required this.content,
    this.subtitle,
    this.actions = const [],
    this.width = 460,
    this.height,
  });
  final String title;
  final String? subtitle;
  final Widget content;
  final List<Widget> actions;
  final double width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return FilledButtonTheme(
      data: FilledButtonThemeData(style: notePrimaryButtonStyle()),
      child: TextButtonTheme(
        data: TextButtonThemeData(style: noteSecondaryButtonStyle()),
        child: CNDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 28,
          ),
          constraints: BoxConstraints(
            maxWidth: width,
            maxHeight:
                height ??
                (MediaQuery.sizeOf(context).height - 56).clamp(180, 780),
          ),
          scrollable: false,
          titlePadding: EdgeInsets.zero,
          contentPadding: EdgeInsets.zero,
          actionsPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 14,
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
          ),
          content: SizedBox(width: width, height: height, child: content),
          actions: actions,
        ),
      ),
    );
  }
}
