enum ScanOutcome { running, complete, partial, cancelled, failed, interrupted }

class ScanReport {
  ScanReport({
    required this.startedAt,
    required this.baseline,
    this.finishedAt,
    this.lastCompleteAt,
    this.outcome = ScanOutcome.running,
  });

  factory ScanReport.fromJson(Map<String, dynamic> json) =>
      ScanReport(
          startedAt: DateTime.parse(json['startedAt'] as String),
          baseline: json['baseline'] as bool,
          finishedAt: _date(json['finishedAt'] as String?),
          lastCompleteAt: _date(json['lastCompleteAt'] as String?),
          outcome: ScanOutcome.values.byName(json['outcome'] as String),
        )
        ..discovered.addAll((json['discovered'] as List).cast<String>())
        ..autoAdded.addAll((json['autoAdded'] as List).cast<String>())
        ..changed.addAll((json['changed'] as List).cast<String>())
        ..missing.addAll((json['missing'] as List).cast<String>())
        ..issues.addAll((json['issues'] as List).cast<String>())
        ..matchingFailures = json['matchingFailures'] as int
        ..followUpPending = json['followUpPending'] as bool
        ..followUpInterrupted = json['followUpInterrupted'] as bool;

  final DateTime startedAt;
  final bool baseline;
  DateTime? finishedAt;
  DateTime? lastCompleteAt;
  ScanOutcome outcome;
  final Set<String> discovered = {};
  final Set<String> autoAdded = {};
  final Set<String> changed = {};
  final Set<String> missing = {};
  final List<String> issues = [];
  int matchingFailures = 0;
  bool followUpPending = false;
  bool followUpInterrupted = false;

  Map<String, Object?> toJson() => {
    'startedAt': startedAt.toUtc().toIso8601String(),
    'baseline': baseline,
    'finishedAt': finishedAt?.toUtc().toIso8601String(),
    'lastCompleteAt': lastCompleteAt?.toUtc().toIso8601String(),
    'outcome': outcome.name,
    'discovered': discovered.toList(),
    'autoAdded': autoAdded.toList(),
    'changed': changed.toList(),
    'missing': missing.toList(),
    'issues': issues,
    'matchingFailures': matchingFailures,
    'followUpPending': followUpPending,
    'followUpInterrupted': followUpInterrupted,
  };

  static DateTime? _date(String? value) =>
      value == null ? null : DateTime.parse(value);
}
