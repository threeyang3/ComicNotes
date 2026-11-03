import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bangumi_account.dart';

Future<void> showBangumiAccountDialog(
  BuildContext context,
  BangumiAccount account,
) => showDialog<void>(
  context: context,
  builder: (_) => _BangumiAccountDialog(account: account),
);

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
        title: const Text('Bangumi 账号'),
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
              const Text('连接后可在匹配的作品里查看个人收藏标签、已读卷数和话数。'),
              if (enteringToken) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _openTokenPage,
                  icon: const Icon(CupertinoIcons.arrow_up_right, size: 14),
                  label: const Text('前往 Bangumi 登录并创建令牌'),
                ),
                if (_showTokenPage)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: SelectableText(
                      'https://next.bgm.tv/demo/access-token',
                    ),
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
                  decoration: const InputDecoration(
                    labelText: '个人访问令牌',
                    hintText: '粘贴 Bangumi 访问令牌',
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '令牌保存在这台 Mac 的钥匙串中。',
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
                        child: const Text('重试连接'),
                      ),
                    if (account.hasSavedCredentials)
                      TextButton(
                        onPressed: account.busy
                            ? null
                            : () => _perform(account.signOut),
                        child: const Text('断开连接'),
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
          if (enteringToken)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _token,
              builder: (context, value, _) => FilledButton(
                onPressed: account.busy || value.text.trim().isEmpty
                    ? null
                    : _connect,
                child: const Text('连接'),
              ),
            )
          else
            FilledButton(
              onPressed: account.busy
                  ? null
                  : () => setState(() => _replacing = true),
              child: const Text('更换令牌'),
            ),
        ],
      );
    },
  );
}
