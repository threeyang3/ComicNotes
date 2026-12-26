import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_ipad/comicnotes_ipad.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import '../../platform/mobile_file_transfer.dart';
import 'library_backup.dart';

/// Preserve the existing backup format, identity checks and restore staging.
/// The document provider receives a copy after snapshot creation succeeds.
class IPadBackupSheet extends StatefulWidget {
  const IPadBackupSheet({
    super.key,
    required this.backup,
    required this.isDownloading,
    this.transfer = const IPadFileTransfer(),
  });
  final LibraryBackup backup;
  final bool Function() isDownloading;
  final IPadFileTransfer transfer;

  @override
  State<IPadBackupSheet> createState() => _IPadBackupSheetState();
}

class _IPadBackupSheetState extends State<IPadBackupSheet> {
  bool _busy = false;
  late bool _pending = widget.backup.hasPendingRestore;
  String _status = '';

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    if (widget.isDownloading()) {
      setState(() => _status = tr('请先完成或取消下载，再操作完整备份。'));
      return;
    }
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      await operation();
    } catch (_) {
      if (mounted) {
        setState(() => _status = tr('操作未完成。请检查文件权限、存储空间及备份完整性；现有资料未被覆盖。'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() => _run(() async {
    final stage = await createMobileTransferStage('manjian-backup-export-');
    try {
      final output = await widget.backup.create(stage.path);
      if (!mounted) return;
      final exported = await widget.transfer.exportDirectory(output);
      if (mounted) {
        setState(
          () => _status = exported
              ? tr('完整备份已导出到你选择的位置。登录凭据与外部漫画原件不在其中。')
              : tr('已取消导出。没有把临时备份当作已保存的备份。'),
        );
      }
    } finally {
      if (await stage.exists()) await stage.delete(recursive: true);
    }
  });

  Future<void> _restore() => _run(() async {
    final imported = await widget.transfer.importBackup();
    if (imported == null) return;
    try {
      final info = await widget.backup.inspect(imported.path);
      if (!mounted) return;
      final confirmed = await cnConfirm(
        context,
        title: tr('准备恢复这份备份？'),
        message: [
          trf(
            '备份时间：{createdAt}\n'
            '仅支持当前这次安装的资料目录生成的完整备份。'
            '下次启动前保留现有资料副本，登录凭据不从备份复制。',
            {'createdAt': info['createdAt']},
          ),
          LibraryBackup.onlineRestoreSummary(info),
        ].join('\n'),
        confirm: tr('准备恢复'),
      );
      if (!confirmed || !mounted) return;
      await widget.backup.prepareRestore(imported.path);
      if (mounted) {
        setState(() {
          _pending = true;
          _status = tr(
            '恢复已准备好。请完全退出漫笺后重新打开。'
            '不要卸载应用；当前资料会保留为恢复前副本。',
          );
        });
      }
    } finally {
      await imported.close();
    }
  });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: CNDialog(
      title: Text(tr('备份与恢复')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr(
                  '完整备份包含书库、笔记图片、阅读进度、设置及托管漫画。'
                  '先生成并校验副本，再通过系统文件选择器选择保存位置。',
                ),
              ),
              const SizedBox(height: 8),
              Text(LibraryBackup.onlineBackupSummary),
              const SizedBox(height: 8),
              Text(tr('完整备份用于恢复当前安装的资料库。跨设备接续请使用书库同步。')),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: _busy || _pending ? null : _export,
                    icon: const Icon(CupertinoIcons.share, size: 18),
                    label: Text(tr('导出完整备份…')),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy || _pending ? null : _restore,
                    icon: const Icon(
                      CupertinoIcons.arrow_counterclockwise,
                      size: 18,
                    ),
                    label: Text(tr('选择备份恢复…')),
                  ),
                ],
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: LinearProgressIndicator(),
                ),
              if (_status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: SelectableText(_status),
                ),
              if (_pending)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await widget.backup.cancelRestore();
                          if (mounted) {
                            setState(() {
                              _pending = false;
                              _status = tr('已取消待恢复任务。');
                            });
                          }
                        }),
                  child: Text(tr('取消待恢复任务')),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(tr('关闭')),
        ),
      ],
    ),
  );
}
