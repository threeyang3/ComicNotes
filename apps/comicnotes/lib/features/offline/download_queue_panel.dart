import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/edition_tags.dart';
import '../library/library_macos_chrome.dart';
import '../library/volume_display_name.dart';
import '../privacy/privacy_space_controller.dart';
import 'download_queue.dart';
import 'download_queue_ui.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Download controls and queue entries shared by the desktop and iPad.
class DownloadQueuePanel extends StatelessWidget {
  const DownloadQueuePanel({
    super.key,
    required this.queue,
    required this.catalog,
    this.showTitle = true,
    this.privacy,
  });

  final DownloadQueue queue;
  final LibraryCatalog catalog;
  final bool showTitle;
  final PrivacySpaceController? privacy;

  @override
  Widget build(BuildContext context) {
    // iPad keeps this panel mounted while hidden. Resolve summaries in each row
    // builder so an empty queue does not read the library.
    return ListenableBuilder(
      listenable: Listenable.merge([queue, privacy]),
      builder: (context, _) => _contents(context),
    );
  }

  Widget _contents(BuildContext context) {
    final allItems = queue.items;
    final scope = privacy;
    final filtered =
        scope != null &&
        (scope.unavailable || scope.hiddenSeriesIds.isNotEmpty);
    final items = filtered
        ? allItems.where((item) {
            final entry = catalog.browseDocument(item.documentId);
            return entry != null && !scope.isPrivate(entry.series.id);
          }).toList()
        : allItems;
    final complete = items.length == allItems.length;
    final waiting = [
      for (final item in items)
        if (item.state == DownloadQueueState.waiting) item.documentId,
    ];
    final canClear = complete && items.any((item) => item.finished);
    final recoverable = complete ? queue.recoverableCount : 0;
    final active = items.where((item) => item == queue.active).firstOrNull;
    final running = complete ? queue.running : active != null;
    final status = active != null ? activeDownloadStatus(queue, active) : null;
    final stateText = switch ((
      running,
      active != null,
      waiting.isNotEmpty,
      complete && queue.blockedByReading,
    )) {
      (false, true, _, _) => tr('当前任务完成后停止'),
      (false, false, _, _) => tr('队列已停止'),
      (true, false, true, true) => tr('阅读优先，退出阅读后继续队列'),
      (true, true, _, _) => null,
      (true, false, true, _) when complete && queue.blockedByAccounts => tr(
        '等待来源账号恢复',
      ),
      _ => tr('无活动下载'),
    };
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        if (complete && queue.running)
          OutlinedButton(onPressed: queue.stop, child: Text(tr('停止后续任务')))
        else if (complete)
          FilledButton(
            onPressed: waiting.isEmpty && queue.problem != 'queueStorage'
                ? null
                : queue.start,
            child: Text(tr('继续队列')),
          ),
        if (active != null)
          TextButton(onPressed: queue.cancelCurrent, child: Text(tr('取消当前下载'))),
        if (recoverable > 0)
          TextButton(
            key: const ValueKey('download-retry-network'),
            onPressed: () {
              if (queue.retryRecoverable() > 0) queue.start();
            },
            child: Text(
              trf('重试网络任务（{recoverable}）', {'recoverable': recoverable}),
            ),
          ),
        if (canClear)
          TextButton(
            onPressed: queue.clearFinished,
            child: Text(tr('清除已结束记录')),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showTitle) ...[
                Text(tr('下载队列'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
              ],
              buildDownloadProgress(
                coordinator: queue.offline,
                status: running ? status : null,
                builder: (progress) => Text(
                  trf('{stateText} · {waitingLength} 个文件等待', {
                    'stateText':
                        stateText ?? activeDownloadLabel(status, progress),
                    'waitingLength': waiting.length,
                  }),
                ),
              ),
              if ((complete ? queue.problem : null) case final reason?)
                Text(
                  downloadQueueReason(reason),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 8),
              if (usesDesktopLibraryChrome(context))
                CNMacControlGroup(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: actions,
                )
              else
                actions,
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: items.isEmpty
              ? Center(child: Text(tr('队列为空。可以从作品详情选择文件加入队列。')))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final waitingIndex = waiting.indexOf(item.documentId);
                    return _DownloadQueueRow(
                      key: ValueKey('download-item-${item.documentId.value}'),
                      queue: queue,
                      item: item,
                      status: item == active ? status : null,
                      entry: catalog.browseDocument(item.documentId),
                      canMoveUp: complete && waitingIndex > 0,
                      canMoveDown:
                          complete &&
                          waitingIndex >= 0 &&
                          waitingIndex < waiting.length - 1,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _DownloadQueueRow extends StatelessWidget {
  const _DownloadQueueRow({
    super.key,
    required this.queue,
    required this.item,
    required this.status,
    required this.entry,
    required this.canMoveUp,
    required this.canMoveDown,
  });

  final DownloadQueue queue;
  final DownloadQueueItem item;
  final OfflineStatus? status;
  final LibraryEntry? entry;
  final bool canMoveUp, canMoveDown;

  Future<void> _retry(BuildContext context) async {
    DocumentReplicaId? source;
    if (item.sourceReplicaId == null) {
      final candidates = queue.offline.remoteCandidates(item.documentId);
      source = await chooseDownloadSource(context, queue, candidates);
      if (!context.mounted || (candidates.length > 1 && source == null)) {
        return;
      }
    }
    queue.retry(item.documentId, sourceReplica: source);
  }

  @override
  Widget build(BuildContext context) {
    final itemId = item.documentId;
    final book = entry;
    final editions = book == null
        ? const <String>[]
        : editionLabelsForEntry(book);
    final sourceId = item.sourceId;
    final speed = status?.phase == OfflinePhase.transferring
        ? queue.offline.transferBytesPerSecond
        : null;
    final retained = item.state == DownloadQueueState.active
        ? 0
        : queue.offline.retainedBytes(itemId);
    final label = switch (item.state) {
      DownloadQueueState.waiting =>
        item.reason == null ? tr('等待下载') : downloadQueueReason(item.reason),
      DownloadQueueState.active => null,
      DownloadQueueState.needsAttention => trf('待处理 · {reason}', {
        'reason': downloadQueueReason(item.reason),
      }),
      DownloadQueueState.completed =>
        item.reason == 'alreadyLocal'
            ? downloadQueueReason(item.reason)
            : tr('下载完成'),
      DownloadQueueState.cancelled => tr('已取消'),
    };
    final removing = queue.isRemoving(itemId);
    final retryable = item.canRetry && !removing;
    final removable = item.canRemove && !removing;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            book == null
                ? tr('书库文件不可用')
                : volumeDisplayName(book, includeSeries: true),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (editions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: EditionTags.labels(editions),
            ),
          buildDownloadProgress(
            coordinator: queue.offline,
            status: status,
            builder: (progress) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    if (book != null && editions.isEmpty) tr('未指定版本'),
                    if (sourceId != null) downloadSourceLabel(queue, sourceId),
                    label ?? activeDownloadLabel(status, progress),
                    if (speed != null) downloadSpeedLabel(speed),
                    if (retained > 0) retainedDownloadLabel(retained),
                  ].join(' · '),
                  style: TextStyle(color: CNPalette.of(context).textSecondary),
                ),
                if (showsDownloadProgress(status))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: LinearProgressIndicator(
                      value: downloadFraction(status, progress),
                    ),
                  ),
              ],
            ),
          ),
          if (removing) Text(tr('正在移出队列…')),
          if (removable || retryable)
            Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (item.state == DownloadQueueState.waiting) ...[
                  IconButton(
                    key: ValueKey('download-up-${itemId.value}'),
                    tooltip: tr('上移'),
                    onPressed: canMoveUp ? () => queue.move(itemId, -1) : null,
                    icon: const Icon(CupertinoIcons.arrow_up, size: 16),
                  ),
                  IconButton(
                    key: ValueKey('download-down-${itemId.value}'),
                    tooltip: tr('下移'),
                    onPressed: canMoveDown ? () => queue.move(itemId, 1) : null,
                    icon: const Icon(CupertinoIcons.arrow_down, size: 16),
                  ),
                ],
                if (retryable)
                  TextButton(
                    onPressed: () => _retry(context),
                    child: Text(
                      item.reason == 'chooseSource' ? tr('选择下载来源') : tr('重试'),
                    ),
                  ),
                if (removable)
                  TextButton(
                    onPressed: () => queue.remove(itemId),
                    child: Text(tr('移出队列')),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
