import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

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
    required this.documentId,
    this.compact = false,
  });
  final OfflineCoordinator coordinator;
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
                  'needsInspection' => '请先完成文档检查',
                  _ => '操作未完成，请检查来源或本地文件',
                }
              : '操作未完成，请稍后重试',
        );
      }
    }
  }

  Future<void> download() => run(() async {
    final candidates = model.remoteCandidates(widget.documentId);
    DocumentReplicaId? source;
    if (candidates.length > 1) {
      if (CNNativeForms.available) {
        final selected = await CNNativeForms.show(
          title: '选择下载来源',
          submit: '下载',
          fields: [
            {
              'id': 'source',
              'label': '来源账号',
              'value': candidates.first.id.value,
              'options': [
                for (final r in candidates)
                  {
                    'value': r.id.value,
                    'label': model.registry.contains(r.sourceId)
                        ? model.registry.require(r.sourceId).displayName
                        : '不可用来源',
                  },
              ],
            },
          ],
        );
        if (selected != null) {
          source = DocumentReplicaId(selected['source'] as String);
        }
      } else {
        source = await showDialog<DocumentReplicaId>(
          context: context,
          builder: (context) => CNDialog(
            title: const Text('选择下载来源'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final r in candidates)
                  ListTile(
                    dense: true,
                    leading: const Icon(CupertinoIcons.cloud, size: 20),
                    trailing: const Icon(
                      CupertinoIcons.chevron_right,
                      size: 14,
                    ),
                    onTap: () => Navigator.pop(context, r.id),
                    title: Text(
                      model.registry.contains(r.sourceId)
                          ? model.registry.require(r.sourceId).displayName
                          : '不可用来源',
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
            ],
          ),
        );
      }
      if (source == null || !mounted) return;
    }
    final pending = model.download(widget.documentId, sourceReplica: source);
    if (mounted) setState(() {});
    await pending;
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
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: model.changes,
    builder: (context, _) {
      final status = model.status(widget.documentId);
      final active = model.active == widget.documentId;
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
      final label = active
          ? switch (phase) {
              OfflinePhase.transferring =>
                '下载中 ${status!.written} / ${status.size} bytes',
              OfflinePhase.verifying => '校验中',
              OfflinePhase.publishing => '保存中',
              _ => '准备下载',
            }
          : switch (phase) {
              OfflinePhase.completed => '已下载 · 离线可读',
              OfflinePhase.cancelled => '已取消',
              OfflinePhase.failed =>
                '下载失败 · ${switch (status!.error) {
                  'diskFull' => '磁盘空间不足',
                  'permissionDenied' => '没有文件写入权限',
                  'versionChanged' || 'pageMapMismatch' => '文件版本或页面映射已改变',
                  'invalidRead' || 'invalidLength' => '来源返回的长度不正确',
                  _ => '读取、写入或校验未完成',
                }}',
              OfflinePhase.interrupted => '下载已中断',
              OfflinePhase.cleanupRequired ||
              OfflinePhase.deleting => '待清理，请重启后重试',
              OfflinePhase.quarantined => '下载文件待检查，已保留，可手动删除',
              OfflinePhase.missing => '下载文件丢失',
              _ => '尚未下载',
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
                  available: message == null && phase == OfflinePhase.completed,
                ),
                if (active)
                  compactAction(
                    '取消下载',
                    CupertinoIcons.xmark_circle,
                    () => model.cancel(widget.documentId),
                  )
                else if (phase == OfflinePhase.completed ||
                    status?.ownsFinal == true)
                  compactAction('删除下载', CupertinoIcons.trash, remove)
                else if (phase != OfflinePhase.cleanupRequired &&
                    phase != OfflinePhase.deleting)
                  compactAction(
                    status == null || phase == OfflinePhase.deleted
                        ? '下载到此设备'
                        : '从头重试',
                    CupertinoIcons.cloud_download,
                    download,
                  ),
              ],
            ),
            if (active && phase == OfflinePhase.transferring)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: LinearProgressIndicator(
                  value: status!.written / status.size,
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
            if (active && phase == OfflinePhase.transferring)
              LinearProgressIndicator(value: status!.written / status.size),
            Wrap(
              children: [
                if (active)
                  TextButton(
                    onPressed: () => model.cancel(widget.documentId),
                    child: const Text('取消下载'),
                  )
                else if (phase == OfflinePhase.completed ||
                    status?.ownsFinal == true)
                  TextButton(onPressed: remove, child: const Text('删除下载'))
                else if (phase != OfflinePhase.cleanupRequired &&
                    phase != OfflinePhase.deleting)
                  TextButton(
                    onPressed: download,
                    child: Text(
                      status == null || phase == OfflinePhase.deleted
                          ? '下载到此设备'
                          : '从头重试',
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
