import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CancellableComicPageRead, CancellationController;

import 'archive_read_ahead.dart';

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
/// for a new foreground page when the budget permits it. Only a metered
/// archive can overlap two speculative reads after the visible pages load.
class ReaderPageCache {
  ReaderPageCache({
    required this.readPage,
    required this.pageCount,
    this.readPageCancellable,
    this.maxBytes = 32 * 1024 * 1024,
    this.maxPages = 12,
    this.maxConcurrentReads = 3,
    this.overlapAdjacentPage = false,
    this.overlapDelay = Duration.zero,
    this.canOverlapPages,
    this.archiveReadAhead,
    this.ahead = 6,
    this.behind = 2,
    this.onEvicted,
    this.onCached,
    Map<int, Uint8List> initialPages = const {},
  }) {
    if (maxConcurrentReads < 1) {
      throw ArgumentError.value(maxConcurrentReads, 'maxConcurrentReads');
    }
    // The route has already obtained and decoded the incoming spread. Make
    // those bytes visible before focus() can issue any requests for it.
    for (final entry in initialPages.entries) {
      RangeError.checkValueInInterval(entry.key, 0, pageCount - 1, 'page');
      if (_ready.length >= maxPages || _bytes + entry.value.length > maxBytes) {
        continue;
      }
      _ready[entry.key] = entry.value;
      _bytes += entry.value.length;
    }
  }

  final Future<Uint8List> Function(int) readPage;
  final CancellableComicPageRead? readPageCancellable;
  final int pageCount;
  final int maxBytes;
  final int maxPages;
  final int maxConcurrentReads;

  /// For sources where each page is an independent transfer.
  final bool overlapAdjacentPage;

  /// Give a newly visible transfer exclusive access before starting its
  /// neighbor. Finishing the visible spread always releases the queue early.
  final Duration overlapDelay;

  /// Optional admission check for the visible read and its neighbor. This
  /// never blocks an explicit foreground request or a completed spread.
  final bool Function(int visible, int neighbor)? canOverlapPages;
  final ArchiveReadAhead? archiveReadAhead;
  final int ahead;
  final int behind;
  final void Function(Uint8List)? onEvicted;
  final void Function()? onCached;
  final LinkedHashMap<int, Uint8List> _ready = LinkedHashMap();
  final Map<int, _PageRead> _pending = {};
  // Cancellation stops sharing a request immediately. Its source slot stays
  // occupied until the read actually exits, even if the page is retried.
  final _activeReads = <_PageRead>{};
  List<int> _queue = [];
  List<int> _visible = [];
  int _leadingPage = 0;
  int _step = 1;
  List<ReaderPageRequest> _focusRequests = [];
  int _bytes = 0;
  int _generation = 0;
  Iterable<_PageRead> get _speculation =>
      _activeReads.where((read) => read.speculative);
  bool _sequential = false;
  bool _archiveStalled = false;
  Timer? _overlapTimer;
  bool _waitingToOverlap = false;
  List<int>? _dwellPages;
  int _dwellStep = 0;
  Timer? _dwellTimer;
  bool _readAheadPaused = false;
  bool _closed = false;

  int get cachedBytes => _bytes;
  int get cachedPages => _ready.length;

  /// Observe read-ahead bytes without issuing a new read or changing priority.
  Uint8List? cachedPage(int page) => _ready[page];

  /// Hint only from the leading edge of the visible spread or its immediate
  /// speculative neighbor. Deep speculation and scrubber previews must not
  /// recursively generate extra pages on the server.
  int? adjacentHint(int page) {
    if (_closed || _readAheadPaused || _visible.isEmpty) return null;
    if (page != _leadingPage &&
        !(page == _leadingPage + _step &&
            _pending[page]?.speculative == true)) {
      return null;
    }
    final next = page + _step;
    if (next < 0 ||
        next >= pageCount ||
        _ready.containsKey(next) ||
        _pending.containsKey(next))
      return null;
    return next;
  }

  /// Release offscreen data after a system memory warning without making the
  /// current page reload. Abandoned read-ahead may finish at the source, but
  /// cannot refill the cache. The next committed focus restarts speculation.
  void trimMemory() {
    if (_closed) return;
    _cancelOverlap();
    _resetDwell();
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
    if (paused) {
      _overlapTimer?.cancel();
      _overlapTimer = null;
      _dwellTimer?.cancel();
      _dwellTimer = null;
      _dwellStep = 0;
    } else {
      _scheduleDwell();
      _armOverlap();
      _pump();
    }
  }

  void _resetDwell() {
    _dwellTimer?.cancel();
    _dwellTimer = null;
    _dwellPages = null;
    _dwellStep = 0;
  }

  void _scheduleDwell() {
    if (_dwellPages == null ||
        _dwellStep >= ArchiveReadAhead.steps.length ||
        _dwellTimer != null ||
        _queue.isEmpty ||
        _closed ||
        _readAheadPaused) {
      return;
    }
    _dwellTimer = Timer(ArchiveReadAhead.steps[_dwellStep], () {
      _dwellTimer = null;
      _dwellStep++;
      _pump();
      _scheduleDwell();
    });
  }

  bool _admitSpeculation(int page) {
    final policy = archiveReadAhead;
    if (policy == null) return _speculation.isEmpty;
    final pages = _dwellPages;
    if (pages != null) {
      if (!policy.admits(pages, page, _dwellStep)) return false;
      final active = _speculation.firstOrNull;
      if (active == null) return true;
      // No extra read on first glance, jumps or changing direction. Once
      // moving, keep at most the next pair in flight. A slow first page
      // cannot keep pulling arbitrary later pages through the second slot.
      return (_sequential || _dwellStep > 0) &&
          readPageCancellable != null &&
          maxConcurrentReads >= 3 &&
          !_activeReads.any((read) => read.foreground) &&
          _speculation.length == 1 &&
          active.generation == _generation &&
          page == active.page + _step &&
          policy.canPair(active.page, page);
    }
    // The visible group is still pending. Only an adopted single page
    // may share its connection budget with one neighbor.
    return _speculation.isEmpty &&
        _visible.length == 1 &&
        policy.canOverlap(_visible.single, page);
  }

  void _armOverlap() {
    if (!_waitingToOverlap || _readAheadPaused) return;
    final delay = archiveReadAhead?.gracePeriod(overlapDelay) ?? overlapDelay;
    _overlapTimer = Timer(delay, () {
      _overlapTimer = null;
      _waitingToOverlap = false;
      _pump();
    });
  }

  void _cancelOverlap() {
    _overlapTimer?.cancel();
    _overlapTimer = null;
    _waitingToOverlap = false;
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
    final started = _activeReads.contains(read);
    if (started && read.cancellation == null) return;
    if (identical(_pending[read.page], read)) _pending.remove(read.page);
    if (started) {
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
      if (_activeReads.contains(request) ||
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
    while (_activeReads.length < maxConcurrentReads) {
      var request = _nextDemand();
      if (request == null) {
        // A slow scrubber and read-ahead must not occupy every source slot.
        // Count active shared reads by their current consumers: adopting a
        // preview as the viewport promotes it without issuing a second read.
        final background = _activeReads
            .where((read) => !read.foreground)
            .length;
        final limit = maxConcurrentReads > 1 ? maxConcurrentReads - 1 : 1;
        if (background >= limit) return;
        request = _nextDemand(preview: true);
      }
      if (request == null) {
        if (_readAheadPaused || _waitingToOverlap) {
          return;
        }
        while (_queue.isNotEmpty) {
          final page = _queue.first;
          if (_ready.containsKey(page) || _pending.containsKey(page)) {
            _queue.removeAt(0);
            continue;
          }
          if (!_admitSpeculation(page)) return;
          _queue.removeAt(0);
          request = _PageRead(page, _generation)..speculative = true;
          _pending[page] = request;
          break;
        }
      }
      if (request == null) return;
      _activeReads.add(request);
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
          final removed = _ready.remove(_evictionCandidate())!;
          _bytes -= removed.length;
          onEvicted?.call(removed);
        }
      }
      if (identical(_ready[page], bytes)) onCached?.call();
      request.result.complete(bytes);
      // A distant page that cannot fit should not keep pulling more data only
      // to evict it again. A new focus will restart nearby read-ahead.
      if (!_ready.containsKey(page)) _stopAfterMiss(request);
    } catch (error, stack) {
      if (archiveReadAhead != null) _stopAfterMiss(request);
      request.result.completeError(error, stack);
    } finally {
      if (identical(_pending[page], request)) _pending.remove(page);
      _activeReads.remove(request);
      _pump();
    }
  }

  void _stopAfterMiss(_PageRead request) {
    if (!request.speculative || request.generation != _generation) return;
    _queue.clear();
    if (archiveReadAhead == null) return;
    // A failed neighbor may settle before the adopted visible page. Its
    // later completion must not silently requeue that failed transfer.
    _archiveStalled = true;
    _cancelOverlap();
    _resetDwell();
    for (final sibling in _speculation.toList()) {
      if ((sibling.page - request.page) * _step > 0) {
        sibling.speculative = false;
        _dropUnused(sibling);
      }
    }
  }

  // Scan each page once. Iteration starts at the least recently used entry,
  // which also breaks ties when two pages are equally far from the spread.
  int _evictionCandidate() {
    var victim = _ready.keys.first;
    if (_visible.isEmpty) return victim;
    var farthest = -1;
    for (final page in _ready.keys) {
      var distance = (page - _visible.first).abs();
      for (var i = 1; i < _visible.length; i++) {
        final gap = (page - _visible[i]).abs();
        if (gap < distance) distance = gap;
      }
      if (distance > farthest) {
        farthest = distance;
        victim = page;
      }
    }
    return victim;
  }

  /// Call only for committed reading positions, never for slider hover.
  void focus(List<int> visible, {bool backwards = false}) {
    if (_closed || visible.isEmpty) return;
    _cancelOverlap();
    _resetDwell();
    _archiveStalled = false;
    _sequential =
        _visible.isNotEmpty &&
        backwards == (_step < 0) &&
        visible.contains(_leadingPage + _step);
    _visible = List.of(visible);
    final generation = ++_generation;
    _queue = [];
    final sorted = [...visible]..sort();
    final first = sorted.first;
    final last = sorted.last;
    _leadingPage = backwards ? first : last;
    _step = backwards ? -1 : 1;
    final candidates = <int>[
      for (var distance = 1; distance <= ahead; distance++)
        backwards ? first - distance : last + distance,
      for (var distance = 1; distance <= behind; distance++)
        backwards ? last + distance : first - distance,
    ].where((page) => page >= 0 && page < pageCount).toList();
    // A single back-turn can push the next image just outside the reversed
    // queue. Let that nearby transfer finish if a foreground slot is available.
    // Only the new direction determines which unstarted reads get queued.
    final activeReadAhead = _speculation.toList();
    for (final read in activeReadAhead) {
      final page = read.page;
      // With overlapping page transfers, the next neighbor can already have
      // finished. A short reversal can leave one more transfer in flight.
      final keepDistance = overlapAdjacentPage ? ahead + 1 : 2;
      final nearby =
          maxConcurrentReads > 1 &&
          ahead >= 2 &&
          page >= first - keepDistance &&
          page <= last + keepDistance;
      if ((archiveReadAhead == null && nearby) || candidates.contains(page)) {
        read.generation = generation;
      }
    }
    // Focus is replaceable interest, not an explicit persistent get(). Acquire
    // the new group first so a shared page keeps its queued/in-flight read.
    final previous = _focusRequests;
    final current = visible.map(request).toList();
    _focusRequests = current;
    for (final interest in previous) {
      interest.dispose();
    }
    _PageRead? adopted;
    for (final read in activeReadAhead) {
      if (visible.contains(read.page)) {
        adopted = read;
        read.speculative = false;
      } else if (read.cancellation != null && read.generation != generation) {
        read.speculative = false;
        _dropUnused(read);
      }
    }
    // The reader has caught up with the transfer. Give its ownership to the
    // visible group and use a spare slot for just the next page in this turn's
    // direction. The full queue still waits for the group to succeed.
    int? delayedNeighbor;
    if (overlapAdjacentPage &&
        maxConcurrentReads > 1 &&
        ahead > 0 &&
        adopted != null) {
      final next = backwards ? first - 1 : last + 1;
      if (next >= 0 &&
          next < pageCount &&
          (canOverlapPages?.call(adopted.page, next) ?? true)) {
        _queue = [next];
        if (overlapDelay > Duration.zero) {
          delayedNeighbor = next;
          _waitingToOverlap = true;
          _armOverlap();
        }
      }
      _pump();
    }
    unawaited(() async {
      try {
        // Do not compete with the initial visible spread's network requests.
        await Future.wait(
          current.map((interest) => interest.future),
          eagerError: delayedNeighbor != null,
        );
      } catch (_) {
        if (generation == _generation) {
          if (delayedNeighbor != null) {
            _cancelOverlap();
            _queue.clear();
          }
          if (archiveReadAhead != null) {
            // Release the connection for a retry. An independent viewer
            // or preview keeps its own interest in the neighbor.
            for (final neighbor in _speculation.toList()) {
              if (neighbor.generation != generation) continue;
              neighbor.speculative = false;
              _dropUnused(neighbor);
            }
          }
        }
        return;
      }
      if (_closed || generation != _generation || _archiveStalled) return;
      if (delayedNeighbor != null) {
        _cancelOverlap();
        // An empty one-item queue was already consumed. Do not speculate
        // twice if that neighbor failed before the visible page completed.
        if (_queue.isEmpty && archiveReadAhead == null) {
          candidates.remove(delayedNeighbor);
        }
      }
      if (archiveReadAhead != null) _dwellPages = List.of(candidates);
      _queue = candidates;
      _pump();
      _scheduleDwell();
    }());
  }

  void dispose() {
    if (_closed) return;
    _cancelOverlap();
    _resetDwell();
    _closed = true;
    _generation++;
    _queue.clear();
    for (final interest in _focusRequests) {
      interest.dispose();
    }
    _focusRequests = [];
    for (final request in _pending.values.toList()) {
      if (!_activeReads.contains(request)) {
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
  _PageRead(this.page, this.generation) {
    // A shared read can fail before the viewport subscribes or after it leaves.
    // Keep the original future (and its error) available to every consumer.
    result.future.ignore();
  }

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
}
