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
    if (_pending) _status = '有待恢复任务。请退出再启动漫笺，或取消待恢复任务。';
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (widget.isDownloading()) {
      setState(() => _status = '请等待下载完成，或先取消下载。');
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
        setState(() => _status = '操作未完成：请检查备份完整性、可用空间及所选文件夹权限。原资料未删除。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backup() => _run(() async {
    final path = await getDirectoryPath(confirmButtonText: '保存备份');
    if (path == null) return;
    final output = await widget.backup.create(path);
    if (mounted) setState(() => _status = '备份完成\n$output');
  });
  Future<void> _restore() => _run(() async {
    final path = await getDirectoryPath(confirmButtonText: '选择漫笺备份文件夹');
    if (path == null) return;
    final info = await widget.backup.inspect(path);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复这份资料库？'),
        content: Text(
          '备份时间：${info['createdAt']}\n下次启动将使用此备份。恢复前的完整资料会保留，可用于回退；凭据不变。仅支持同一 Mac 的资料目录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('准备恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.backup.prepareRestore(path);
    if (mounted) {
      setState(() {
        _pending = true;
        _status = '恢复已准备好。请退出漫笺，再重新打开。退出前的新改动会留在恢复前副本中。';
      });
    }
  });
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: const Text('备份与恢复'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '包含书库、笔记、阅读进度、设置，以及应用内保存的漫画。外部原文件和 Keychain 登录凭据不包含在备份中。',
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                children: [
                  FilledButton(
                    onPressed: _busy || _pending ? null : _backup,
                    child: const Text('创建备份'),
                  ),
                  OutlinedButton(
                    onPressed: _busy || _pending ? null : _restore,
                    child: const Text('从备份恢复'),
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
                              _status = '已取消待恢复任务';
                            });
                          }
                        }),
                  child: const Text('取消待恢复任务'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
