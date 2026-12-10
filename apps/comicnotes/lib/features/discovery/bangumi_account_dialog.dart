import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bangumi_account.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

const _bangumiTokenUrl = 'https://next.bgm.tv/demo/access-token';

Future<void> showBangumiAccountDialog(
  BuildContext context,
  BangumiAccount account, {
  bool parentSettings = false,
}) {
  if (parentSettings && CNNativeForms.available) {
    return _showNativeAccount(account);
  }
  return showDialog<void>(
    context: context,
    builder: (_) => _BangumiAccountDialog(account: account),
  );
}

Future<void> _showNativeAccount(BangumiAccount account) async {
  var replacing = false;
  String? feedback;
  late CNNativePanel panel;
  List<Map<String, Object?>> items() {
    final profile = account.profile;
    final entering = profile == null || replacing;
    final error = feedback ?? account.restoreError;
    return [
      if (profile != null)
        {
          'type': 'heading',
          'label':
              '${profile.nickname.isEmpty ? profile.username : profile.nickname} · @${profile.username}',
        },
      {'label': tr('连接后可在匹配的作品里查看收藏标签和阅读进度。')},
      if (entering) ...[
        {
          'type': 'button',
          'id': 'tokenPage',
          'label': tr('前往 Bangumi 创建令牌'),
          'symbol': 'arrow.up.right',
        },
        {
          'type': 'secureField',
          'id': 'token',
          'label': tr('个人访问令牌'),
          'placeholder': tr('粘贴 Bangumi 访问令牌'),
          'enabled': !account.busy,
        },
        {
          'type': 'button',
          'id': 'connect',
          'label': tr('连接'),
          'enabled': !account.busy,
          'submitFields': true,
        },
        {'label': tr('令牌保存在这台 Mac 的钥匙串中。')},
      ] else
        {
          'type': 'button',
          'id': 'replace',
          'label': tr('更换令牌'),
          'enabled': !account.busy,
        },
      if (account.hasSavedCredentials)
        {
          'type': 'button',
          'id': 'disconnect',
          'label': tr('断开连接'),
          'enabled': !account.busy,
        },
      if (profile == null && account.restoreError != null)
        {
          'type': 'button',
          'id': 'retry',
          'label': tr('重试连接'),
          'enabled': !account.busy,
        },
      if (account.busy) {'label': tr('正在连接…')},
      if (error != null) {'label': error},
    ];
  }

  void refresh() => unawaited(panel.update(items()));
  panel = CNNativePanel(
    title: tr('Bangumi 账号'),
    parentSettings: true,
    items: items(),
    onAction: (id, value) async {
      if (account.busy) return;
      feedback = null;
      try {
        switch (id) {
          case 'tokenPage':
            final opened = await const MethodChannel(
              'comicnotes/platform',
            ).invokeMethod<bool>('openBangumiTokenPage');
            if (opened != true) feedback = _bangumiTokenUrl;
          case 'replace':
            replacing = true;
          case 'connect':
            final token = value is Map
                ? (value['token'] as String?)?.trim()
                : null;
            if (token == null || token.isEmpty) {
              feedback = tr('请粘贴 Bangumi 访问令牌。');
            } else {
              await account.signIn(token);
              replacing = false;
            }
          case 'disconnect':
            await account.signOut();
            replacing = false;
          case 'retry':
            await account.restore();
        }
      } on BangumiAccountException catch (error) {
        feedback = error.message;
      } on PlatformException {
        feedback = _bangumiTokenUrl;
      } on MissingPluginException {
        feedback = _bangumiTokenUrl;
      }
      await panel.update(items());
    },
  );
  account.addListener(refresh);
  try {
    await panel.show();
  } finally {
    account.removeListener(refresh);
  }
}

class _BangumiAccountDialog extends StatefulWidget {
  const _BangumiAccountDialog({required this.account});

  final BangumiAccount account;

  @override
  State<_BangumiAccountDialog> createState() => _BangumiAccountDialogState();
}

class _BangumiAccountDialogState extends State<_BangumiAccountDialog> {
  final _token = TextEditingController();
  String? _error;
  bool _replacing = false;
  bool _showTokenPage = false;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _openTokenPage() async {
    try {
      final opened = await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<bool>('openBangumiTokenPage');
      if (opened == true) return;
    } on PlatformException {
      // The address is still available for manual navigation.
    } on MissingPluginException {
      // The compatibility interface has no native URL opener.
    }
    if (mounted) setState(() => _showTokenPage = true);
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (widget.account.busy) return;
    setState(() => _error = null);
    try {
      await action();
      if (mounted) {
        _token.clear();
        setState(() => _replacing = false);
      }
    } on BangumiAccountException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  void _connect() {
    final token = _token.text.trim();
    if (token.isEmpty) return;
    _perform(() => widget.account.signIn(token));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.account,
    builder: (context, _) {
      final account = widget.account;
      final profile = account.profile;
      final enteringToken = profile == null || _replacing;
      final palette = CNPalette.of(context);
      final error = _error ?? account.restoreError;
      return CNDialog(
        title: Text(tr('Bangumi 账号')),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (profile != null) ...[
                Text(
                  profile.nickname.isEmpty
                      ? profile.username
                      : profile.nickname,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  '@${profile.username}',
                  style: TextStyle(color: palette.textSecondary),
                ),
                const SizedBox(height: 12),
              ],
              Text(tr('连接后可在匹配的作品里查看个人收藏标签、已读卷数和话数。')),
              if (enteringToken) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _openTokenPage,
                  icon: const Icon(CupertinoIcons.arrow_up_right, size: 14),
                  label: Text(tr('前往 Bangumi 登录并创建令牌')),
                ),
                if (_showTokenPage)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: SelectableText(_bangumiTokenUrl),
                  ),
                TextField(
                  controller: _token,
                  key: const ValueKey('bangumi-access-token'),
                  enabled: !account.busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _connect(),
                  decoration: InputDecoration(
                    labelText: tr('个人访问令牌'),
                    hintText: tr('粘贴 Bangumi 访问令牌'),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tr('令牌保存在这台 Mac 的钥匙串中。'),
                  style: TextStyle(color: palette.textSecondary, fontSize: 12),
                ),
              ],
              if (account.busy) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(minHeight: 2),
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (account.hasSavedCredentials ||
                  account.restoreError != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    if (profile == null && account.restoreError != null)
                      TextButton(
                        onPressed: account.busy
                            ? null
                            : () => _perform(account.restore),
                        child: Text(tr('重试连接')),
                      ),
                    if (account.hasSavedCredentials)
                      TextButton(
                        onPressed: account.busy
                            ? null
                            : () => _perform(account.signOut),
                        child: Text(tr('断开连接')),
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
            child: Text(tr('关闭')),
          ),
          if (enteringToken)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _token,
              builder: (context, value, _) => FilledButton(
                onPressed: account.busy || value.text.trim().isEmpty
                    ? null
                    : _connect,
                child: Text(tr('连接')),
              ),
            )
          else
            FilledButton(
              onPressed: account.busy
                  ? null
                  : () => setState(() => _replacing = true),
              child: Text(tr('更换令牌')),
            ),
        ],
      );
    },
  );
}
