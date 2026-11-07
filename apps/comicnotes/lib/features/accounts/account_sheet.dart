import 'dart:async';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'account_model.dart';
import 'cloud_account_form.dart';
import 'cloud_accounts.dart';

enum _AccountProvider {
  baidu('baidu', '百度网盘'),
  nutstore('nutstore', '坚果云'),
  oneDrive('onedrive', 'OneDrive'),
  webDav('webdav', 'WebDAV'),
  quark('quark', '夸克网盘（实验性）'),
  p115('115', '115网盘');

  const _AccountProvider(this.id, this.label);
  final String id, label;
  CloudSourceKind? get cloudKind => CloudSourceKind.of(id);
  bool available(CloudAccounts? cloud) {
    final kind = cloudKind;
    return kind == null || (kind.available && cloud != null);
  }
}

const _p115Status = '接入准备中';
const _p115Notice = '115 登录、目录浏览和在线阅读尚未接通。完成开放平台应用审核后，可继续配置接入。';
const _p115Steps = [
  '在115开放平台申请开发者资格。',
  '创建用于漫画浏览和阅读的应用，提交审核。',
  '取得审核通过的 App ID，并确认文件浏览和读取所需权限。',
];
const _p115Platform = 'https://open.115.com/';
const _p115Docs = 'https://open.115.com/developer-doc';

class AccountSheet extends StatefulWidget {
  const AccountSheet({super.key, required this.model, this.cloud});
  final AccountModel model;
  final CloudAccounts? cloud;
  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  Timer? _ticker;
  String? _copiedCode;
  String _feedback = '';
  _AccountProvider _provider = _AccountProvider.baidu;

  Future<void> _copySetupLink(String url) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) setState(() => _feedback = '已复制链接');
    } catch (_) {
      if (mounted) setState(() => _feedback = '复制失败，请选中链接手动复制。');
    }
  }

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
    widget.cloud?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.model, widget.cloud]),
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
              DropdownButtonFormField<_AccountProvider>(
                initialValue: _provider,
                decoration: const InputDecoration(labelText: '网盘'),
                items: [
                  for (final provider in _AccountProvider.values.where(
                    (p) => p.available(widget.cloud),
                  ))
                    DropdownMenuItem(
                      value: provider,
                      child: Text(provider.label),
                    ),
                ],
                onChanged: widget.cloud?.busy == true
                    ? null
                    : (provider) {
                        if (provider == null || provider == _provider) return;
                        if (m.authorizing) m.cancel();
                        widget.cloud?.clearStatus();
                        setState(() {
                          _provider = provider;
                          _feedback = '';
                        });
                      },
              ),
              const SizedBox(height: 16),
              if (_provider.cloudKind case final kind?)
                CloudAccountForm(
                  key: ValueKey(kind),
                  kind: kind,
                  model: widget.cloud!,
                )
              else if (_provider == _AccountProvider.p115) ...[
                Text(
                  _p115Status,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                const Text(_p115Notice),
                const SizedBox(height: 16),
                Text('接入步骤', style: Theme.of(context).textTheme.titleSmall),
                for (var i = 0; i < _p115Steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('${i + 1}. ${_p115Steps[i]}'),
                  ),
                const SizedBox(height: 16),
                const SelectableText(_p115Platform),
                TextButton(
                  onPressed: () => _copySetupLink(_p115Platform),
                  child: const Text('复制开放平台地址'),
                ),
                const SelectableText(_p115Docs),
                const Text('开放文档可能需要登录后查看。'),
                TextButton(
                  onPressed: () => _copySetupLink(_p115Docs),
                  child: const Text('复制开放文档地址'),
                ),
                if (_feedback.isNotEmpty) Text(_feedback),
              ] else ...[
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
                if (m.rows.isNotEmpty) const SizedBox(height: 12),
                for (final row in m.rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: CNPalette.of(context).separator,
                            ),
                          ),
                          child: Row(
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
                                    Text(
                                      row.status,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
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
                if (m.rows.isNotEmpty)
                  Text(
                    '断开会保留漫画、进度和笔记，仅停止此账号的远程访问。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: m.canAuthorize && !m.busy ? m.connect : null,
                      child: Text(m.rows.isEmpty ? '登录百度网盘' : '添加其他账号'),
                    ),
                    if (m.rows.isNotEmpty)
                      TextButton(
                        onPressed: m.busy ? null : m.refreshProfiles,
                        child: const Text('刷新账号资料'),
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

Future<void> showAccountPanel(
  BuildContext context,
  AccountModel model, {
  CloudAccounts? cloud,
}) async {
  if (!CNNativeForms.available) {
    await showDialog<void>(
      context: context,
      builder: (_) => AccountSheet(model: model, cloud: cloud),
    );
    return;
  }
  String feedback = '';
  var provider = _AccountProvider.baidu;
  CloudAccountDraft? draft;
  late CNNativePanel panel;
  List<Map<String, Object?>> content() {
    Map<String, Object?> button(
      String id,
      String label, {
      bool enabled = true,
    }) => {'type': 'button', 'id': id, 'label': label, 'enabled': enabled};
    Map<String, Object?> buttonRow(List<Map<String, Object?>> buttons) => {
      'type': 'buttonRow',
      'buttons': buttons,
    };
    final selector = <String, Object?>{
      'type': 'choice',
      'id': 'provider',
      'label': '网盘',
      'value': provider.id,
      'enabled': cloud?.busy != true,
      'options': [
        for (final item in _AccountProvider.values.where(
          (p) => p.available(cloud),
        ))
          {'value': item.id, 'label': item.label},
      ],
    };
    if (draft case final form?) {
      return [
        selector,
        ...form.nativeItems(cloud!),
        if (feedback.isNotEmpty) {'label': feedback},
      ];
    }
    if (provider == _AccountProvider.p115) {
      return [
        selector,
        {'type': 'heading', 'label': _p115Status},
        {'label': _p115Notice},
        {'type': 'heading', 'label': '接入步骤'},
        for (var i = 0; i < _p115Steps.length; i++)
          {'label': '${i + 1}. ${_p115Steps[i]}'},
        {'label': _p115Platform},
        {'type': 'button', 'id': '115:platform', 'label': '复制开放平台地址'},
        {'label': _p115Docs},
        {'label': '开放文档可能需要登录后查看。'},
        {'type': 'button', 'id': '115:docs', 'label': '复制开放文档地址'},
        if (feedback.isNotEmpty) {'label': feedback},
      ];
    }
    final auth = model.authorization;
    final active = auth != null && auth.deadline.isAfter(DateTime.now());
    return [
      selector,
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
        buttonRow([
          button('browser', '使用网页授权', enabled: active),
          button('copy', '复制授权码', enabled: active),
          if (model.authorizing) button('cancel', '取消授权'),
        ]),
      ],
      for (final row in model.rows) ...[
        {
          'type': 'account',
          'label': row.name,
          'subtitle': '百度账号 ID：${row.accountId ?? '未知'}',
          'status': row.status,
          'avatar': row.avatarUrl?.toString(),
        },
        buttonRow([
          button(
            'connect:${row.id}',
            '重新授权',
            enabled: model.canAuthorize && !model.busy,
          ),
          button('disconnect:${row.id}', '断开此账号', enabled: !model.busy),
        ]),
      ],
      if (model.rows.isNotEmpty) {'label': '断开会保留漫画、进度和笔记，仅停止此账号的远程访问。'},
      buttonRow([
        button(
          'connect',
          model.rows.isEmpty ? '登录百度网盘' : '添加其他账号',
          enabled: model.canAuthorize && !model.busy,
        ),
        if (model.rows.isNotEmpty)
          button('profile', '刷新账号资料', enabled: !model.busy),
        if (model.authorizing && auth == null) button('cancel', '取消授权'),
        if (model.needsRecovery)
          button('retry', model.recoveryLabel, enabled: !model.busy),
      ]),
      if (feedback.isNotEmpty) {'label': feedback},
    ];
  }

  void refresh() {
    unawaited(panel.update(content()));
  }

  void refreshBaidu() {
    if (provider == _AccountProvider.baidu) refresh();
  }

  void refreshCloud() {
    if (draft != null) refresh();
  }

  panel = CNNativePanel(
    title: '来源账号',
    items: content(),
    onAction: (id, value) async {
      try {
        if (id == 'provider') {
          if (cloud?.busy == true) return;
          final selected = _AccountProvider.values.firstWhere(
            (p) => p.id == value,
          );
          if (selected == provider || !selected.available(cloud)) return;
          if (model.authorizing) model.cancel();
          provider = selected;
          final kind = selected.cloudKind;
          draft = kind == null ? null : CloudAccountDraft(kind);
          cloud?.clearStatus();
          feedback = '';
          refresh();
          return;
        }
        if (draft case final form?) {
          if (id == 'cloud:submit' && value is Map) {
            feedback = '';
            await form.submit(cloud!, value);
          } else if (id == 'cloud:cancel') {
            form.dismiss();
            if (cloud!.authorizing) {
              cloud.cancel();
            } else {
              cloud.clearStatus();
            }
          } else if (id == 'cloud:quarkCookie') {
            form.toggleQuarkCookie();
          } else if (id == 'cloud:browser') {
            await cloud!.openBrowser();
          } else if (id == 'cloud:copy' && cloud!.challenge != null) {
            await Clipboard.setData(
              ClipboardData(text: cloud.challenge!.userCode),
            );
            feedback = '已复制授权码';
          } else if (id == 'cloud:new') {
            cloud!.clearStatus();
            form.edit(null);
          } else if (id.startsWith('cloud:edit:')) {
            cloud!.clearStatus();
            form.edit(
              cloud
                  .rows(form.kind)
                  .firstWhere(
                    (row) => row.id.value == id.substring('cloud:edit:'.length),
                  ),
            );
          } else if (id.startsWith('cloud:keychain:') ||
              id.startsWith('cloud:disconnect:')) {
            final row = cloud!
                .rows(form.kind)
                .firstWhere((row) => row.id.value == id.split(':').last);
            if (id.startsWith('cloud:keychain:')) {
              await cloud.allowKeychainAccess(row);
            } else {
              await cloud.disconnect(row.id);
            }
          }
          refresh();
          return;
        }
        if (provider == _AccountProvider.p115) {
          if (id == '115:platform' || id == '115:docs') {
            await Clipboard.setData(
              ClipboardData(
                text: id == '115:platform' ? _p115Platform : _p115Docs,
              ),
            );
            feedback = '已复制链接';
          }
          refresh();
          return;
        }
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
  model.addListener(refreshBaidu);
  cloud?.addListener(refreshCloud);
  unawaited(model.refreshProfiles());
  final timer = Timer.periodic(const Duration(seconds: 5), (_) {
    if (provider == _AccountProvider.baidu && model.authorization != null ||
        draft != null && cloud?.challenge != null) {
      refresh();
    }
  });
  try {
    await panel.show();
  } finally {
    timer.cancel();
    model.removeListener(refreshBaidu);
    cloud?.removeListener(refreshCloud);
    model.cancel();
    cloud?.cancel();
  }
}
