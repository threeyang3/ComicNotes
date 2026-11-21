import 'dart:async';
import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'reading_statistics_store.dart';

/// Counts active reading using a monotonic clock. Wall time only determines the
/// local calendar bucket; it never creates extra duration after a clock change.
class ReadingActivityTracker {
  ReadingActivityTracker({
    required this.store,
    required this.target,
    this.idleTimeout = const Duration(minutes: 5),
    this.maxUnobservedGap = const Duration(seconds: 90),
    DateTime Function()? wallClock,
    Duration Function()? monotonicClock,
    String? sessionId,
    this.onStateChanged,
  }) : _wallClock = wallClock ?? DateTime.now,
       sessionId = sessionId ?? generateUuidV4() {
    final watch = Stopwatch()..start();
    _monotonicClock = monotonicClock ?? () => watch.elapsed;
    _lastTick = _monotonicClock();
    _lastActivity = _lastTick;
    _lastWall = _wallClock().toLocal();
  }

  final ReadingStatisticsStore store;
  final ReadingActivityTarget target;
  final Duration idleTimeout, maxUnobservedGap;
  final String sessionId;
  final VoidCallback? onStateChanged;
  final DateTime Function() _wallClock;
  late final Duration Function() _monotonicClock;
  late Duration _lastTick, _lastActivity;
  late DateTime _lastWall;
  final _days = <String, ReadingTimeSession>{};
  final _dirty = <String>{};
  final _savedDays = <String>{};
  bool _frameReady = false, _foreground = true, _routeVisible = true;
  bool _enabled = true,
      _readerPaused = false,
      _comicReaderPaused = false,
      _loading = false,
      _closed = false;

  Object? lastWriteError;

  bool get _readerAvailable =>
      !_closed &&
      _frameReady &&
      _foreground &&
      _routeVisible &&
      _enabled &&
      !_readerPaused &&
      !_loading;

  bool get _eligible => _readerAvailable && !_comicReaderPaused;

  bool get isCounting =>
      _eligible && _monotonicClock() - _lastActivity < idleTimeout;

  // Keep an existing checkpoint due even when a burst of page turns
  // repeatedly stops the counting clock.
  bool get _needsCheckpoint =>
      isCounting ||
      (_readerAvailable && _comicReaderPaused && _dirty.isNotEmpty);

  void _condition(
    bool changed,
    VoidCallback update, {
    bool flushCheckpoint = true,
  }) {
    if (_closed || !changed) return;
    final wasEligible = _eligible;
    _advance();
    update();
    if (!wasEligible && _eligible) _lastActivity = _lastTick;
    if (flushCheckpoint && !_eligible) _persist();
    onStateChanged?.call();
  }

  void markFrameReady() => _condition(!_frameReady, () => _frameReady = true);
  void setForeground(bool value) =>
      _condition(_foreground != value, () => _foreground = value);
  void setRouteVisible(bool value) =>
      _condition(_routeVisible != value, () => _routeVisible = value);
  void setReadingEnabled(bool value) =>
      _condition(_enabled != value, () => _enabled = value);
  void setReaderPaused(bool value) =>
      _condition(_readerPaused != value, () => _readerPaused = value);
  void setComicReaderPaused(bool value) => _condition(
    _comicReaderPaused != value,
    () => _comicReaderPaused = value,
    flushCheckpoint: false,
  );
  void setLoading(bool value) =>
      _condition(_loading != value, () => _loading = value);

  void interaction() {
    if (_closed) return;
    _advance();
    if (_eligible) _lastActivity = _lastTick;
    onStateChanged?.call();
  }

  void checkpoint() {
    if (_closed) return;
    _advance();
    _persist();
    onStateChanged?.call();
  }

  void _advance() {
    final tick = _monotonicClock();
    final wall = _wallClock().toLocal();
    final elapsed = (tick - _lastTick).inMilliseconds;
    final wallElapsed = wall.difference(_lastWall).inMilliseconds;
    // Lifecycle notifications normally stop the clock before suspension. A
    // missing notification or a stalled event loop must not add a long gap.
    final unobserved =
        elapsed > maxUnobservedGap.inMilliseconds ||
        wallElapsed > elapsed + maxUnobservedGap.inMilliseconds;
    if (_eligible && elapsed > 0 && !unobserved) {
      final untilIdle =
          (_lastActivity + idleTimeout - _lastTick).inMilliseconds;
      final active = math.min(elapsed, math.max(0, untilIdle));
      if (active > 0) _record(_lastWall, active);
    }
    _lastTick = tick;
    _lastWall = wall;
    if (unobserved) {
      // Wait for a deliberate input or a fresh foreground/route transition.
      _lastActivity = tick - idleTimeout;
    }
  }

  void _record(DateTime from, int milliseconds) {
    var cursor = from;
    var remaining = milliseconds;
    while (remaining > 0) {
      final nextDay = DateTime(cursor.year, cursor.month, cursor.day + 1);
      final part = math.min(
        remaining,
        nextDay.difference(cursor).inMilliseconds,
      );
      final key = readingLocalDay(cursor);
      final previous = _days[key];
      final end = cursor.add(Duration(milliseconds: part));
      _days[key] = ReadingTimeSession(
        id: sessionId,
        localDay: key,
        target: target,
        startedAt: previous?.startedAt ?? cursor,
        updatedAt: end,
        elapsedMilliseconds: (previous?.elapsedMilliseconds ?? 0) + part,
      );
      _dirty.add(key);
      remaining -= part;
      cursor = end;
    }
  }

  void _persist() {
    Object? failure;
    for (final day in _dirty.toList()) {
      final checkpoint = _days[day]!;
      try {
        store.save(checkpoint);
        _dirty.remove(day);
        _savedDays.add(day);
      } catch (error) {
        store.retainFailedCheckpoint(
          checkpoint,
          previouslySaved: _savedDays.contains(day),
        );
        failure = error;
      }
    }
    lastWriteError = failure;
  }

  void dispose() {
    if (_closed) return;
    _advance();
    _persist();
    _closed = true;
  }
}

/// Observes the reader without rebuilding it for timer ticks or input events.
/// A new keyed scope is created for each successfully opened volume.
class ReadingActivityScope extends StatefulWidget {
  const ReadingActivityScope({
    super.key,
    required this.store,
    required this.target,
    required this.builder,
    this.readingEnabled = true,
    this.loading = false,
    this.checkpointInterval = const Duration(seconds: 30),
    this.trackerFactory,
  });

  final ReadingStatisticsStore store;
  final ReadingActivityTarget target;
  final Widget Function(BuildContext, ReadingActivityTracker) builder;
  final bool readingEnabled, loading;
  final Duration checkpointInterval;
  final ReadingActivityTracker Function(VoidCallback changed)? trackerFactory;

  @override
  State<ReadingActivityScope> createState() => _ReadingActivityScopeState();
}

class _ReadingActivityScopeState extends State<ReadingActivityScope>
    with WidgetsBindingObserver {
  late final ReadingActivityTracker _tracker;
  Timer? _timer;
  bool _disposing = false;
  ScaffoldMessengerState? _messenger;
  late ReadingCheckpointStatus _lastReportedStatus;

  @override
  void initState() {
    super.initState();
    _lastReportedStatus = widget.store.checkpointStatus;
    _tracker =
        widget.trackerFactory?.call(_syncTimer) ??
        ReadingActivityTracker(
          store: widget.store,
          target: widget.target,
          onStateChanged: _syncTimer,
        );
    _tracker.setReadingEnabled(widget.readingEnabled);
    _tracker.setLoading(widget.loading);
    _tracker.setForeground(
      (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
          AppLifecycleState.resumed,
    );
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
    _tracker.setRouteVisible(ModalRoute.isCurrentOf(context) != false);
  }

  @override
  void didUpdateWidget(covariant ReadingActivityScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.readingEnabled != widget.readingEnabled) {
      _tracker.setReadingEnabled(widget.readingEnabled);
    }
    _tracker.setLoading(widget.loading);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _tracker.setForeground(state == AppLifecycleState.resumed);
  }

  bool _key(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _tracker.interaction();
    }
    return false;
  }

  void _syncTimer() {
    _reportCheckpointStatus();
    if (_disposing || !_tracker._needsCheckpoint) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(
        widget.checkpointInterval,
        (_) => _tracker.checkpoint(),
      );
    }
  }

  void _reportCheckpointStatus() {
    final status = widget.store.checkpointStatus;
    if (_lastReportedStatus == status) return;
    _lastReportedStatus = status;
    final messenger = _messenger;
    final message = status.message;
    if (message == null || messenger == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    });
  }

  @override
  void dispose() {
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_key);
    _timer?.cancel();
    _tracker.dispose();
    _reportCheckpointStatus();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => _tracker.interaction(),
    onPointerMove: (event) {
      if (event.buttons != 0) _tracker.interaction();
    },
    onPointerSignal: (_) => _tracker.interaction(),
    onPointerPanZoomStart: (_) => _tracker.interaction(),
    onPointerPanZoomUpdate: (_) => _tracker.interaction(),
    child: widget.builder(context, _tracker),
  );
}
