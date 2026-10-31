import 'dart:async';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'account_model.dart';

class AccountSheet extends StatefulWidget {
  const AccountSheet({super.key, required this.model});
  final AccountModel model;
  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  Timer? _ticker;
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
      return Dialog(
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
                  const Text('百度网盘', style: TextStyle(fontSize: 20)),
                  const SizedBox(height: 12),
                  Text(m.mode),
                  Text(m.status),
                  if (auth != null) ...[
                    const SizedBox(height: 12),
                    SelectableText(auth.url.toString()),
                    SelectableText('授权码：${auth.code}'),
                    Text(
                      '剩余 ${auth.deadline.difference(DateTime.now()).inSeconds.clamp(0, 86400)} 秒',
                    ),
                    TextButton(
                      onPressed: m.openBrowser,
                      child: const Text('打开授权页面'),
                    ),
                  ],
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
                            onPressed: () => m.disconnect(row.id),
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
                      if (m.busy)
                        TextButton(
                          onPressed: m.cancel,
                          child: const Text('取消授权'),
                        ),
                      TextButton(
                        onPressed: m.busy ? null : m.retry,
                        child: const Text('重试恢复 / 保存'),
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
