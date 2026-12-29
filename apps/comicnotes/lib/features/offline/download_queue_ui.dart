import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../documents/document_capabilities.dart';
import 'download_queue.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

bool supportsQueuedDownload(DocumentFormat format) => switch (format) {
  DocumentFormat.cbz || DocumentFormat.epub || DocumentFormat.mobi => true,
  DocumentFormat.pdf => DocumentCapabilities.all.pdf,
  _ => false,
};

String downloadQueueReason(String? reason) => switch (reason) {
  'chooseSource' => tr('请选择下载来源'),
  'sourceUnavailable' || 'sourceRevoked' => tr('所选来源不可用，请检查来源账号'),
  'unauthorized' || 'authRequired' => tr('所选来源需要重新授权'),
  'forbidden' => tr('当前文件无访问权限'),
  'originalUnavailable' => tr('当前来源限制访问此文件的原件'),
  'sourceRestoring' => tr('等待来源账号恢复'),
  'missingDocument' => tr('书库已没有此文件'),
  'notFound' => tr('所选来源找不到此文件'),
  'unsupported' => tr('此文件或来源不支持离线下载'),
  'formatUnavailableOnDevice' =>
    DocumentCapabilities.all.pdf
        ? tr('此任务上次因设备格式限制暂停，可以重试')
        : DocumentCapabilities.pdfUnavailable,
  'rangeUnsupported' => tr('服务器不支持分段读取，请将文件下载到本机后导入'),
  'alreadyLocal' => tr('已有本机副本，已跳过'),
  'interrupted' => tr('上次下载中断，继续时会核对可恢复的暂存内容'),
  'timeout' => tr('来源响应超时，请手动重试'),
  'offline' => tr('网络离线，请恢复连接后继续'),
  'diskFull' => tr('磁盘空间不足'),
  'permissionDenied' => tr('下载目录不可写，请检查文件权限'),
  'storageUnavailable' => tr('下载目录暂不可访问，请接回存储设备或重新授权原目录'),
  'storageUnsupported' => tr('此位置无法安全保存下载，请在资料文件夹中选择其他位置'),
  'cleanupRequired' || 'deleting' => tr('下载文件待清理，请重启后重试'),
  'quarantined' => tr('下载文件待核实，请在卷册详情处理'),
  'versionChanged' || 'pageMapMismatch' => tr('文件版本或页面映射已改变'),
  'integrity' => tr('文件内容已改变或校验失败，原阅读记录仍保留'),
  'invalidRead' || 'invalidLength' => tr('来源返回的文件长度不正确'),
  'queueStorage' => tr('队列保存失败，请检查本机资料库后继续'),
  _ => tr('读取、写入或校验未完成，请重试'),
};

String downloadSourceLabel(DownloadQueue queue, SourceId source) =>
    queue.offline.registry.contains(source)
    ? queue.offline.registry.require(source).displayName
    : tr('来源未连接');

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
        ? trf('{name} · 副本 {index}', {'name': name, 'index': index + 1})
        : name;
  }

  if (CNNativeForms.available) {
    final selected = await CNNativeForms.show(
      title: tr('选择下载来源'),
      submit: tr('选择'),
      fields: [
        {
          'id': 'source',
          'label': tr('来源账号'),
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
      title: Text(tr('选择下载来源')),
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
          child: Text(tr('取消')),
        ),
      ],
    ),
  );
}

void finishDownloadEnqueue(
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
  if (counts.containsKey(DownloadEnqueueResult.added)) queue.start();
  final mac = CNTheme.usesDesktopControls(context);
  final details = [
    for (final (result, label) in [
      (DownloadEnqueueResult.added, mac ? tr('已排队') : tr('新增排队')),
      (DownloadEnqueueResult.alreadyLocal, tr('已有本机副本')),
      (DownloadEnqueueResult.alreadyQueued, tr('已在队列')),
      (DownloadEnqueueResult.needsSource, tr('来源需确认')),
      (DownloadEnqueueResult.missingDocument, tr('文件不可用')),
    ])
      if (counts[result] case final count?)
        trf('{label} {count} 个', {'label': label, 'count': count}),
  ];
  if (mac) {
    cnShowNotice(
      context,
      _downloadNotice(counts, failure, details),
      replaceCurrent: true,
    );
    return;
  }
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          [
            if (results.isNotEmpty)
              trf('{null} {resultsLength} 个文件，{join}。', {
                'null': failure == null ? tr('所选') : tr('已处理'),
                'resultsLength': results.length,
                'join': details.join('，'),
              }),
            if (failure != null) downloadQueueReason(failure),
          ].join(' '),
        ),
      ),
    );
}

CNNotice _downloadNotice(
  Map<DownloadEnqueueResult, int> counts,
  String? failure,
  List<String> details,
) {
  if (failure == null && counts.length == 1) {
    final MapEntry(key: result, value: count) = counts.entries.single;
    return switch (result) {
      DownloadEnqueueResult.added => CNNotice(
        title: count == 1
            ? tr('已加入下载队列')
            : trf('已将 {count} 个文件加入下载队列', {'count': count}),
        kind: CNNoticeKind.download,
      ),
      DownloadEnqueueResult.alreadyLocal => CNNotice(
        title: count == 1
            ? tr('已有本机副本')
            : trf('{count} 个文件已有本机副本', {'count': count}),
      ),
      DownloadEnqueueResult.alreadyQueued => CNNotice(
        title: count == 1
            ? tr('已在下载队列')
            : trf('{count} 个文件已在下载队列', {'count': count}),
      ),
      DownloadEnqueueResult.needsSource => CNNotice(
        title: count == 1
            ? tr('下载来源需要确认')
            : trf('{count} 个文件的下载来源需要确认', {'count': count}),
        detail: tr('请在下载队列中检查来源。'),
        kind: CNNoticeKind.warning,
      ),
      DownloadEnqueueResult.missingDocument => CNNotice(
        title: count == 1
            ? tr('文件不可用')
            : trf('{count} 个文件不可用', {'count': count}),
        kind: CNNoticeKind.warning,
      ),
    };
  }

  final added = counts.containsKey(DownloadEnqueueResult.added);
  final needsAttention =
      counts.containsKey(DownloadEnqueueResult.needsSource) ||
      counts.containsKey(DownloadEnqueueResult.missingDocument) ||
      failure != null;
  final (title, kind) = switch ((added, needsAttention)) {
    (true, true) => (tr('部分文件需要检查'), CNNoticeKind.warning),
    (false, true) when failure != null => (tr('未能加入下载队列'), CNNoticeKind.error),
    (false, true) => (tr('有文件需要检查'), CNNoticeKind.warning),
    (true, false) => (tr('下载队列已更新'), CNNoticeKind.download),
    (false, false) => (tr('无需新增下载'), CNNoticeKind.info),
  };
  return CNNotice(
    title: title,
    detail: [
      if (details.isNotEmpty) trf('{join}。', {'join': details.join('，')}),
      if (failure != null) downloadQueueReason(failure),
    ].join(' '),
    kind: kind,
  );
}

OfflineStatus? activeDownloadStatus(
  DownloadQueue queue,
  DownloadQueueItem item, {
  OfflineStatus? knownStatus,
}) {
  if (queue.offline.active != item.documentId) return null;
  final status = knownStatus ?? queue.offline.status(item.documentId);
  return status?.id == item.operationId ? status : null;
}

/// Keep the queue and catalog out of the high-frequency progress rebuilds.
/// A control mounted mid-verification gets the last sample immediately.
Widget buildDownloadProgress({
  required OfflineCoordinator coordinator,
  required OfflineStatus? status,
  required Widget Function(OfflineVerificationProgress?) builder,
}) {
  if (status == null || status.phase != OfflinePhase.verifying) {
    return builder(null);
  }
  return StreamBuilder<OfflineVerificationProgress>(
    key: ValueKey(status.id),
    stream: coordinator.verificationChanges,
    initialData: coordinator.verificationProgress,
    builder: (_, snapshot) {
      final progress = snapshot.data;
      return builder(progress?.operationId == status.id ? progress : null);
    },
  );
}

String activeDownloadLabel(
  OfflineStatus? status, [
  OfflineVerificationProgress? progress,
]) => switch (status?.phase) {
  OfflinePhase.preparing => tr('正在准备下载'),
  OfflinePhase.transferring when status!.size > 0 => trf(
    '下载中 · {written} / {size}',
    {
      'written': _formatBytes(status.written),
      'size': _formatBytes(status.size),
    },
  ),
  OfflinePhase.transferring => tr('下载中 · 大小待确认'),
  OfflinePhase.verifying => _verificationLabel(progress),
  OfflinePhase.publishing => tr('保存中'),
  _ => tr('检查文件'),
};

String _verificationLabel(OfflineVerificationProgress? progress) {
  if (progress == null) return tr('校验中');
  final done = progress.completed;
  final total = progress.total;
  final known = total != null && total > 0;
  return switch (progress.stage) {
    OfflineVerificationStage.file when known => trf('校验文件 · {done} / {total}', {
      'done': _formatBytes(done),
      'total': _formatBytes(total),
    }),
    OfflineVerificationStage.file => trf('已校验 {done}', {
      'done': _formatBytes(done),
    }),
    OfflineVerificationStage.pages when known => trf('已检查 {done} / {total} 页', {
      'done': done,
      'total': total,
    }),
    OfflineVerificationStage.pages when done == 0 => tr('正在确认页数…'),
    OfflineVerificationStage.pages => trf('已检查 {done} 页', {'done': done}),
    OfflineVerificationStage.source => tr('正在核对来源版本…'),
  };
}

String _formatBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '$bytes B';
}

String downloadSpeedLabel(double bytesPerSecond) =>
    '${_formatBytes(bytesPerSecond.round())}/s';

String retainedDownloadLabel(int bytes) =>
    trf('保留 {bytes} · 重试时核对来源后续传', {'bytes': _formatBytes(bytes)});

bool showsDownloadProgress(OfflineStatus? status) =>
    status?.phase == OfflinePhase.transferring ||
    status?.phase == OfflinePhase.verifying;

double? downloadFraction(
  OfflineStatus? status, [
  OfflineVerificationProgress? progress,
]) => switch (status?.phase) {
  OfflinePhase.transferring when status!.size > 0 =>
    (status.written / status.size).clamp(0.0, 1.0),
  OfflinePhase.verifying => progress?.fraction,
  _ => null,
};
