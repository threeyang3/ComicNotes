enum OfflineVerificationStage { file, pages, source }

/// A single download's in-memory verification progress. Counts are bytes for
/// [OfflineVerificationStage.file] and checked pages for the pages stage.
class OfflineVerificationProgress {
  const OfflineVerificationProgress({
    required this.operationId,
    required this.stage,
    required this.completed,
    this.total,
  });

  final String operationId;
  final OfflineVerificationStage stage;
  final int completed;
  final int? total;

  double? get fraction {
    final count = total;
    if (count == null || count <= 0) return null;
    return (completed / count).clamp(0.0, 1.0);
  }
}

/// Report stage boundaries and newly known totals immediately. For large
/// archives, avoid allocating a snapshot or notifying listeners on every page.
class OfflineVerificationReporter {
  OfflineVerificationReporter({
    required this.operationId,
    required this.elapsedMilliseconds,
    required this.publish,
  });

  final String operationId;
  final int Function() elapsedMilliseconds;
  final void Function(OfflineVerificationProgress) publish;
  OfflineVerificationProgress? _previous;
  int _lastSent = 0;

  void report(OfflineVerificationStage stage, int completed, [int? total]) {
    final previous = _previous;
    final now = elapsedMilliseconds();
    if (previous != null &&
        previous.stage == stage &&
        previous.total == total) {
      if (completed <= previous.completed) return;
      if (completed != total && now - _lastSent < 250) return;
    }
    _lastSent = now;
    final progress = OfflineVerificationProgress(
      operationId: operationId,
      stage: stage,
      completed: completed,
      total: total,
    );
    _previous = progress;
    publish(progress);
  }
}
