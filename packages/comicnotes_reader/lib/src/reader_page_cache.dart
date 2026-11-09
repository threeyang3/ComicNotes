import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

/// Session-local image bytes shared by the viewport, previews and read-ahead.
/// Foreground reads never wait for the background queue. Only one speculative
/// page is read at a time; changing position replaces all unstarted work.
class ReaderPageCache {
  ReaderPageCache({
    required this.readPage,
    required this.pageCount,
    this.maxBytes = 32 * 1024 * 1024,
    this.maxPages = 12,
    this.ahead = 6,
    this.behind = 2,
    this.onEvicted,
  });

  final Future<Uint8List> Function(int) readPage;
  final int pageCount;
  final int maxBytes;
  final int maxPages;
  final int ahead;
  final int behind;
  final void Function(Uint8List)? onEvicted;
  final LinkedHashMap<int, Uint8List> _ready = LinkedHashMap();
  final Map<int, Future<Uint8List>> _pending = {};
  List<int> _queue = [];
  List<int> _visible = [];
  int _bytes = 0;
  int _generation = 0;
  bool _working = false;
  bool _readAheadPaused = false;
  bool _closed = false;

  int get cachedBytes => _bytes;
  int get cachedPages => _ready.length;

  /// Stop starting speculative reads while the current viewport is retained.
  /// Reads already in flight and new foreground requests can still finish.
  void setReadAheadPaused(bool paused) {
    if (_closed || _readAheadPaused == paused) return;
    _readAheadPaused = paused;
    if (!paused) unawaited(_prefetch());
  }

  Future<Uint8List> get(int page) {
    if (_closed) return Future.error(StateError('Reader cache is closed'));
    RangeError.checkValueInInterval(page, 0, pageCount - 1, 'page');
    final bytes = _ready.remove(page);
    if (bytes != null) {
      _ready[page] = bytes;
      return Future.value(bytes);
    }
    return _pending[page] ??= _load(page);
  }

  Future<Uint8List> _load(int page) async {
    // Defer invocation so even a synchronous throw can clear _pending.
    try {
      final bytes = await Future.sync(() => readPage(page));
      if (!_closed && bytes.length <= maxBytes) {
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
      return bytes;
    } finally {
      _pending.remove(page);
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
    unawaited(() async {
      try {
        // Do not compete with the initial visible spread's network requests.
        await Future.wait(visible.map(get));
      } catch (_) {
        return;
      }
      if (_closed || generation != _generation) return;
      _queue = candidates;
      unawaited(_prefetch());
    }());
  }

  Future<void> _prefetch() async {
    if (_working || _closed || _readAheadPaused) return;
    _working = true;
    try {
      while (!_closed && !_readAheadPaused && _queue.isNotEmpty) {
        final generation = _generation;
        final page = _queue.removeAt(0);
        try {
          await get(page);
          // A distant page that cannot fit should not keep pulling more data
          // only to evict it again. A new focus will restart nearby read-ahead.
          if (generation == _generation && !_ready.containsKey(page)) {
            _queue.clear();
            break;
          }
        } catch (_) {
          // Speculation is best effort; foreground access can retry the page.
        }
      }
    } finally {
      _working = false;
    }
  }

  void dispose() {
    _closed = true;
    _generation++;
    _queue.clear();
    for (final bytes in _ready.values) {
      onEvicted?.call(bytes);
    }
    _ready.clear();
    _bytes = 0;
  }
}
