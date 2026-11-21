import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CancellableComicPageRead, CancellationController;

enum ReaderPagePriority { foreground, preview }

/// A mounted viewport's interest in a page. Releasing it never cancels another
/// view, explicit [ReaderPageCache.get] call or internal read-ahead consumer.
class ReaderPageRequest {
  ReaderPageRequest._(this.future, this._release);

  final Future<Uint8List> future;
  void Function()? _release;

  void dispose() {
    _release?.call();
    _release = null;
  }
}

/// Session-local image bytes shared by the viewport, previews and read-ahead.
/// All reads share a small concurrency budget. Current pages go before queued
/// foreground reads, previews and speculation. Background work leaves one slot
/// for a new foreground page when the budget permits it. Only one speculative
/// page is read at a time; changing position replaces unstarted speculation.
class ReaderPageCache {
  ReaderPageCache({
    required this.readPage,
    required this.pageCount,
    this.readPageCancellable,
    this.maxBytes = 32 * 1024 * 1024,
    this.maxPages = 12,
    this.maxConcurrentReads = 3,
    this.ahead = 6,
    this.behind = 2,
    this.onEvicted,
    this.onCached,
  }) {
    if (maxConcurrentReads < 1) {
      throw ArgumentError.value(maxConcurrentReads, 'maxConcurrentReads');
    }
  }

  final Future<Uint8List> Function(int) readPage;
  final CancellableComicPageRead? readPageCancellable;
  final int pageCount;
  final int maxBytes;
  final int maxPages;
  final int maxConcurrentReads;
  final int ahead;
  final int behind;
  final void Function(Uint8List)? onEvicted;
  final void Function()? onCached;
  final LinkedHashMap<int, Uint8List> _ready = LinkedHashMap();
  final Map<int, _PageRead> _pending = {};
  List<int> _queue = [];
  List<int> _visible = [];
  List<ReaderPageRequest> _focusRequests = [];
  int _bytes = 0;
  int _generation = 0;
  int _activeReads = 0;
  _PageRead? _speculation;
  bool _readAheadPaused = false;
  bool _closed = false;

  int get cachedBytes => _bytes;
  int get cachedPages => _ready.length;

  /// Observe read-ahead bytes without issuing a new read or changing priority.
  Uint8List? cachedPage(int page) => _ready[page];

  /// Release offscreen data after a system memory warning without making the
  /// current page reload. Abandoned read-ahead may finish at the source, but
  /// cannot refill the cache. The next committed focus restarts speculation.
  void trimMemory() {
    if (_closed) return;
    _queue.clear();
    final generation = ++_generation;
    for (final read in _pending.values.toList()) {
      read.speculative = false;
      if (_visible.contains(read.page)) read.generation = generation;
      _dropUnused(read);
    }
    for (final page in _ready.keys.toList(growable: false)) {
      if (_visible.contains(page)) continue;
      final removed = _ready.remove(page)!;
      _bytes -= removed.length;
      onEvicted?.call(removed);
    }
  }

  /// Stop starting speculative reads while the current viewport is retained.
  /// Reads already in flight and new foreground requests can still finish.
  void setReadAheadPaused(bool paused) {
    if (_closed || _readAheadPaused == paused) return;
    _readAheadPaused = paused;
    if (!paused) _pump();
  }

  Future<Uint8List> get(int page) {
    if (_closed) return Future.error(StateError('Reader cache is closed'));
    RangeError.checkValueInInterval(page, 0, pageCount - 1, 'page');
    final bytes = _cached(page);
    if (bytes != null) return Future.value(bytes);
    return _demand(page, persistent: true).result.future;
  }

  /// Cancel work when its last viewport leaves if the source supports it.
  /// Other running reads can be adopted until they settle.
  ReaderPageRequest request(
    int page, {
    ReaderPagePriority priority = ReaderPagePriority.foreground,
  }) {
    if (_closed) {
      return ReaderPageRequest._(
        Future.error(StateError('Reader cache is closed')),
        null,
      );
    }
    RangeError.checkValueInInterval(page, 0, pageCount - 1, 'page');
    final bytes = _cached(page);
    if (bytes != null) return ReaderPageRequest._(Future.value(bytes), null);
    final preview = priority == ReaderPagePriority.preview;
    final read = _demand(page, preview: preview);
    return ReaderPageRequest._(read.result.future, () {
      if (preview) {
        read.previewViewers--;
      } else {
        read.viewers--;
      }
      _dropUnused(read);
    });
  }

  void _dropUnused(_PageRead read) {
    if (read.hasDemand || read.result.isCompleted) return;
    // A disposed FutureBuilder need not attach an error handler again.
    read.result.future.ignore();
    if (read.started && read.cancellation == null) return;
    if (identical(_pending[read.page], read)) _pending.remove(read.page);
    if (read.started) {
      read.cancellation!.cancel();
    } else {
      read.result.completeError(StateError('Reader page request released'));
    }
    _pump();
  }

  Uint8List? _cached(int page) {
    final bytes = _ready.remove(page);
    if (bytes != null) _ready[page] = bytes;
    return bytes;
  }

  _PageRead _demand(int page, {bool persistent = false, bool preview = false}) {
    final request = _pending.putIfAbsent(
      page,
      () => _PageRead(page, _generation),
    );
    // A visible page or preview may adopt an already running speculative read.
    if (persistent) {
      request.persistent = true;
    } else if (preview) {
      request.previewViewers++;
    } else {
      request.viewers++;
    }
    request.generation = _generation;
    _pump();
    return request;
  }

  _PageRead? _nextDemand({bool preview = false}) {
    _PageRead? next;
    for (final request in _pending.values) {
      if (request.started ||
          (preview ? request.previewViewers == 0 : !request.foreground)) {
        continue;
      }
      if (next == null ||
          (_visible.contains(request.page) && !_visible.contains(next.page)) ||
          (_visible.contains(request.page) == _visible.contains(next.page) &&
              request.generation > next.generation)) {
        next = request;
      }
    }
    return next;
  }

  void _pump() {
    if (_closed) return;
    while (_activeReads < maxConcurrentReads) {
      var request = _nextDemand();
      if (request == null) {
        // A slow scrubber and read-ahead must not occupy every source slot.
        // Count active shared reads by their current consumers: adopting a
        // preview as the viewport promotes it without issuing a second read.
        final background = _pending.values
            .where((read) => read.started && !read.foreground)
            .length;
        final limit = maxConcurrentReads > 1 ? maxConcurrentReads - 1 : 1;
        if (background >= limit) return;
        request = _nextDemand(preview: true);
      }
      if (request == null) {
        if (_readAheadPaused || _speculation != null) return;
        while (_queue.isNotEmpty) {
          final page = _queue.removeAt(0);
          if (_ready.containsKey(page) || _pending.containsKey(page)) continue;
          request = _PageRead(page, _generation)..speculative = true;
          _pending[page] = request;
          _speculation = request;
          // Speculation has no external consumer. Its failure must still be
          // observed; a later foreground request can independently retry it.
          unawaited(request.result.future.then<void>((_) {}, onError: (_) {}));
          break;
        }
      }
      if (request == null) return;
      request.started = true;
      _activeReads++;
      unawaited(_load(request));
    }
  }

  Future<void> _load(_PageRead request) async {
    final page = request.page;
    try {
      final cancellable = readPageCancellable;
      final cancellation = cancellable == null
          ? null
          : (request.cancellation = CancellationController());
      final bytes = await (cancellation == null
          ? readPage(page)
          : cancellable!(page, cancellation.token));
      // A source that did not support cancellation can still complete for
      // its consumer, without letting an old position refill the cache.
      if (!_closed &&
          request.hasDemand &&
          request.generation == _generation &&
          bytes.length <= maxBytes) {
        _ready[page] = bytes;
        _bytes += bytes.length;
        while (_bytes > maxBytes || _ready.length > maxPages) {
          var victim = _ready.keys.first;
          if (_visible.isNotEmpty) {
            int distance(int page) => _visible
                .map((v) => (page - v).abs())
                .reduce((a, b) => a < b ? a : b);
            for (final candidate in _ready.keys) {
              if (distance(candidate) > distance(victim)) victim = candidate;
            }
          }
          final removed = _ready.remove(victim)!;
          _bytes -= removed.length;
          onEvicted?.call(removed);
        }
      }
      if (identical(_ready[page], bytes)) onCached?.call();
      request.result.complete(bytes);
      // A distant page that cannot fit should not keep pulling more data only
      // to evict it again. A new focus will restart nearby read-ahead.
      if (identical(_speculation, request) &&
          request.generation == _generation &&
          !_ready.containsKey(page)) {
        _queue.clear();
      }
    } catch (error, stack) {
      request.result.completeError(error, stack);
    } finally {
      if (identical(_pending[page], request)) _pending.remove(page);
      if (identical(_speculation, request)) _speculation = null;
      _activeReads--;
      _pump();
    }
  }

  /// Call only for committed reading positions, never for slider hover.
  void focus(List<int> visible, {bool backwards = false}) {
    if (_closed || visible.isEmpty) return;
    _visible = List.of(visible);
    final generation = ++_generation;
    _queue = [];
    final sorted = [...visible]..sort();
    final first = sorted.first;
    final last = sorted.last;
    final candidates = <int>[
      for (var distance = 1; distance <= ahead; distance++)
        backwards ? first - distance : last + distance,
      for (var distance = 1; distance <= behind; distance++)
        backwards ? last + distance : first - distance,
    ].where((page) => page >= 0 && page < pageCount).toList();
    // Keep a running speculative read when the new position would queue it
    // again. Memory trimming clears its speculative interest.
    final activeReadAhead = _speculation;
    if (!_readAheadPaused &&
        activeReadAhead != null &&
        activeReadAhead.speculative &&
        candidates.contains(activeReadAhead.page)) {
      activeReadAhead.generation = generation;
    }
    // Focus is replaceable interest, not an explicit persistent get(). Acquire
    // the new group first so a shared page keeps its queued/in-flight read.
    final previous = _focusRequests;
    final current = visible.map(request).toList();
    _focusRequests = current;
    for (final interest in previous) {
      interest.dispose();
    }
    if (activeReadAhead != null &&
        activeReadAhead.cancellation != null &&
        activeReadAhead.generation != generation) {
      activeReadAhead.speculative = false;
      _dropUnused(activeReadAhead);
    }
    unawaited(() async {
      try {
        // Do not compete with the initial visible spread's network requests.
        await Future.wait(current.map((interest) => interest.future));
      } catch (_) {
        return;
      }
      if (_closed || generation != _generation) return;
      _queue = candidates;
      _pump();
    }());
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _generation++;
    _queue.clear();
    for (final interest in _focusRequests) {
      interest.dispose();
    }
    _focusRequests = [];
    for (final request in _pending.values.toList()) {
      if (!request.started) {
        // A page can disappear before its FutureBuilder attaches. Disposal is
        // still observable by callers, but must not create an unhandled error
        // for a request whose view has already gone away.
        request.result.future.ignore();
        request.result.completeError(StateError('Reader cache is closed'));
      } else {
        request.speculative = false;
        _dropUnused(request);
      }
    }
    // Any remaining active consumers still receive a result without writing
    // to the closed cache. No further document reads start.
    _pending.clear();
    for (final bytes in _ready.values) {
      onEvicted?.call(bytes);
    }
    _ready.clear();
    _bytes = 0;
  }
}

class _PageRead {
  _PageRead(this.page, this.generation);

  final int page;
  final result = Completer<Uint8List>();
  CancellationController? cancellation;
  int generation;
  bool persistent = false;
  int viewers = 0;
  int previewViewers = 0;
  bool speculative = false;
  bool get foreground => persistent || viewers > 0;
  bool get hasDemand => foreground || previewViewers > 0 || speculative;
  bool started = false;
}
