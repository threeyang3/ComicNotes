import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'epub_resource_loader.dart';

export 'epub_resource_loader.dart' show NativeEpubResource;

/// Commands target only the currently attached EPUB view. No browser, server,
/// background worker or archive is opened when the controller is constructed.
class NativeEpubController {
  _NativeEpubViewState? _view;
  bool _disposed = false;
  Future<void>? _shutdownFuture;

  Future<void> next() async => _view?._command('next');
  Future<void> previous() async => _view?._command('previous');
  Future<void> display(String hrefOrCfi) async =>
      _view?._command('display', {'target': hrefOrCfi});
  Future<void> updateSettings(Map<String, Object?> settings) async =>
      _view?._command('settings', normalizeEpubSettings(settings));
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

/// An on-demand WKWebView on macOS/iPadOS. Give each document its own widget key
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
    this.onError,
    this.onReady,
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
  final ValueChanged<String>? onError;
  final VoidCallback? onReady;

  static bool get supported =>
      !kIsWeb &&
      {
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }.contains(defaultTargetPlatform);

  @override
  State<NativeEpubView> createState() => _NativeEpubViewState();
}

class _NativeEpubViewState extends State<NativeEpubView> {
  static const _viewType = 'comicnotes/epub-view';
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
      throw StateError('EPUB 控制器已关闭或正在被另一阅读器使用。');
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
    if (!NativeEpubView.supported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed) {
          widget.onError?.call('文字 EPUB 阅读目前支持 macOS 和 iPadOS。');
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
      widget.onError?.call('书籍已变更，请重新打开阅读器。');
      return;
    }
    _loader.readResource = widget.readResource;
    if (!mapEquals(oldWidget.settings, widget.settings)) {
      unawaited(
        widget.controller.updateSettings(widget.settings).catchError((
          Object e,
        ) {
          if (mounted && !_closed) widget.onError?.call('阅读设置未能应用，请重试。');
        }),
      );
    }
  }

  Future<void> _created(int id) async {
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
    try {
      await channel.invokeMethod<void>('start', {
        'packagePath': widget.packagePath,
        'settings': normalizeEpubSettings(widget.settings),
        'initialLocation': widget.initialLocation,
      });
    } on PlatformException catch (error) {
      if (mounted && !_closed) {
        widget.onError?.call(error.message ?? 'EPUB 阅读器未能启动。');
      }
    } on MissingPluginException {
      if (mounted && !_closed) {
        widget.onError?.call('EPUB 阅读器未能启动，请重新打开应用。');
      }
    }
  }

  Future<Object?> _fromNative(MethodCall call) async {
    if (_closed) throw PlatformException(code: 'epub_closed');
    switch (call.method) {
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
            message: '书籍资源读取失败，请检查文件或网络后重试。',
          );
        }
      case 'location':
        if (call.arguments case final Map value) {
          widget.onLocation?.call(Map<String, Object?>.from(value));
        }
      case 'ready':
        _ready = true;
        final pendingSettings = _pendingSettings;
        _pendingSettings = null;
        if (pendingSettings != null) {
          unawaited(
            _command('settings', pendingSettings).catchError((Object _) {
              if (mounted && !_closed) widget.onError?.call('阅读设置未能应用，请重试。');
              return null;
            }),
          );
        }
        widget.onReady?.call();
      case 'error':
        widget.onError?.call(
          call.arguments is String
              ? call.arguments as String
              : 'EPUB 页面显示失败，请重新打开。',
        );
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
    return _channel?.invokeMethod<Object?>('command', {
      'name': name,
      if (args != null) 'arguments': args,
    });
  }

  Future<void> _shutdown() {
    final closing = _closing ??= _close();
    _controller._shutdownFuture = closing;
    return closing;
  }

  Future<void> _close() async {
    _closed = true;
    _pendingSettings = null;
    final native = _channel;
    final draining = _loader.close();
    try {
      await native?.invokeMethod<void>('dispose');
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
      _ => const Center(child: Text('文字 EPUB 阅读目前支持 macOS 和 iPadOS。')),
    };
  }
}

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
  };
}
