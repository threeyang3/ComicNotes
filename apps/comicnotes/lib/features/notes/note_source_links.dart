import 'package:flutter/services.dart';

/// Installs the live handler before draining the native cold-start inbox.
class NoteSourceLinks {
  NoteSourceLinks({
    required this.onOpen,
    MethodChannel channel = const MethodChannel('comicnotes/source-links'),
  }) : _channel = channel;
  final Future<void> Function(String) onOpen;
  final MethodChannel _channel;
  bool _closed = false;
  bool _ready = false;
  Future<void> start() async {
    var receivedLiveLink = false;
    _channel.setMethodCallHandler((call) async {
      if (!_closed && call.method == 'open' && call.arguments is String) {
        receivedLiveLink = true;
        await onOpen(call.arguments as String);
      }
    });
    try {
      final pending = await _channel.invokeMethod<String>('ready');
      _ready = true;
      if (!_closed && !receivedLiveLink && pending != null) {
        await onOpen(pending);
      }
    } on MissingPluginException {
      // Compatible platforms do not register the macOS URL scheme.
    }
  }

  void dispose() {
    _closed = true;
    _channel.setMethodCallHandler(null);
    if (_ready) _channel.invokeMethod<void>('pause').catchError((Object _) {});
  }
}
