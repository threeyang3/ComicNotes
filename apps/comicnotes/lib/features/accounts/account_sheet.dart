import 'dart:async';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'account_model.dart';

class AccountSheet extends StatefulWidget {
  const AccountSheet({super.key, required this.model});
  final AccountModel model;
  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  Timer? _ticker;
  String? _copiedCode;
  Future<void> _copyCode(AuthorizationDisplay auth) async {
    try {
      await Clipboard.setData(ClipboardData(text: auth.code));
      if (mounted) setState(() => _copiedCode = auth.code);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('复制失败，请选中授权码手动复制。')));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    widget.model.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.model,
    builder: (context, _) {
      final m = widget.model;
      final auth = m.authorization;
      final remaining =
          auth?.deadline.difference(DateTime.now()).inSeconds ?? 0;
      final expired = remaining <= 0;
      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: 520,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CNToolbar(
                    title: '来源账号',
                    actions: [
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const Row(
                    children: [
                      Icon(Icons.cloud_outlined, size: 28),
                      SizedBox(width: 12),
                      Text(
                        '百度网盘',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(m.status, style: const TextStyle(fontSize: 15)),
                  const SizedBox(height: 6),
                  Text(m.mode, style: Theme.of(context).textTheme.bodySmall),
                  if (!m.canAuthorize)
                    Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(m.configurationHelp),
                    ),
                  if (m.busy && auth == null)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(),
                    ),
                  if (auth != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('在百度授权页面输入以下授权码，完成后返回漫笺。'),
                          const SizedBox(height: 12),
                          SelectableText(
                            '授权码：${auth.code}',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            expired
                                ? '授权码已过期，请重新连接。'
                                : '剩余 ${remaining ~/ 60} 分 ${remaining % 60} 秒 · 正在等待授权',
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              FilledButton(
                                onPressed: expired ? null : m.openBrowser,
                                child: const Text('打开授权页面'),
                              ),
                              TextButton.icon(
                                onPressed: expired
                                    ? null
                                    : () => _copyCode(auth),
                                icon: Icon(
                                  _copiedCode == auth.code
                                      ? Icons.check
                                      : Icons.copy,
                                  size: 16,
                                ),
                                label: Text(
                                  _copiedCode == auth.code ? '已复制授权码' : '复制授权码',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            auth.url.toString(),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  for (final row in m.rows)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(row.name),
                      subtitle: Text(row.status),
                      trailing: Wrap(
                        children: [
                          TextButton(
                            onPressed: m.canAuthorize && !m.busy
                                ? () => m.connect(sourceId: row.id)
                                : null,
                            child: const Text('重新授权'),
                          ),
                          TextButton(
                            onPressed: m.busy
                                ? null
                                : () => m.disconnect(row.id),
                            child: const Text('断开'),
                          ),
                        ],
                      ),
                    ),
                  const Text('本地断开会保留漫画、进度和笔记，停止此账号的远程访问。不会撤销百度端授权。'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        onPressed: m.canAuthorize && !m.busy ? m.connect : null,
                        child: const Text('连接百度账号'),
                      ),
                      if (m.authorizing)
                        TextButton(
                          onPressed: m.cancel,
                          child: const Text('取消授权'),
                        ),
                      if (m.needsRecovery)
                        TextButton(
                          onPressed: m.busy ? null : m.retry,
                          child: Text(m.recoveryLabel),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
