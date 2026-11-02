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
    unawaited(widget.model.refreshProfiles());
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
      return CNDialog(
        title: const Text('来源账号'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.cloud_outlined, size: 28),
                  SizedBox(width: 12),
                  Text(
                    '百度网盘',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(m.status, style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 6),
              if (!m.canAuthorize)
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
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('用手机扫描二维码，在百度页面确认授权。漫笺会自动完成连接。'),
                      const SizedBox(height: 12),
                      if (!expired && m.authorizationQr != null)
                        Center(
                          child: ColoredBox(
                            color: Colors.white,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Image.memory(
                                m.authorizationQr!,
                                width: 200,
                                height: 200,
                                filterQuality: FilterQuality.none,
                                errorBuilder: (_, _, _) => const Text(
                                  '二维码加载失败，请使用网页授权。',
                                  style: TextStyle(color: Colors.black),
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        Text(expired ? '二维码已过期，请重新登录。' : m.qrStatus),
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
                            child: const Text('使用网页授权'),
                          ),
                          TextButton.icon(
                            onPressed: expired ? null : () => _copyCode(auth),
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
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 24,
                            child: row.avatarUrl == null
                                ? const Icon(Icons.person_outline)
                                : ClipOval(
                                    child: Image.network(
                                      row.avatarUrl.toString(),
                                      width: 48,
                                      height: 48,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) =>
                                          const Icon(Icons.person_outline),
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  row.name,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                if (row.accountId != null)
                                  SelectableText(
                                    '百度账号 ID：${row.accountId}',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        row.status,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton(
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
                    ],
                  ),
                ),
              const Text('本地断开会保留漫画、进度和笔记，停止此账号的远程访问。不会撤销百度端授权。'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: m.canAuthorize && !m.busy ? m.connect : null,
                    child: Text(m.rows.isEmpty ? '登录百度网盘' : '添加其他账号'),
                  ),
                  if (m.authorizing)
                    TextButton(onPressed: m.cancel, child: const Text('取消授权')),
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
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      );
    },
  );
}

Future<void> showAccountPanel(BuildContext context, AccountModel model) async {
  if (!CNNativeForms.available) {
    await showDialog<void>(
      context: context,
      builder: (_) => AccountSheet(model: model),
    );
    return;
  }
  String feedback = '';
  late CNNativePanel panel;
  List<Map<String, Object?>> content() {
    final auth = model.authorization;
    final active = auth != null && auth.deadline.isAfter(DateTime.now());
    return [
      {'type': 'heading', 'label': '百度网盘'},
      {'label': model.status},
      if (!model.canAuthorize) {'label': model.mode},
      if (!model.canAuthorize) {'label': model.configurationHelp},
      if (auth != null) ...[
        {'type': 'heading', 'label': '扫码授权'},
        if (active && model.authorizationQr != null)
          {
            'type': 'image',
            'label': '百度官方授权二维码',
            'bytes': model.authorizationQr,
          },
        {
          'label': !active
              ? '二维码已过期，请重新登录。'
              : model.authorizationQr == null
              ? model.qrStatus
              : '用手机扫描二维码，在百度页面确认授权，漫笺会自动连接。',
        },
        {
          'label':
              '剩余 ${auth.deadline.difference(DateTime.now()).inSeconds.clamp(0, 99999)} 秒',
        },
        {'label': '网页备用授权码：${auth.code}'},
        {
          'type': 'button',
          'id': 'browser',
          'label': '使用网页授权',
          'enabled': active,
        },
        {'type': 'button', 'id': 'copy', 'label': '复制授权码', 'enabled': active},
      ],
      for (final row in model.rows) ...[
        {
          'type': 'account',
          'label': row.name,
          'subtitle': '百度账号 ID：${row.accountId ?? '未知'}',
          'status': row.status,
          'avatar': row.avatarUrl?.toString(),
        },
        {
          'type': 'button',
          'id': 'connect:${row.id}',
          'label': '重新授权',
          'enabled': model.canAuthorize && !model.busy,
        },
        {
          'type': 'button',
          'id': 'disconnect:${row.id}',
          'label': '断开此账号',
          'enabled': !model.busy,
        },
      ],
      {'label': '断开会保留漫画、进度和笔记，仅停止此账号的远程访问。'},
      {
        'type': 'button',
        'id': 'connect',
        'label': model.rows.isEmpty ? '登录百度网盘' : '添加其他账号',
        'enabled': model.canAuthorize && !model.busy,
      },
      if (model.rows.isNotEmpty)
        {
          'type': 'button',
          'id': 'profile',
          'label': '刷新账号资料',
          'enabled': !model.busy,
        },
      if (model.authorizing)
        {'type': 'button', 'id': 'cancel', 'label': '取消授权'},
      if (model.needsRecovery)
        {
          'type': 'button',
          'id': 'retry',
          'label': model.recoveryLabel,
          'enabled': !model.busy,
        },
      if (feedback.isNotEmpty) {'label': feedback},
    ];
  }

  void refresh() {
    unawaited(panel.update(content()));
  }

  panel = CNNativePanel(
    title: '来源账号',
    items: content(),
    onAction: (id, _) async {
      try {
        if (id == 'profile') await model.refreshProfiles();
        if (id == 'browser') await model.openBrowser();
        if (id == 'copy' && model.authorization != null) {
          await Clipboard.setData(
            ClipboardData(text: model.authorization!.code),
          );
          feedback = '已复制授权码';
        }
        if (id == 'connect') await model.connect();
        if (id.startsWith('connect:')) {
          await model.connect(sourceId: id.substring(8));
        }
        if (id.startsWith('disconnect:')) {
          await model.disconnect(id.substring(11));
        }
        if (id == 'cancel') model.cancel();
        if (id == 'retry') await model.retry();
      } catch (_) {
        feedback = '操作未完成，请检查连接状态后重试。';
      }
      refresh();
    },
  );
  model.addListener(refresh);
  unawaited(model.refreshProfiles());
  final timer = Timer.periodic(const Duration(seconds: 5), (_) {
    if (model.authorization != null) refresh();
  });
  try {
    await panel.show();
  } finally {
    timer.cancel();
    model.removeListener(refresh);
    model.cancel();
  }
}
