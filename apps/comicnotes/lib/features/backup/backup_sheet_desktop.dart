import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';
import 'library_backup.dart';

class BackupSheet extends StatefulWidget {
  const BackupSheet({
    super.key,
    required this.backup,
    required this.isDownloading,
  });
  final LibraryBackup backup;
  final bool Function() isDownloading;
  @override
  State<BackupSheet> createState() => _BackupSheetState();
}

class _BackupSheetState extends State<BackupSheet> {
  bool _busy = false, _pending = false;
  String _status = '';
  @override
  void initState() {
    super.initState();
    _pending = widget.backup.hasPendingRestore;
    if (_pending) _status = tr('有待恢复任务。请退出再启动漫笺，或取消待恢复任务。');
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (widget.isDownloading()) {
      setState(() => _status = tr('请等待下载完成，或先取消下载。'));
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
        setState(() => _status = tr('操作未完成：请检查备份完整性、可用空间及所选文件夹权限。原资料未删除。'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backup() => _run(() async {
    final path = await getDirectoryPath(confirmButtonText: tr('保存备份'));
    if (path == null) return;
    final output = await widget.backup.create(path);
    if (mounted) {
      setState(() => _status = trf('备份完成\n{output}', {'output': output}));
    }
  });
  Future<void> _restore() => _run(() async {
    final path = await getDirectoryPath(confirmButtonText: tr('选择漫笺备份文件夹'));
    if (path == null) return;
    final info = await widget.backup.inspect(path);
    if (!mounted) return;
    final confirmed = await cnConfirm(
      context,
      title: tr('恢复这份资料库？'),
      message: _restoreMessage(info),
      confirm: tr('准备恢复'),
    );
    if (confirmed != true) return;
    await widget.backup.prepareRestore(path);
    if (mounted) {
      setState(() {
        _pending = true;
        _status = tr('恢复已准备好。请退出漫笺，再重新打开。退出前的新改动会留在恢复前副本中。');
      });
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('保存书库、笔记图片、阅读进度、设置和已下载漫画。恢复适用于此设备上的同一资料库，外部原文件与登录信息需另外保管。'),
              ),
              const SizedBox(height: 8),
              Text(LibraryBackup.onlineBackupSummary),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    icon: const Icon(CupertinoIcons.archivebox, size: 16),
                    onPressed: _busy || _pending ? null : _backup,
                    label: Text(tr('创建备份')),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(
                      CupertinoIcons.arrow_counterclockwise,
                      size: 16,
                    ),
                    onPressed: _busy || _pending ? null : _restore,
                    label: Text(tr('从备份恢复')),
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
                              _status = tr('已取消待恢复任务');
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

String _restoreMessage(Map<String, dynamic> info) => [
  trf('备份时间：{createdAt}\n下次启动使用此备份，当前资料将保留为恢复前副本。', {
    'createdAt': info['createdAt'],
  }),
  LibraryBackup.onlineRestoreSummary(info),
].join('\n');

Future<void> showBackupPanel(
  BuildContext context,
  LibraryBackup backup,
  bool Function() isDownloading, {
  bool parentSettings = false,
}) async {
  if (!CNNativeForms.available) {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BackupSheet(backup: backup, isDownloading: isDownloading),
    );
    return;
  }
  var busy = false;
  var pending = backup.hasPendingRestore;
  var status = pending ? tr('已有待恢复任务，请退出后重新打开漫笺。') : '';
  late CNNativePanel panel;
  List<Map<String, Object?>> content() => [
    {'label': tr('备份书库、笔记图片、阅读进度、设置和已下载漫画。恢复适用于这台 Mac。登录信息和外部原文件不包含在备份中。')},
    {'label': LibraryBackup.onlineBackupSummary},
    {
      'type': 'button',
      'id': 'backup',
      'label': tr('创建备份'),
      'enabled': !busy && !pending,
    },
    {
      'type': 'button',
      'id': 'restore',
      'label': tr('从备份恢复'),
      'enabled': !busy && !pending,
    },
    if (pending)
      {
        'type': 'button',
        'id': 'cancel',
        'label': tr('取消待恢复任务'),
        'enabled': !busy,
      },
    if (busy) {'label': tr('正在处理，请稍候…'), 'busy': true},
    if (status.isNotEmpty) {'label': status},
  ];
  panel = CNNativePanel(
    title: tr('备份与恢复'),
    items: content(),
    parentSettings: parentSettings,
    onAction: (id, _) async {
      if (busy) return;
      if (isDownloading()) {
        status = tr('请等待下载完成，或先取消下载。');
        await panel.update(content());
        return;
      }
      busy = true;
      await panel.update(content());
      try {
        if (id == 'cancel') {
          await backup.cancelRestore();
          pending = false;
          status = tr('已取消待恢复任务');
        } else {
          final path = await panel.directory(
            id == 'backup' ? tr('保存备份') : tr('选择备份文件夹'),
          );
          if (path != null) {
            if (id == 'backup') {
              status = trf('备份完成\n{output}', {
                'output': await backup.create(path),
              });
            } else {
              final info = await backup.inspect(path);
              if (context.mounted &&
                  await cnConfirm(
                    context,
                    title: tr('恢复这份资料库？'),
                    message: _restoreMessage(info),
                    confirm: tr('准备恢复'),
                    parentSettings: parentSettings,
                  )) {
                await backup.prepareRestore(path);
                pending = true;
                status = tr('已准备恢复。请退出漫笺，再重新打开。');
              }
            }
          }
        }
      } catch (_) {
        status = tr('操作未完成，请检查备份完整性、空间和文件夹权限。原资料未删除。');
      } finally {
        busy = false;
        await panel.update(content());
      }
    },
  );
  await panel.show();
}
