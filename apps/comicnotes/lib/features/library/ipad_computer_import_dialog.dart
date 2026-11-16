import 'dart:async';
import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'ipad_computer_import.dart';

Future<void> showIPadComputerImport(
  BuildContext context, {
  required Future<void> Function(List<String> paths) onReview,
}) async {
  final IPadComputerImportSession session;
  try {
    session = await IPadComputerImportSession.start();
  } on SocketException {
    if (context.mounted) {
      await _showError(context, '请让 iPad 和电脑连接同一 Wi-Fi 或有线网络，再开启接收。');
    }
    return;
  } on FileSystemException {
    if (context.mounted) {
      await _showError(context, '无法准备接收目录。请检查 iPad 的可用空间。');
    }
    return;
  }
  try {
    if (!context.mounted) return;
    final review = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ComputerImportDialog(session),
    );
    await session.stopReceiving();
    if (review == true && context.mounted) await onReview(session.paths);
  } finally {
    await session.close();
  }
}

Future<void> _showError(BuildContext context, String message) =>
    showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('无法从电脑接收'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('好'),
          ),
        ],
      ),
    );

class _ComputerImportDialog extends StatefulWidget {
  const _ComputerImportDialog(this.session);
  final IPadComputerImportSession session;

  @override
  State<_ComputerImportDialog> createState() => _ComputerImportDialogState();
}

class _ComputerImportDialogState extends State<_ComputerImportDialog> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onPause: _stopReceiving,
      onDetach: _stopReceiving,
    );
  }

  void _stopReceiving() => unawaited(widget.session.stopReceiving());

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final paths = session.paths;
      return CNDialog(
        title: const Text('从电脑接收漫画'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (session.accepting) ...[
                const Text('让电脑和 iPad 连接同一网络，在电脑浏览器打开这个网址。接收时让漫笺保持在前台。'),
                Row(
                  children: [
                    Expanded(child: SelectableText(session.url.toString())),
                    IconButton(
                      tooltip: '复制接收网址',
                      icon: const Icon(CupertinoIcons.doc_on_doc),
                      onPressed: () => Clipboard.setData(
                        ClipboardData(text: session.url.toString()),
                      ),
                    ),
                  ],
                ),
              ] else
                Text(
                  paths.isEmpty ? '接收已停止。可以关闭并重新开启接收。' : '接收已停止，可以继续导入这批文件。',
                ),
              if (session.receiving) const LinearProgressIndicator(),
              Text(
                session.receiving
                    ? '正在接收文件…'
                    : paths.isNotEmpty
                    ? '已接收 ${paths.length} 个文件'
                    : session.accepting
                    ? '等待电脑发送'
                    : '',
                semanticsLabel: session.receiving ? '正在接收文件' : null,
              ),
              for (final path in paths)
                Text(
                  p.basename(path),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: paths.isEmpty || session.receiving
                ? null
                : () => Navigator.pop(context, true),
            child: const Text('检查并导入'),
          ),
        ],
      );
    },
  );
}
