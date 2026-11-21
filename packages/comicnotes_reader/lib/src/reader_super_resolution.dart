import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum ReaderSuperResolutionStatus {
  unavailable,
  missing,
  installing,
  ready,
  removing,
}

typedef ReaderSuperResolutionPage = ({int page, Uint8List bytes});

/// Owns the enhanced images for the visible and next warmed pages.
class ReaderSuperResolutionController extends ChangeNotifier {
  ReaderSuperResolutionController({
    MethodChannel channel = const MethodChannel(
      'comicnotes/reader-super-resolution',
    ),
  }) : _channel = channel;

  final MethodChannel _channel;
  var _status = ReaderSuperResolutionStatus.unavailable;
  var _enabled = false;
  var _disposed = false;
  Future<void>? _initialization;
  Map<int, _PageRequest> _targets = {};
  _PageRequest? _running;

  ReaderSuperResolutionStatus get status => _status;
  bool get enabled => _enabled;
  int? get processingPage {
    final running = _running;
    return running != null && _retains(running) ? running.page : null;
  }

  Future<void> initialize() => _initialization ??= _readStatus();

  Future<void> _readStatus() async {
    if (_disposed) return;
    try {
      final name = await _channel.invokeMethod<String>('status');
      if (_disposed) return;
      final status = switch (name) {
        'missing' => ReaderSuperResolutionStatus.missing,
        'ready' => ReaderSuperResolutionStatus.ready,
        _ => ReaderSuperResolutionStatus.unavailable,
      };
      if (_status == status) return;
      _status = status;
      notifyListeners();
    } catch (_) {
      // A platform without the channel keeps the original image path.
    }
  }

  Future<void> install() => _changeModel(installing: true);
  Future<void> remove() => _changeModel(installing: false);

  Future<void> _changeModel({required bool installing}) async {
    final before = installing
        ? ReaderSuperResolutionStatus.missing
        : ReaderSuperResolutionStatus.ready;
    if (_disposed || _status != before) return;
    _enabled = false;
    _replaceTargets({});
    _status = installing
        ? ReaderSuperResolutionStatus.installing
        : ReaderSuperResolutionStatus.removing;
    notifyListeners();
    try {
      await _channel.invokeMethod<void>(installing ? 'install' : 'remove');
    } catch (_) {
      if (!_disposed) {
        _status = before;
        notifyListeners();
      }
      rethrow;
    }
    if (_disposed) return;
    _status = installing
        ? ReaderSuperResolutionStatus.ready
        : ReaderSuperResolutionStatus.missing;
    notifyListeners();
  }

  void setEnabled(bool value) {
    if (_disposed || _status != ReaderSuperResolutionStatus.ready) return;
    if (_enabled == value) return;
    _enabled = value;
    if (!value) _replaceTargets({});
    notifyListeners();
  }

  void setTargets(List<ReaderSuperResolutionPage> pages) {
    if (!_enabled || _disposed) return;
    final next = <int, _PageRequest>{};
    for (final page in pages.take(2)) {
      if (page.bytes.isEmpty || next.containsKey(page.page)) continue;
      final current = _targets[page.page];
      next[page.page] = current != null && identical(current.bytes, page.bytes)
          ? current
          : _PageRequest(page);
    }
    if (listEquals(_targets.values.toList(), next.values.toList())) return;
    _replaceTargets(next);
    _startNext();
    notifyListeners();
  }

  /// Borrows a handle until the target changes. A render object retaining it
  /// across frames owns a [ui.Image.clone] of that handle.
  ui.Image? imageFor(int page, Uint8List original) {
    final target = _targets[page];
    return target != null && identical(target.bytes, original)
        ? target.image
        : null;
  }

  bool _retains(_PageRequest target) =>
      _enabled && !_disposed && identical(_targets[target.page], target);

  void _replaceTargets(Map<int, _PageRequest> next) {
    for (final target in _targets.values) {
      if (!identical(next[target.page], target)) target.image?.dispose();
    }
    _targets = next;
  }

  void _startNext() {
    if (_running != null || !_enabled || _disposed) return;
    for (final target in _targets.values) {
      if (target.attempted) continue;
      target.attempted = true;
      _running = target;
      unawaited(_upscale(target));
      return;
    }
  }

  Future<void> _upscale(_PageRequest target) async {
    try {
      final bytes = await _channel.invokeMethod<Uint8List>(
        'upscale',
        target.bytes,
      );
      if (bytes == null || !_retains(target)) return;
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        if (!_retains(target)) return;
        final image = (await codec.getNextFrame()).image;
        if (_retains(target)) {
          target.image = image;
        } else {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      // Unsupported or failed pages use the original. Retry only on a new target.
    } finally {
      _running = null;
      if (!_disposed) {
        _startNext();
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _enabled = false;
    _replaceTargets({});
    super.dispose();
  }
}

class _PageRequest {
  _PageRequest(this.target);

  final ReaderSuperResolutionPage target;
  int get page => target.page;
  Uint8List get bytes => target.bytes;
  bool attempted = false;
  ui.Image? image;
}
