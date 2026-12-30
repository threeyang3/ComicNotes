import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'epub_resource_loader.dart';

export 'epub_resource_loader.dart' show NativeEpubResource;

/// Commands target only the currently attached EPUB view. No browser, server,
/// background worker or archive is opened when the controller is constructed.
class NativeEpubController {
  /// Bounds visual marks; applications may retain more notes in their store.
  static const maximumHighlights = 2000;

  _NativeEpubViewState? _view;
  bool _disposed = false;
  Future<void>? _shutdownFuture;
  Future<void> _highlightQueue = Future<void>.value();

  Future<void> next() async => _view?._command('next');
  Future<void> previous() async => _view?._command('previous');
  Future<void> display(String hrefOrCfi) async =>
      _view?._command('display', {'target': hrefOrCfi});
  Future<void> updateSettings(Map<String, Object?> settings) async =>
      _view?._command('settings', normalizeEpubSettings(settings));

  /// Adds or replaces one highlight without changing the reading location.
  /// Persist the selection's CFI with the book revision; reload saved highlights
  /// after [NativeEpubView.onReady]. Commands are serialized for large note lists.
  Future<void> highlight({
    required String id,
    required String cfi,
    String color = 'yellow',
  }) {
    final value = normalizeEpubHighlight(id: id, cfi: cfi, color: color);
    return _highlightCommand('highlight', value);
  }

  Future<void> removeHighlight(String id) {
    if (id.isEmpty || id.length > 128 || id.contains(RegExp(r'[\x00-\x1f]'))) {
      throw ArgumentError.value(id, 'id', 'Invalid EPUB highlight ID');
    }
    return _highlightCommand('removeHighlight', {'id': id});
  }

  Future<void> clearHighlights() => _highlightCommand('clearHighlights');
  Future<void> clearSelection() async => _view?._command('clearSelection');

  Future<void> _highlightCommand(
    String name, [
    Map<String, Object?>? arguments,
  ]) {
    final operation = _highlightQueue.then((_) async {
      if (!_disposed) await _view?._command(name, arguments);
    });
    _highlightQueue = operation.catchError((Object _) {});
    return operation;
  }

  Future<Map<String, Object?>?> location() async {
    final value = await _view?._command('location');
    return value is Map ? Map<String, Object?>.from(value) : null;
  }

  /// Call before releasing the application's document when leaving the reader.
  /// The view's own dispose invokes this cleanup too, and repeated calls are safe.
  Future<void> dispose() async {
    _disposed = true;
    await (_view?._shutdown() ?? _shutdownFuture);
  }
}

/// An on-demand system web view. Give each document its own widget key
/// and controller; only individual resources cross the platform channel.
class NativeEpubView extends StatefulWidget {
  const NativeEpubView({
    super.key,
    required this.controller,
    required this.packagePath,
    required this.readResource,
    this.settings = const {},
    this.initialLocation,
    this.onLocation,
    this.onSelection,
    this.onError,
    this.onReady,
    this.desktopVisible = true,
    this.onEscapePressed,
  });

  final NativeEpubController controller;

  /// Decoded archive-relative OPF path, such as `OPS/package.opf`.
  final String packagePath;

  /// Receives a canonical archive path after exactly one URI decoding step.
  final Future<NativeEpubResource> Function(String path) readResource;
  final Map<String, Object?> settings;
  final Map<String, Object?>? initialLocation;

  /// Includes a semantic `cfi` and URI-encoded archive-root `href`. Use either
  /// with [NativeEpubController.display]; never decode the saved href.
  final ValueChanged<Map<String, Object?>>? onLocation;

  /// A bounded selection: `cfi` range, encoded archive-root `href`, exact `text`,
  /// `prefix`/`suffix` context and `spineIndex`. Null means the selection cleared.
  /// Selection does not move the reader or disable native selection/copy.
  final ValueChanged<Map<String, Object?>?>? onSelection;
  final ValueChanged<String>? onError;
  final VoidCallback? onReady;

  /// A Windows child window is painted separately from the Flutter reader.
  /// The reader hides it while an in-page panel or error covers this surface.
  final bool desktopVisible;

  /// The Windows WebView handles keyboard events while it has native focus.
  final VoidCallback? onEscapePressed;

  static bool get _windowsSurface =>
      !kIsWeb &&
      Platform.isWindows &&
      defaultTargetPlatform == TargetPlatform.windows;

  static bool get supported =>
      !kIsWeb &&
      (Platform.isAndroid ||
          _windowsSurface ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  State<NativeEpubView> createState() => _NativeEpubViewState();
}

class _NativeEpubViewState extends State<NativeEpubView> {
  static const _viewType = 'comicnotes/epub-view';
  static const _desktopHost = MethodChannel('comicnotes/epub-surface');
  final _surfaceKey = GlobalKey();
  final _windowsCommands = <String, Completer<Object?>>{};
  int _nextCommand = 0;
  bool _boundsScheduled = false;
  bool _desktopCreated = false;
  bool _routeCurrent = true;
  Map<String, Object?>? _lastBounds;
  late final String _session;
  late final EpubResourceLoader _loader;
  late final NativeEpubController _controller;
  MethodChannel? _channel;
  Future<void>? _closing;
  Map<String, Object?>? _pendingSettings;
  bool _closed = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    if (widget.controller._disposed || widget.controller._view != null) {
      throw StateError(tr('EPUB 控制器已关闭或正在被另一阅读器使用。'));
    }
    _controller = widget.controller;
    _controller._view = this;
    final random = Random.secure();
    _session = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    _loader = EpubResourceLoader(
      session: _session,
      readResource: widget.readResource,
    );
    AppLocale.addListener(_applySettings);
    if (NativeEpubView._windowsSurface) {
      _desktopCreating = _createWindowsSurface();
      unawaited(_desktopCreating);
    } else if (!NativeEpubView.supported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed) {
          widget.onError?.call(tr('当前平台不支持文字 EPUB 阅读。'));
        }
      });
    }
  }

  @override
  void didUpdateWidget(NativeEpubView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.packagePath != widget.packagePath) {
      unawaited(_shutdown());
      widget.onError?.call(tr('书籍已变更，请重新打开阅读器。'));
      return;
    }
    _loader.readResource = widget.readResource;
    if (!mapEquals(oldWidget.settings, widget.settings)) _applySettings();
  }

  void _applySettings() {
    if (_closed) return;
    unawaited(
      _controller.updateSettings(widget.settings).catchError((Object _) {
        if (mounted && !_closed) widget.onError?.call(tr('阅读设置未能应用，请重试。'));
      }),
    );
  }

  Future<void> _createWindowsSurface() async {
    try {
      await _desktopHost.invokeMethod<void>('create', _session);
      if (_closed || !mounted) {
        await _desktopHost.invokeMethod<void>('dispose', _session);
        return;
      }
      _desktopCreated = true;
      await _attach(_session, windows: true);
    } on PlatformException catch (error) {
      if (mounted && !_closed) {
        widget.onError?.call(epubHostErrorMessage(error.code, starting: true));
      }
    } on MissingPluginException {
      if (mounted && !_closed) {
        widget.onError?.call(tr('EPUB 阅读器未能启动，请重新打开应用。'));
      }
    }
  }

  Future<void> _created(int id) => _attach('$id');

  Future<void> _attach(String id, {bool windows = false}) async {
    final channel = MethodChannel('comicnotes/epub-view/$id');
    if (_closed || !mounted) {
      try {
        await channel.invokeMethod<void>('dispose');
      } on PlatformException {
        // A delayed creation callback can follow native view disposal.
      } on MissingPluginException {
        // Flutter already removed the platform-view channel.
      }
      return;
    }
    _channel = channel;
    channel.setMethodCallHandler(_fromNative);
    if (windows) _scheduleWindowsBounds();
    try {
      final configuration = {
        'packagePath': widget.packagePath,
        'settings': normalizeEpubSettings(widget.settings),
        'initialLocation': widget.initialLocation,
      };
      await channel.invokeMethod<void>(
        'start',
        windows ? jsonEncode(configuration) : configuration,
      );
    } on PlatformException catch (error) {
      if (mounted && !_closed) {
        widget.onError?.call(epubHostErrorMessage(error.code, starting: true));
      }
    } on MissingPluginException {
      if (mounted && !_closed) {
        widget.onError?.call(tr('EPUB 阅读器未能启动，请重新打开应用。'));
      }
    }
  }

  Future<Object?> _fromNative(MethodCall call) async {
    if (_closed) throw PlatformException(code: 'epub_closed');
    switch (call.method) {
      case 'jsonEvent':
        return _windowsEvent(call.arguments);
      case 'readResource':
        final arguments = call.arguments;
        if (arguments is! Map || arguments['url'] is! String) {
          throw PlatformException(code: 'epub_invalid_resource');
        }
        try {
          final resource = await _loader.readUrl(arguments['url'] as String);
          return {'bytes': resource.bytes, 'mimeType': resource.mimeType};
        } catch (_) {
          throw PlatformException(
            code: 'epub_resource_unavailable',
            message: tr('书籍资源读取失败，请检查文件或网络后重试。'),
          );
        }
      case 'location':
        if (call.arguments case final Map value) {
          widget.onLocation?.call(Map<String, Object?>.from(value));
        }
      case 'selection':
        try {
          widget.onSelection?.call(normalizeEpubSelection(call.arguments));
        } on FormatException {
          // Invalid or oversized events cannot become persisted text anchors.
        }
      case 'ready':
        _ready = true;
        if (NativeEpubView._windowsSurface) _scheduleWindowsBounds();
        final pendingSettings = _pendingSettings;
        _pendingSettings = null;
        if (pendingSettings != null) {
          unawaited(
            _command('settings', pendingSettings).catchError((Object _) {
              if (mounted && !_closed)
                widget.onError?.call(tr('阅读设置未能应用，请重试。'));
              return null;
            }),
          );
        }
        widget.onReady?.call();
      case 'error':
        widget.onError?.call(epubHostErrorMessage(call.arguments));
      default:
        throw MissingPluginException('Unknown EPUB event: ${call.method}');
    }
    return null;
  }

  Future<Object?> _command(String name, [Map<String, Object?>? args]) async {
    if (_closed) return null;
    if (name == 'settings' && !_ready) {
      _pendingSettings = args;
      return null;
    }
    final channel = _channel;
    if (channel == null) return null;
    final command = {'name': name, if (args != null) 'arguments': args};
    if (!NativeEpubView._windowsSurface) {
      return channel.invokeMethod<Object?>('command', command);
    }
    if (!_ready) return null;
    if (_windowsCommands.length >= 32) {
      throw PlatformException(
        code: 'epub_command_busy',
        message: tr('EPUB 操作过多，请稍后重试。'),
      );
    }
    final id = '${++_nextCommand}';
    final response = _windowsCommands[id] = Completer<Object?>();
    try {
      final values = await Future.wait<Object?>([
        channel.invokeMethod<Object?>(
          'command',
          jsonEncode({...command, 'id': id}),
        ),
        response.future.timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw PlatformException(
            code: 'epub_command_timeout',
            message: tr('EPUB 阅读操作超时，请重试。'),
          ),
        ),
      ], eagerError: true);
      return values.last;
    } finally {
      _windowsCommands.remove(id);
      if (!response.isCompleted) response.complete();
    }
  }

  Future<Object?> _windowsEvent(Object? payload) async {
    if (!NativeEpubView._windowsSurface || payload is! String) return null;
    final Object? event;
    try {
      event = jsonDecode(payload);
    } on FormatException {
      return null;
    }
    if (event is! Map || event['kind'] is! String) return null;
    final kind = event['kind'] as String;
    if (kind == 'escape') {
      if (_ready && widget.desktopVisible && _routeCurrent) {
        widget.onEscapePressed?.call();
      }
      return null;
    }
    if (kind == 'commandResult') {
      final pending = _windowsCommands[event['id']];
      if (pending == null || pending.isCompleted) return null;
      if (event['error'] == true) {
        pending.completeError(
          PlatformException(
            code: 'epub_command_failed',
            message: tr('EPUB 阅读操作未完成，请重试。'),
          ),
        );
      } else {
        pending.complete(event['value']);
      }
    } else if (const {
      'ready',
      'location',
      'selection',
      'error',
    }.contains(kind)) {
      return _fromNative(MethodCall(kind, event['value']));
    }
    return null;
  }

  void _scheduleWindowsBounds() {
    if (_boundsScheduled || _closed) return;
    _boundsScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _boundsScheduled = false;
      if (mounted && !_closed) unawaited(_updateWindowsBounds());
    });
    binding.ensureVisualUpdate();
  }

  Future<void> _updateWindowsBounds() async {
    final channel = _channel;
    final box = _surfaceKey.currentContext?.findRenderObject();
    if (channel == null || box is! RenderBox || !box.hasSize) return;
    final scale = View.of(context).devicePixelRatio;
    final topLeft = box.localToGlobal(Offset.zero);
    final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero));
    if (!topLeft.isFinite || !bottomRight.isFinite) return;
    final bounds = <String, Object?>{
      'left': (topLeft.dx * scale).round(),
      'top': (topLeft.dy * scale).round(),
      'right': (bottomRight.dx * scale).round(),
      'bottom': (bottomRight.dy * scale).round(),
      'visible': _ready && widget.desktopVisible && _routeCurrent,
    };
    if (mapEquals(_lastBounds, bounds)) return;
    _lastBounds = bounds;
    try {
      await channel.invokeMethod<void>('bounds', bounds);
    } on MissingPluginException {
      // Geometry can follow the native session's disposal.
    } on PlatformException {
      if (mounted && !_closed) {
        widget.onError?.call(tr('EPUB 页面无法调整大小。'));
      }
    }
  }

  Future<void> _shutdown() {
    final closing = _closing ??= _close();
    _controller._shutdownFuture = closing;
    return closing;
  }

  Future<void>? _desktopCreating;

  Future<void> _close() async {
    _closed = true;
    AppLocale.removeListener(_applySettings);
    _pendingSettings = null;
    final creating = _desktopCreating;
    if (creating != null) {
      try {
        await creating;
      } catch (_) {}
    }
    final native = _channel;
    for (final response in _windowsCommands.values) {
      if (!response.isCompleted) response.complete();
    }
    final draining = _loader.close();
    try {
      if (_desktopCreated) {
        _desktopCreated = false;
        await _desktopHost.invokeMethod<void>('dispose', _session);
      } else if (!NativeEpubView._windowsSurface) {
        await native?.invokeMethod<void>('dispose');
      }
    } on PlatformException {
      // Native view teardown can race Flutter platform-view disposal.
    } on MissingPluginException {
      // The platform view has already been removed.
    } finally {
      await draining;
      native?.setMethodCallHandler(null);
      _channel = null;
    }
  }

  @override
  void dispose() {
    unawaited(_shutdown());
    if (identical(_controller._view, this)) _controller._view = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (NativeEpubView._windowsSurface) {
      _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
      _scheduleWindowsBounds();
      return _EpubWindowsSurface(
        key: _surfaceKey,
        onPaint: _scheduleWindowsBounds,
        child: const SizedBox.expand(),
      );
    }
    final arguments = <String, Object>{'session': _session};
    return switch (defaultTargetPlatform) {
      TargetPlatform.macOS when !kIsWeb => AppKitView(
        viewType: _viewType,
        layoutDirection: TextDirection.ltr,
        creationParams: arguments,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _created,
      ),
      TargetPlatform.iOS when !kIsWeb => UiKitView(
        viewType: _viewType,
        layoutDirection: TextDirection.ltr,
        creationParams: arguments,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _created,
      ),
      TargetPlatform.android when !kIsWeb && Platform.isAndroid => AndroidView(
        viewType: _viewType,
        layoutDirection: TextDirection.ltr,
        creationParams: arguments,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _created,
      ),
      _ => Center(child: Text(tr('当前平台不支持文字 EPUB 阅读。'))),
    };
  }
}

class _EpubWindowsSurface extends SingleChildRenderObjectWidget {
  const _EpubWindowsSurface({
    super.key,
    required this.onPaint,
    required super.child,
  });

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _EpubWindowsRenderBox(onPaint);

  @override
  void updateRenderObject(BuildContext context, _EpubWindowsRenderBox box) {
    box.onPaint = onPaint;
  }
}

class _EpubWindowsRenderBox extends RenderProxyBox {
  _EpubWindowsRenderBox(this.onPaint);

  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPaint();
  }
}

/// Host events carry stable codes. Never display arbitrary web content or
/// native diagnostics as user-facing text.
String epubHostErrorMessage(Object? code, {bool starting = false}) =>
    switch (code) {
      'epub_webview' when Platform.isAndroid => tr(
        '请启用并更新 Android 系统 WebView 后重新打开文字 EPUB。',
      ),
      'epub_webview' => tr('请确认已安装 Microsoft Edge WebView2 运行时，再返回重试。'),
      'epub_protection' => tr('EPUB 本地资源保护未能初始化，请重新打开。'),
      'epub_terminated' => tr('系统已回收阅读页面，请退出后重新打开，阅读进度已保留。'),
      'epub_content' => tr('EPUB 页面显示失败，请检查文件或网络后重试。'),
      'epub_start' => tr('EPUB 阅读器未能启动。'),
      _ => starting ? tr('EPUB 阅读器未能启动。') : tr('EPUB 页面显示失败，请重新打开。'),
    };

/// Only known bounded values reach the JS style bridge; no user-provided CSS,
/// URLs or font downloads are accepted by this interface.
Map<String, Object?> normalizeEpubSettings(Map<String, Object?> input) {
  double number(String key, double fallback, double minimum, double maximum) {
    final value = input[key];
    return value is num && value.isFinite
        ? value.toDouble().clamp(minimum, maximum)
        : fallback;
  }

  String choice(String key, String fallback, Set<String> values) =>
      values.contains(input[key]) ? input[key] as String : fallback;

  return {
    // Never take the host UI language from the book or saved typography.
    'uiLanguage': AppLocale.current.code,
    'fontSize': number('fontSize', 20, 12, 40),
    'lineHeight': number('lineHeight', 1.7, 1.2, 2.4),
    'margin': number('margin', 24, 8, 64),
    'fontFamily': choice('fontFamily', 'system', {
      'publisher',
      'system',
      'serif',
      'sans',
    }),
    'theme': choice('theme', 'paper', {'paper', 'light', 'dark'}),
    'flow': choice('flow', 'paginated', {'paginated', 'scrolled'}),
    'imageZoom': input['imageZoom'] is bool ? input['imageZoom'] : true,
  };
}

/// Validates native selection events before the application stores an anchor.
Map<String, Object?>? normalizeEpubSelection(Object? value) {
  if (value == null) return null;
  if (value is! Map) throw const FormatException('Invalid EPUB selection');
  final cfi = value['cfi'];
  final href = value['href'];
  final text = value['text'];
  final prefix = value['prefix'];
  final suffix = value['suffix'];
  final index = value['spineIndex'];
  if (!_isEpubRangeCfi(cfi) ||
      href is! String ||
      href.isEmpty ||
      href.length > 8192 ||
      text is! String ||
      text.trim().isEmpty ||
      text.length > 8192 ||
      prefix is! String ||
      prefix.length > 128 ||
      suffix is! String ||
      suffix.length > 128 ||
      index is! num ||
      !index.isFinite ||
      index != index.truncateToDouble() ||
      index < 0 ||
      index > 100000) {
    throw const FormatException('Invalid EPUB selection');
  }
  final uri = Uri.tryParse(href);
  final List<String> rawSegments;
  try {
    rawSegments = href.split('/').map(Uri.decodeComponent).toList();
  } on ArgumentError {
    throw const FormatException('Invalid EPUB selection href');
  }
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasQuery ||
      uri.hasFragment ||
      href.startsWith('/') ||
      href.contains('\\') ||
      rawSegments.any(
        (part) =>
            part.isEmpty ||
            part == '.' ||
            part == '..' ||
            part.contains('/') ||
            part.contains('\\') ||
            part.contains(RegExp(r'[\x00-\x1f\x7f]')),
      )) {
    throw const FormatException('Invalid EPUB selection href');
  }
  return {
    'cfi': cfi,
    'href': href,
    'text': text,
    'prefix': prefix,
    'suffix': suffix,
    'spineIndex': index.toInt(),
  };
}

Map<String, Object?> normalizeEpubHighlight({
  required String id,
  required String cfi,
  String color = 'yellow',
}) {
  if (id.isEmpty ||
      id.length > 128 ||
      id.contains(RegExp(r'[\x00-\x1f]')) ||
      !_isEpubRangeCfi(cfi) ||
      !{'yellow', 'green', 'blue', 'pink'}.contains(color)) {
    throw ArgumentError('Invalid EPUB highlight');
  }
  return {'id': id, 'cfi': cfi, 'color': color};
}

bool _isEpubRangeCfi(Object? value) =>
    value is String &&
    value.length <= 8192 &&
    value.startsWith('epubcfi(') &&
    value.endsWith(')') &&
    value.contains(',') &&
    !value.contains(RegExp(r'[\x00-\x1f\x7f]'));
