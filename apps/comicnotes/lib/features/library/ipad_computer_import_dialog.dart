import 'dart:async';
import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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
      await _showError(context, tr('请让 iPad 和电脑连接同一 Wi-Fi 或有线网络，再开启接收。'));
    }
    return;
  } on FileSystemException {
    if (context.mounted) {
      await _showError(context, tr('无法准备接收目录。请检查 iPad 的可用空间。'));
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
        title: Text(tr('无法从电脑接收')),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('好')),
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
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onPause: _stopReceiving,
      onDetach: _stopReceiving,
    );
  }

  void _stopReceiving() => unawaited(widget.session.stopReceiving());

  Future<void> _copyAddress() async {
    await Clipboard.setData(ClipboardData(text: widget.session.url.toString()));
    if (mounted) setState(() => _copied = true);
  }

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
      final palette = CNPalette.of(context);
      final textTheme = Theme.of(context).textTheme;
      final secondary = textTheme.bodySmall?.copyWith(
        color: palette.textSecondary,
      );
      final (status, statusIcon) = switch ((
        session.accepting,
        session.receiving,
      )) {
        (_, true) => (tr('正在接收文件…'), CupertinoIcons.arrow_down_circle),
        (false, false) => (tr('接收已停止'), CupertinoIcons.pause_circle),
        (true, false) when paths.isEmpty => (tr('等待电脑发送'), CupertinoIcons.wifi),
        (true, false) => (
          trf('已接收 {count} 个文件', {'count': paths.length}),
          CupertinoIcons.check_mark_circled,
        ),
      };
      return CNDialog(
        title: Text(tr('从电脑接收漫画')),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (session.accepting) ...[
                Text(tr('在电脑浏览器打开接收网址'), style: textTheme.titleSmall),
                const SizedBox(height: CNSpace.xs),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.canvas,
                    border: Border.all(color: palette.separator),
                    borderRadius: CNRadius.control,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: CNSpace.sm),
                    child: Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: CNSpace.xs,
                            ),
                            child: SelectableText(
                              session.url.toString(),
                              style: textTheme.bodyMedium,
                            ),
                          ),
                        ),
                        const SizedBox(width: CNSpace.xs),
                        Tooltip(
                          message: tr('复制接收网址'),
                          child: TextButton(
                            onPressed: _copyAddress,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: CNSpace.xs,
                              ),
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(_copied ? tr('已复制') : tr('复制')),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: CNSpace.xs),
                Text(tr('让电脑和 iPad 连接同一网络，接收时保持漫笺在前台。'), style: secondary),
                const SizedBox(height: CNSpace.md),
                Divider(height: 1, color: palette.separator),
                const SizedBox(height: CNSpace.sm),
              ],
              Semantics(
                liveRegion: true,
                child: Row(
                  children: [
                    Icon(statusIcon, size: 18, color: palette.textSecondary),
                    const SizedBox(width: CNSpace.xs),
                    Expanded(child: Text(status, style: textTheme.titleSmall)),
                  ],
                ),
              ),
              if (session.receiving) ...[
                const SizedBox(height: CNSpace.xs),
                LinearProgressIndicator(
                  semanticsLabel: tr('正在接收文件'),
                  borderRadius: CNRadius.pill,
                ),
              ],
              if (paths.isNotEmpty) ...[
                const SizedBox(height: CNSpace.xs),
                if (!session.accepting || session.receiving)
                  Text(
                    trf('已接收 {count} 个文件', {'count': paths.length}),
                    style: secondary,
                  ),
                for (final path in paths)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: CNSpace.xxs),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.doc,
                          size: 16,
                          color: palette.textSecondary,
                        ),
                        const SizedBox(width: CNSpace.xs),
                        Expanded(
                          child: Text(
                            p.basename(path),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (!session.accepting) ...[
                const SizedBox(height: CNSpace.xs),
                Text(
                  paths.isEmpty
                      ? tr('关闭窗口后，可以重新开启接收。')
                      : tr('可以继续检查并导入已收到的文件。'),
                  style: secondary,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('关闭')),
          ),
          FilledButton(
            onPressed: paths.isEmpty || session.receiving
                ? null
                : () => Navigator.pop(context, true),
            child: Text(tr('检查并导入')),
          ),
        ],
      );
    },
  );
}
