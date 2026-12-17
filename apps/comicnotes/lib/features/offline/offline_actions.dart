import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'download_queue.dart';
import 'download_queue_ui.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Removes only the coordinator-owned download after explicit confirmation.
/// The caller presents failures; cancelling leaves every file and record intact.
Future<bool> removeDownloadedCopy(
  BuildContext context,
  OfflineCoordinator coordinator,
  DocumentId id,
) async {
  if (!await confirmRemoveDownloadedCopies(context, coordinator, [id]) ||
      !context.mounted) {
    return false;
  }
  await coordinator.remove(id);
  return true;
}

Future<bool> confirmRemoveDownloadedCopies(
  BuildContext context,
  OfflineCoordinator coordinator,
  List<DocumentId> ids,
) {
  final hasLastCopy = ids.any((id) {
    final download = coordinator.status(id)?.replicaId;
    return !coordinator.replicas
        .replicasForDocument(id)
        .any(
          (replica) =>
              replica.id != download &&
              replica.availability == DocumentAvailability.available &&
              coordinator.registry.contains(replica.sourceId),
        );
  });
  final single = ids.length == 1;
  return cnConfirm(
    context,
    title: single
        ? tr('移除下载？')
        : trf('移除 {idsLength} 个下载？', {'idsLength': ids.length}),
    message: [
      tr('仅移除此设备上的下载文件，保留漫画条目、阅读进度和笔记。之后阅读需要可用的其他副本或网络。'),
      if (hasLastCopy)
        tr('漫笺账号只同步笔记的原页和选区等信息，不保存笔记图片。移除后可能无法还原图片，请先到笔记页导出或另存。'),
      if (hasLastCopy)
        single ? tr('这是最后一个可用副本，移除后暂时无法阅读。') : tr('部分卷册将暂时没有可用副本。'),
    ].join('\n'),
    confirm: tr('仅移除下载'),
    destructive: true,
  );
}

class OfflineActions extends StatefulWidget {
  const OfflineActions({
    super.key,
    required this.coordinator,
    this.queue,
    required this.documentId,
    this.compact = false,
    this.iconOnly = false,
    this.showRemoveAction = true,
    this.compactActionSize,
  });
  final OfflineCoordinator coordinator;
  final DownloadQueue? queue;
  final DocumentId documentId;
  final bool compact;
  final bool iconOnly;
  final bool showRemoveAction;
  final double? compactActionSize;
  @override
  State<OfflineActions> createState() => _OfflineActionsState();
}

class _OfflineActionsState extends State<OfflineActions> {
  String? message;
  OfflineCoordinator get model => widget.coordinator;
  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() => message = null);
    } catch (e) {
      if (mounted) {
        setState(
          () => message = e is OfflineException
              ? switch (e.code) {
                  'busy' => tr('已有下载或清理操作，请稍后重试'),
                  'inUse' => tr('请先关闭正在打开或阅读的文档'),
                  'alreadyLocal' => tr('已有本地副本，可以本地阅读'),
                  'queueStorage' ||
                  'storageUnavailable' ||
                  'storageUnsupported' => downloadQueueReason(e.code),
                  _ => tr('操作未完成，请检查来源或本地文件'),
                }
              : tr('操作未完成，请稍后重试'),
        );
      }
    }
  }

  Future<void> enqueue() => run(() async {
    final queue = widget.queue!;
    final id = widget.documentId;
    final candidates = model.remoteCandidates(id);
    final source = await chooseDownloadSource(context, queue, candidates);
    if (!mounted || (candidates.length > 1 && source == null)) return;
    finishDownloadEnqueue(context, queue, [
      queue.enqueue(id, sourceReplica: source),
    ]);
  });

  Future<void> retry(DownloadQueueItem item) => run(() async {
    final queue = widget.queue!;
    DocumentReplicaId? source;
    if (item.sourceReplicaId == null) {
      final candidates = model.remoteCandidates(item.documentId);
      source = await chooseDownloadSource(context, queue, candidates);
      if (!mounted || (candidates.length > 1 && source == null)) return;
    }
    queue.retry(item.documentId, sourceReplica: source);
  });

  Future<void> remove() => run(() async {
    await removeDownloadedCopy(context, model, widget.documentId);
  });

  Widget _compactGlyph(IconData icon, {Color? color}) {
    if (icon != CupertinoIcons.cloud_download) {
      return Icon(icon, size: 16, color: color);
    }
    if (IconTheme.of(context).shadows?.isNotEmpty == true) {
      return Icon(icon, size: 19, color: color);
    }
    return CNSystemSymbol(
      'icloud.and.arrow.down',
      fallback: icon,
      size: 19,
      color: color,
    );
  }

  Widget compactStatus(String label, IconData icon) => Tooltip(
    message: label,
    child: SizedBox.square(
      dimension: 30,
      child: _compactGlyph(icon, color: CNPalette.of(context).textSecondary),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final queue = widget.queue;
    if (queue == null) {
      return StreamBuilder<void>(
        stream: model.changes,
        builder: (context, _) => _contents(null),
      );
    }
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) => _contents(queue),
    );
  }

  Widget _contents(DownloadQueue? queue) {
    final status = model.status(widget.documentId);
    final item = queue?.itemFor(widget.documentId);
    final transfer = switch (item?.state) {
      DownloadQueueState.active when status != null => activeDownloadStatus(
        queue!,
        item!,
        knownStatus: status,
      ),
      null when queue == null && model.active == widget.documentId => status,
      _ => null,
    };
    final local = model.replicas
        .replicasForDocument(widget.documentId)
        .any(
          (replica) =>
              replica.kind != DocumentReplicaKind.remote &&
              replica.availability == DocumentAvailability.available,
        );
    if (local && status == null) {
      if (widget.compact) {
        return Align(
          alignment: Alignment.centerRight,
          child: compactStatus(
            tr('已在此设备 · 离线可读'),
            CupertinoIcons.device_laptop,
          ),
        );
      }
      return Padding(
        padding: widget.compact
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
        child: Text(tr('已在此设备 · 离线可读')),
      );
    }
    return buildDownloadProgress(
      coordinator: model,
      status: transfer,
      builder: (progress) => _controls(
        item: item,
        local: local,
        status: status,
        transfer: transfer,
        progress: progress,
      ),
    );
  }

  Widget _controls({
    required DownloadQueueItem? item,
    required bool local,
    required OfflineStatus? status,
    required OfflineStatus? transfer,
    required OfflineVerificationProgress? progress,
  }) {
    final queue = widget.queue;
    final active = item?.state == DownloadQueueState.active;
    final waiting = item?.state == DownloadQueueState.waiting;
    final retryable = item?.canRetry ?? false;
    final phase = status?.phase;
    final label = switch (item?.state) {
      DownloadQueueState.active => activeDownloadLabel(transfer, progress),
      null when showsDownloadProgress(transfer) => activeDownloadLabel(
        transfer,
        progress,
      ),
      DownloadQueueState.waiting =>
        item?.reason == null ? tr('已加入队列') : downloadQueueReason(item!.reason),
      DownloadQueueState.cancelled => tr('已取消'),
      DownloadQueueState.needsAttention => trf('待处理 · {reason}', {
        'reason': downloadQueueReason(item!.reason),
      }),
      _ => switch (phase) {
        OfflinePhase.completed when local => tr('已下载 · 离线可读'),
        OfflinePhase.cancelled => tr('已取消'),
        OfflinePhase.failed => trf('下载失败 · {error}', {
          'error': downloadQueueReason(status!.error),
        }),
        OfflinePhase.interrupted => tr('下载已中断'),
        OfflinePhase.cleanupRequired ||
        OfflinePhase.deleting => downloadQueueReason(phase?.name),
        OfflinePhase.quarantined => tr('下载文件待检查，已保留，可手动删除'),
        OfflinePhase.missing => tr('下载文件丢失'),
        _ => local ? tr('已在此设备 · 离线可读') : tr('尚未下载'),
      },
    };
    final downloadAllowed =
        queue != null &&
        !waiting &&
        !local &&
        phase != OfflinePhase.cleanupRequired &&
        phase != OfflinePhase.deleting;
    final (actionLabel, actionIcon, action) = switch ((
      active,
      phase == OfflinePhase.completed || status?.ownsFinal == true,
      downloadAllowed,
      retryable,
    )) {
      (true, _, _, _) => (
        tr('取消当前下载'),
        CupertinoIcons.xmark_circle,
        queue!.cancelCurrent,
      ),
      (_, true, _, _) => (
        tr('移除下载'),
        CupertinoIcons.trash,
        widget.showRemoveAction ? remove : null,
      ),
      (_, _, true, true) => (
        item!.reason == 'chooseSource' ? tr('选择下载来源') : tr('重试'),
        CupertinoIcons.arrow_clockwise,
        () => retry(item),
      ),
      (_, _, true, _) => (tr('加入队列'), CupertinoIcons.cloud_download, enqueue),
      _ => ('', CupertinoIcons.cloud_download, null),
    };
    if (widget.compact) {
      final showStatus =
          message != null ||
          item != null ||
          (phase != null && phase != OfflinePhase.completed);
      final buttonStyle = CNCompactWindowToolbar.buttonStyle(
        context,
        foregroundColor: CNPalette.of(context).accent,
      );
      final actionSize = widget.compactActionSize;
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (showStatus && !widget.iconOnly)
            Expanded(
              child: Text(
                message ?? label,
                style: TextStyle(
                  fontSize: 11,
                  color: CNPalette.of(context).textTertiary,
                ),
              ),
            ),
          if (action != null)
            IconButton(
              tooltip: widget.iconOnly && showStatus
                  ? '$actionLabel · ${message ?? label}'
                  : actionLabel,
              onPressed: action,
              style: actionSize == null
                  ? buttonStyle
                  : buttonStyle.copyWith(
                      fixedSize: WidgetStatePropertyAll(
                        Size.square(actionSize),
                      ),
                      minimumSize: WidgetStatePropertyAll(
                        Size.square(actionSize),
                      ),
                    ),
              icon: _compactGlyph(actionIcon),
            )
          else
            compactStatus(
              message ?? label,
              waiting
                  ? CupertinoIcons.clock
                  : local && (phase == OfflinePhase.completed || !showStatus)
                  ? CupertinoIcons.device_laptop
                  : showStatus
                  ? CupertinoIcons.exclamationmark_circle
                  : CupertinoIcons.cloud_download,
            ),
        ],
      );
    }
    return Padding(
      padding: widget.compact
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message ?? label),
          if (showsDownloadProgress(transfer))
            LinearProgressIndicator(
              value: downloadFraction(transfer, progress),
            ),
          if (action != null)
            TextButton(onPressed: action, child: Text(actionLabel)),
        ],
      ),
    );
  }
}
