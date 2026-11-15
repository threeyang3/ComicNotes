import 'cancellation.dart';

/// Shares an active request per key while at least one caller is waiting.
///
/// Completed requests are discarded. Cancelling one caller leaves the shared
/// request running until its last waiter leaves.
final class InFlightSourceRequests<K, V> {
  InFlightSourceRequests(this._request);

  final Future<V> Function(K, CancellationToken) _request;
  final _pending = <K, _PendingRequest<V>>{};

  Future<V> run(K key, CancellationToken cancellation) async {
    cancellation.throwIfCancelled();
    var pending = _pending[key];
    if (pending == null) {
      final created = _PendingRequest<V>();
      created.result = _request(
        key,
        created.cancellation.token,
      ).whenComplete(() => _removeIfCurrent(key, created));
      _pending[key] = pending = created;
    }

    pending.waiters++;
    try {
      return await cancellation.wait(pending.result);
    } finally {
      if (--pending.waiters == 0) {
        _removeIfCurrent(key, pending);
        pending.cancellation.cancel();
      }
    }
  }

  /// Drops the index when the owner shuts down the underlying requests.
  void clear() => _pending.clear();

  void _removeIfCurrent(K key, _PendingRequest<V> request) {
    if (identical(_pending[key], request)) _pending.remove(key);
  }
}

final class _PendingRequest<V> {
  final cancellation = CancellationController();
  late final Future<V> result;
  int waiters = 0;
}
