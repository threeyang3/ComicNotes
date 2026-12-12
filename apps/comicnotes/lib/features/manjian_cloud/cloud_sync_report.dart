import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum CloudSyncPhase { checking, sending, complete, paused, failed }

/// A single exchange, never a live count of every book in the library.
/// Counters advance only after merging or receiving an acknowledgement.
/// The snapshot contains no account, book, device or server identifiers.
final class CloudSyncReport {
  const CloudSyncReport({
    required this.phase,
    this.merged = 0,
    this.total,
    this.sent = 0,
  }) : assert(sent >= 0 && (total == null || sent <= total));

  final CloudSyncPhase phase;
  final int merged, sent;
  final int? total;
  int? get remaining => total == null ? null : total! - sent;
  double? get fraction => (total ?? 0) == 0 ? null : sent / total!;

  CloudSyncReport finish(CloudSyncPhase outcome) =>
      CloudSyncReport(phase: outcome, merged: merged, total: total, sent: sent);

  String get summary => switch (phase) {
    CloudSyncPhase.checking => tr('正在核对云端进度…'),
    CloudSyncPhase.sending => trf('已发送 {sent} 条，待发送 {remaining} 条', {
      'sent': sent,
      'remaining': remaining,
    }),
    CloudSyncPhase.complete when sent == 0 && merged == 0 => tr('上次同步无需更新'),
    CloudSyncPhase.complete => trf('上次同步发送 {sent} 条，本机更新 {merged} 条', {
      'sent': sent,
      'merged': merged,
    }),
    CloudSyncPhase.paused || CloudSyncPhase.failed when (remaining ?? 0) > 0 =>
      trf('上次同步有 {count} 条进度未确认', {'count': remaining}),
    CloudSyncPhase.paused => tr('上次同步已暂停'),
    CloudSyncPhase.failed => tr('上次同步未完成'),
  };
}
