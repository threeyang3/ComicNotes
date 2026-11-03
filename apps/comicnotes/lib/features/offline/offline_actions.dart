import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'download_queue.dart';
import 'download_queue_ui.dart';

/// Removes only the coordinator-owned download after explicit confirmation.
/// The caller presents failures; cancelling leaves every file and record intact.
Future<bool> removeDownloadedCopy(
  BuildContext context,
  OfflineCoordinator coordinator,
  DocumentId id,
) async {
  final others = coordinator.replicas
      .replicasForDocument(id)
      .where(
        (replica) =>
            replica.id != coordinator.status(id)?.replicaId &&
            replica.availability == DocumentAvailability.available &&
            coordinator.registry.contains(replica.sourceId),
      );
  final yes = await cnConfirm(
    context,
    title: '删除下载？',
    message:
        '仅移除此设备上的下载文件，保留漫画条目、阅读进度和笔记。之后阅读需要可用的其他副本或网络。${others.isEmpty ? '\n这是最后一个可用副本，删除后暂时无法阅读。' : ''}',
    confirm: '仅删除下载',
    destructive: true,
  );
  if (!yes || !context.mounted) return false;
  await coordinator.remove(id);
  return true;
}

class OfflineActions extends StatefulWidget {
  const OfflineActions({
    super.key,
    required this.coordinator,
    this.queue,
    required this.documentId,
    this.compact = false,
  });
  final OfflineCoordinator coordinator;
  final DownloadQueue? queue;
  final DocumentId documentId;
  final bool compact;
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
                  'busy' => '已有下载或清理操作，请稍后重试',
                  'inUse' => '请先关闭正在打开或阅读的文档',
                  'alreadyLocal' => '已有本地副本，可以本地阅读',
                  'queueStorage' => downloadQueueReason(e.code),
                  _ => '操作未完成，请检查来源或本地文件',
                }
              : '操作未完成，请稍后重试',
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
    showDownloadEnqueueSummary(context, queue, [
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

  Widget compactLabel(String label, {required bool available}) {
    final palette = CNPalette.of(context);
    final color = available
        ? (Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF8AC7AC)
              : const Color(0xFF347C68))
        : palette.textTertiary;
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (available)
          Icon(CupertinoIcons.checkmark_circle_fill, size: 12, color: color),
        Text(label, style: TextStyle(fontSize: 11, color: color)),
      ],
    );
  }

  Widget compactAction(String label, IconData icon, VoidCallback action) =>
      CNNativeGlass.surface(
        context,
        IconButton(
          tooltip: label,
          onPressed: action,
          color: CNPalette.of(context).accent,
          icon: Icon(icon),
        ),
        12,
        background: false,
      ) ??
      TextButton.icon(
        onPressed: action,
        icon: Icon(icon, size: 13),
        label: Text(label),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 24),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          textStyle: const TextStyle(
            fontFamily: '.AppleSystemUIFont',
            fontSize: 11,
          ),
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
    final active = item?.state == DownloadQueueState.active;
    final waiting = item?.state == DownloadQueueState.waiting;
    final retryable =
        item?.state == DownloadQueueState.needsAttention ||
        item?.state == DownloadQueueState.cancelled;
    final transfer = active ? activeDownloadStatus(queue!, item!) : null;
    final fraction = downloadFraction(transfer);
    final local = model.replicas
        .replicasForDocument(widget.documentId)
        .any(
          (replica) =>
              replica.kind != DocumentReplicaKind.remote &&
              replica.availability == DocumentAvailability.available,
        );
    if (local && status == null) {
      if (widget.compact) {
        return compactLabel('已在此设备 · 离线可读', available: true);
      }
      return Padding(
        padding: widget.compact
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
        child: const Text('已在此设备 · 离线可读'),
      );
    }
    final phase = status?.phase;
    final label = switch (item?.state) {
      DownloadQueueState.active => activeDownloadLabel(transfer),
      DownloadQueueState.waiting =>
        item?.reason == null ? '已加入队列' : downloadQueueReason(item!.reason),
      DownloadQueueState.cancelled => '已取消',
      DownloadQueueState.needsAttention =>
        '待处理 · ${downloadQueueReason(item!.reason)}',
      _ => switch (phase) {
        OfflinePhase.completed when local => '已下载 · 离线可读',
        OfflinePhase.cancelled => '已取消',
        OfflinePhase.failed => '下载失败 · ${downloadQueueReason(status!.error)}',
        OfflinePhase.interrupted => '下载已中断',
        OfflinePhase.cleanupRequired ||
        OfflinePhase.deleting => downloadQueueReason(phase?.name),
        OfflinePhase.quarantined => '下载文件待检查，已保留，可手动删除',
        OfflinePhase.missing => '下载文件丢失',
        _ => local ? '已在此设备 · 离线可读' : '尚未下载',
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
        '取消当前下载',
        CupertinoIcons.xmark_circle,
        queue!.cancelCurrent,
      ),
      (_, true, _, _) => ('删除下载', CupertinoIcons.trash, remove),
      (_, _, true, true) => (
        item!.reason == 'chooseSource' ? '选择下载来源' : '重试',
        CupertinoIcons.arrow_clockwise,
        () => retry(item),
      ),
      (_, _, true, _) => ('加入队列', CupertinoIcons.cloud_download, enqueue),
      _ => ('', CupertinoIcons.cloud_download, null),
    };
    if (widget.compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              compactLabel(
                message ?? label,
                available: message == null && local,
              ),
              if (action != null)
                compactAction(actionLabel, actionIcon, action),
            ],
          ),
          if (transfer?.phase == OfflinePhase.transferring)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 2,
                borderRadius: BorderRadius.circular(2),
              ),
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
          if (transfer?.phase == OfflinePhase.transferring)
            LinearProgressIndicator(value: fraction),
          if (action != null)
            TextButton(onPressed: action, child: Text(actionLabel)),
        ],
      ),
    );
  }
}
