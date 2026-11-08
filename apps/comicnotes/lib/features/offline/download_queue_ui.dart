import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../documents/document_capabilities.dart';
import 'download_queue.dart';

bool supportsQueuedDownload(DocumentFormat format) => switch (format) {
  DocumentFormat.cbz ||
  DocumentFormat.epub ||
  DocumentFormat.mobi ||
  DocumentFormat.pdf => true,
  _ => false,
};

String downloadQueueReason(String? reason) => switch (reason) {
  'chooseSource' => '请选择下载来源',
  'sourceUnavailable' || 'sourceRevoked' => '所选来源不可用，请检查来源账号',
  'unauthorized' || 'authRequired' => '所选来源需要重新授权',
  'forbidden' => '当前文件无访问权限',
  'originalUnavailable' => '当前来源限制访问此文件的原件',
  'sourceRestoring' => '等待来源账号恢复',
  'missingDocument' => '书库已没有此文件',
  'notFound' => '所选来源找不到此文件',
  'unsupported' => '此文件或来源不支持离线下载',
  'formatUnavailableOnDevice' => DocumentCapabilities.ipadPdfUnavailable,
  'rangeUnsupported' => '服务器不支持分段读取，请将文件下载到本机后导入',
  'alreadyLocal' => '已有本机副本，已跳过',
  'interrupted' => '上次下载中断，继续时可能从头开始',
  'timeout' => '来源响应超时，请手动重试',
  'offline' => '网络离线，请恢复连接后继续',
  'diskFull' => '磁盘空间不足',
  'permissionDenied' => '下载目录不可写，请检查文件权限',
  'cleanupRequired' || 'deleting' => '下载文件待清理，请重启后重试',
  'quarantined' => '下载文件待核实，请在卷册详情处理',
  'versionChanged' || 'pageMapMismatch' => '文件版本或页面映射已改变',
  'integrity' => '文件内容已改变或校验失败，原阅读记录仍保留',
  'invalidRead' || 'invalidLength' => '来源返回的文件长度不正确',
  'queueStorage' => '队列保存失败，请检查本机资料库后继续',
  _ => '读取、写入或校验未完成，请重试',
};

String downloadSourceLabel(DownloadQueue queue, SourceId source) =>
    queue.offline.registry.contains(source)
    ? queue.offline.registry.require(source).displayName
    : '来源未连接';

Future<DocumentReplicaId?> chooseDownloadSource(
  BuildContext context,
  DownloadQueue queue,
  List<DocumentReplica> candidates,
) async {
  if (candidates.isEmpty) return null;
  if (candidates.length == 1) return candidates.single.id;
  final labels = {
    for (final r in candidates) r.id: downloadSourceLabel(queue, r.sourceId),
  };
  final names = labels.values.toList();
  String label(int index) {
    final name = names[index];
    return names.where((other) => other == name).length > 1
        ? '$name · 副本 ${index + 1}'
        : name;
  }

  if (CNNativeForms.available) {
    final selected = await CNNativeForms.show(
      title: '选择下载来源',
      submit: '选择',
      fields: [
        {
          'id': 'source',
          'label': '来源账号',
          'value': candidates.first.id.value,
          'options': [
            for (var i = 0; i < candidates.length; i++)
              {'value': candidates[i].id.value, 'label': label(i)},
          ],
        },
      ],
    );
    final value = selected?['source'];
    return value is String ? DocumentReplicaId(value) : null;
  }
  return showDialog<DocumentReplicaId>(
    context: context,
    builder: (context) => CNDialog(
      title: const Text('选择下载来源'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < candidates.length; i++)
            ListTile(
              dense: true,
              leading: const Icon(CupertinoIcons.cloud, size: 20),
              title: Text(label(i)),
              onTap: () => Navigator.pop(context, candidates[i].id),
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

void showDownloadEnqueueSummary(
  BuildContext context,
  DownloadQueue queue,
  List<DownloadEnqueueResult> results, {
  String? failure,
}) {
  if (results.isEmpty && failure == null) return;
  final counts = <DownloadEnqueueResult, int>{};
  for (final result in results) {
    counts.update(result, (count) => count + 1, ifAbsent: () => 1);
  }
  final added = counts[DownloadEnqueueResult.added] ?? 0;
  final details = [
    for (final (result, label) in [
      (DownloadEnqueueResult.added, '新增排队'),
      (DownloadEnqueueResult.alreadyLocal, '已有本机副本'),
      (DownloadEnqueueResult.alreadyQueued, '已在队列'),
      (DownloadEnqueueResult.needsSource, '来源需确认'),
      (DownloadEnqueueResult.missingDocument, '文件不可用'),
    ])
      if (counts[result] case final count?) '$label $count 个',
  ];
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          [
            if (results.isNotEmpty)
              '${failure == null ? '所选' : '已处理'} ${results.length} 个文件，${details.join('，')}。',
            if (failure != null) downloadQueueReason(failure),
          ].join(' '),
        ),
        action: failure == null && added > 0 && !queue.running
            ? SnackBarAction(label: '开始队列', onPressed: queue.start)
            : null,
      ),
    );
}

OfflineStatus? activeDownloadStatus(
  DownloadQueue queue,
  DownloadQueueItem item,
) {
  if (queue.offline.active != item.documentId) return null;
  final status = queue.offline.status(item.documentId);
  return status?.id == item.operationId ? status : null;
}

String activeDownloadLabel(OfflineStatus? status) => switch (status?.phase) {
  OfflinePhase.preparing => '正在准备下载',
  OfflinePhase.transferring when status!.size > 0 =>
    '下载中 · ${_formatBytes(status.written)} / ${_formatBytes(status.size)}',
  OfflinePhase.transferring => '下载中 · 大小待确认',
  OfflinePhase.verifying => '校验中',
  OfflinePhase.publishing => '保存中',
  _ => '检查文件',
};

String _formatBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '$bytes B';
}

String downloadSpeedLabel(double bytesPerSecond) =>
    '${_formatBytes(bytesPerSecond.round())}/s';

double? downloadFraction(OfflineStatus? status) =>
    status?.phase == OfflinePhase.transferring && status!.size > 0
    ? (status.written / status.size).clamp(0.0, 1.0)
    : null;
