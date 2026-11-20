part of 'cbz_document.dart';

/// Bounds the temporary buffers and concurrent CPU work held by ZIP readers
/// in this isolate. An otherwise supported large entry takes an exclusive
/// lease when its buffers exceed the shared working allowance.
final class _ZipWorkLimit {
  _ZipWorkLimit(this.limit);

  final int limit;
  final _waiting = Queue<_ZipWorkRequest>();
  int _inUse = 0;

  Future<void Function()> acquire(
    int units, {
    CancellationToken? cancellation,
    CancellationToken? closing,
  }) async {
    cancellation?.throwIfCancelled();
    closing?.throwIfCancelled();
    final requested = math.min(limit, units);
    if (_waiting.isEmpty && _inUse + requested <= limit) {
      return _hold(requested);
    }
    final request = _ZipWorkRequest(requested);
    _waiting.add(request);
    void cancel() {
      if (!_waiting.remove(request)) return;
      request.ready.completeError(
        const SourceException(
          kind: SourceErrorKind.cancelled,
          message: 'ZIP read cancelled before it started',
          retryable: false,
        ),
      );
      _admit();
    }

    final stop = cancellation?.onCancel(cancel);
    final stopClosing = closing?.onCancel(cancel);
    try {
      return await request.ready.future;
    } finally {
      stop?.call();
      stopClosing?.call();
    }
  }

  void Function() _hold(int units) {
    _inUse += units;
    return () {
      _inUse -= units;
      _admit();
    };
  }

  void _admit() {
    while (_waiting.isNotEmpty && _inUse + _waiting.first.units <= limit) {
      final request = _waiting.removeFirst();
      request.ready.complete(_hold(request.units));
    }
  }
}

final class _ZipWorkRequest {
  _ZipWorkRequest(this.units);

  final int units;
  final ready = Completer<void Function()>();
}
