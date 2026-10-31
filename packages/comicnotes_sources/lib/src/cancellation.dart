import 'source_exception.dart';

final class CancellationToken {
  CancellationToken._(this._controller);

  final CancellationController _controller;

  bool get isCancelled => _controller._cancelled;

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

  void cancel() => _cancelled = true;
}
