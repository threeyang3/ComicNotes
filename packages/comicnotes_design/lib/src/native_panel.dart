import 'package:flutter/services.dart';
import 'modal_activity.dart';

/// One live AppKit panel per window; actions update content without closing it.
class CNNativePanel {
  CNNativePanel({
    required this.title,
    required this.items,
    required this.onAction,
    this.closeLabel,
    this.parentSettings = false,
    this.glassBackground = false,
    this.dismissOnOutsideClick = false,
  });
  final String title;
  final String? closeLabel;
  List<Map<String, Object?>> items;
  final Future<void> Function(String id, Object? value) onAction;
  final bool parentSettings;
  final bool glassBackground;
  final bool dismissOnOutsideClick;
  static const _channel = MethodChannel('comicnotes/panel');
  static CNNativePanel? _active;
  bool _open = false;
  Future<String?> show() async {
    if (_active != null) throw StateError('A native panel is already open');
    _active = this;
    _open = true;
    final releaseModal = CNModalActivity.begin();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'action' && identical(_active, this)) {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        await onAction(args['id'] as String, args['value']);
      }
    });
    try {
      return await _channel.invokeMethod<String>('show', {
        'title': title,
        if (closeLabel != null) 'closeLabel': closeLabel,
        'items': items,
        if (parentSettings) 'parentSettings': true,
        if (glassBackground) 'glassBackground': true,
        if (dismissOnOutsideClick) 'dismissOnOutsideClick': true,
      });
    } finally {
      releaseModal();
      _open = false;
      if (identical(_active, this)) {
        _active = null;
        _channel.setMethodCallHandler(null);
      }
    }
  }

  Future<void> update(List<Map<String, Object?>> value) async {
    items = value;
    if (_open) await _channel.invokeMethod<void>('update', {'items': items});
  }

  Future<String?> directory(String prompt) =>
      _channel.invokeMethod<String>('directory', {'prompt': prompt});

  Future<String?> file(String prompt, {required String extension}) => _channel
      .invokeMethod<String>('file', {'prompt': prompt, 'extension': extension});

  Future<void> close([String? result]) async {
    if (_open) await _channel.invokeMethod<void>('close', {'result': result});
  }
}
