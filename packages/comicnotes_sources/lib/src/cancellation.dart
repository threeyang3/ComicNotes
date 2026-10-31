import 'dart:async';

import 'source_exception.dart';

final class CancellationToken {
  CancellationToken._(this._controller);

  final CancellationController _controller;

  bool get isCancelled => _controller._cancelled;

  /// Registers a synchronous notification; returns an idempotent unregister.
  void Function() onCancel(void Function() listener) {
    if (isCancelled) {
      listener();
      return () {};
    }
    _controller._listeners.add(listener);
    return () => _controller._listeners.remove(listener);
  }

  /// Cancels only this wait, leaving a shared upstream future alive.
  Future<T> wait<T>(Future<T> future) async {
    throwIfCancelled();
    final cancelled = Completer<T>();
    final remove = onCancel(
      () => cancelled.completeError(
        const SourceException(
          kind: SourceErrorKind.cancelled,
          message: 'Operation cancelled',
          retryable: false,
        ),
      ),
    );
    try {
      return await Future.any([future, cancelled.future]);
    } finally {
      remove();
    }
  }

  void throwIfCancelled() {
    if (isCancelled) {
      throw const SourceException(
        kind: SourceErrorKind.cancelled,
        message: 'Operation cancelled',
        retryable: false,
      );
    }
  }
}

final class CancellationController {
  late final CancellationToken token = CancellationToken._(this);
  bool _cancelled = false;

  final Set<void Function()> _listeners = {};

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }
}
