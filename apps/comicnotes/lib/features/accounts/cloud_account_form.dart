import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cloud_accounts.dart';

const _builtInClientId = String.fromEnvironment(
  'COMICNOTES_ONEDRIVE_CLIENT_ID',
);
final _quarkPin = RegExp(r'^[0-9]{6}$');

class CloudAccountDraft {
  CloudAccountDraft(this.kind);
  final CloudSourceKind kind;
  SourceId? reconnect;
  String name = '';
  String address = '';
  String username = '';
  String clientId = _builtInClientId;
  bool _editing = false;
  bool _updatingLocalQuark = false;
  String? _inputError;
  bool useQuarkCookie = false;

  bool get microsoft => kind == CloudSourceKind.oneDrive;
  bool get custom => kind == CloudSourceKind.webDav;
  bool get quark => kind == CloudSourceKind.quark;
  bool get webDav => !microsoft && !quark;
  bool get _showsQuarkPin =>
      quark && (reconnect == null || _updatingLocalQuark);
  String get _quarkPinLabel =>
      _updatingLocalQuark ? '6 位数字连接密码' : '6 位数字连接密码（选填）';

  void toggleQuarkCookie() {
    if (!quark) return;
    useQuarkCookie = !useQuarkCookie;
    _inputError = null;
  }

  String get title => _updatingLocalQuark
      ? '更新夸克会话'
      : reconnect != null
      ? '重新连接 ${kind.label}'
      : '连接 ${kind.label}';
  String get submitLabel => !quark
      ? title
      : useQuarkCookie
      ? '确认账号一致并连接'
      : _updatingLocalQuark
      ? '同意并登录同一夸克账号'
      : '同意并打开夸克登录页';
  String get userLabel => custom ? '用户名' : '坚果云邮箱';
  String get passwordLabel => custom ? '密码' : '应用密码';
  String get _quarkBindingHelp => _updatingLocalQuark
      ? '请确认登录同一个夸克账号，并输入这条来源的连接密码。旧来源尚未设置密码时，可在原设备设置。漫笺会核对夸克返回的昵称。'
      : reconnect != null
      ? '只有核验为原账号才能恢复连接。'
      : '如果夸克未返回稳定账号标识，可用同一夸克昵称和连接密码恢复已有来源，包括从坚果云同步的来源。未设置连接密码时，重新登录会添加新来源。';
  String get help => switch (kind) {
    CloudSourceKind.nutstore => '在坚果云网页「账户信息 → 安全选项 → 第三方应用管理」生成应用密码。使用注册邮箱登录。',
    CloudSourceKind.webDav => '填写服务提供的 HTTPS 目录地址。漫笺只读取此目录及其子目录。',
    CloudSourceKind.quark =>
      useQuarkCookie
          ? '从夸克网页的请求标头复制 Cookie，只粘贴到此处。请确认 Cookie 来自你要连接的账号。核验通过后，登录信息保存在本机钥匙串。$_quarkBindingHelp'
          : '在漫笺内登录夸克。漫笺会核验登录会话，只读访问网盘，登录信息保存在本机钥匙串。$_quarkBindingHelp',
    CloudSourceKind.oneDrive =>
      _builtInClientId.isEmpty
          ? '使用在 Microsoft Entra 注册的应用 Client ID。应用需支持个人 Microsoft 账号，并启用公共客户端流；授权只读取 OneDrive 文件。'
          : '在 Microsoft 页面确认授权后，可浏览和读取 OneDrive 文件。',
  };

  void edit(SourceAccount? row) {
    _editing = true;
    _updatingLocalQuark = row != null && isLocalQuarkSource(row);
    _inputError = null;
    reconnect = row?.id;
    name = row?.displayName ?? '';
    address = custom ? row?.authProfileId ?? '' : '';
    username = webDav ? row?.accountId ?? '' : '';
    useQuarkCookie = false;
    clientId = microsoft ? row?.authProfileId ?? _builtInClientId : '';
  }

  void dismiss() {
    edit(null);
    _editing = false;
  }

  bool _showingForm(CloudAccounts model, List<SourceAccount> rows) =>
      _editing || rows.isEmpty || model.authorizing;

  Future<void> submit(
    CloudAccounts accounts,
    Map<Object?, Object?> fields,
  ) async {
    if (accounts.busy) return;
    _editing = true;
    _inputError = null;
    final enteredPin = _showsQuarkPin
        ? (fields['pin'] as String?)?.trim()
        : null;
    final pin = enteredPin == null || enteredPin.isEmpty ? null : enteredPin;
    if ((_updatingLocalQuark && pin == null) ||
        (pin != null && !_quarkPin.hasMatch(pin))) {
      _inputError = '请输入 6 位数字连接密码。';
      return;
    }
    name = fields['name'] as String? ?? name;
    address = fields['address'] as String? ?? address;
    username = fields['username'] as String? ?? username;
    clientId = fields['clientId'] as String? ?? clientId;
    final connected = switch (kind) {
      CloudSourceKind.oneDrive => await accounts.connectOneDrive(
        clientId: clientId,
        name: name,
        reconnect: reconnect,
      ),
      CloudSourceKind.quark => await accounts.connectQuark(
        cookie: useQuarkCookie ? fields['password'] as String? ?? '' : null,
        reconnect: reconnect,
        pin: pin,
        confirmLocalAccount: pin != null,
      ),
      _ => await accounts.connectWebDav(
        kind: kind,
        address: address,
        username: username,
        password: fields['password'] as String? ?? '',
        name: name,
        reconnect: reconnect,
      ),
    };
    if (connected) dismiss();
  }

  String subtitle(SourceAccount row) => custom
      ? '${row.accountId} · ${row.authProfileId}'
      : microsoft
      ? 'Microsoft 账号'
      : isLocalQuarkSource(row)
      ? '夸克网盘 · 昵称匹配'
      : quark
      ? '夸克网盘'
      : row.accountId;

  bool canDisconnect(SourceAccount row) =>
      row.lifecycle != SourceLifecycle.disconnected;
  String reconnectLabel(SourceAccount row) =>
      quark && row.lifecycle == SourceLifecycle.disconnected
      ? '在此设备授权'
      : isLocalQuarkSource(row)
      ? '更新会话'
      : '重新连接';

  List<Map<String, Object?>> nativeItems(CloudAccounts model) {
    final rows = model.rows(kind).toList();
    final status = _inputError ?? model.status;
    final challenge = model.challenge;
    final active = challenge?.expiresAt.isAfter(DateTime.now()) ?? false;
    Map<String, Object?> button(
      String id,
      String label, {
      bool enabled = true,
      bool submitFields = false,
    }) => {
      'id': 'cloud:$id',
      'label': label,
      'enabled': enabled,
      if (submitFields) 'submitFields': true,
    };
    Map<String, Object?> actions(List<Map<String, Object?>> buttons) => {
      'type': 'buttonRow',
      'buttons': buttons,
    };
    Map<String, Object?> field(
      String id,
      String label,
      String value, {
      String? placeholder,
      bool enabled = true,
      bool secure = false,
    }) => {
      'type': secure ? 'secureField' : 'field',
      'id': id,
      'label': label,
      'value': value,
      'placeholder': placeholder,
      'enabled': enabled,
      'draftKey':
          '${kind.id}:${reconnect?.value ?? 'new'}'
          '${quark && useQuarkCookie ? ':cookie' : ''}',
    };
    if (!_showingForm(model, rows)) {
      return [
        if (status != null) {'label': status},
        for (final row in rows) ...[
          {
            'type': 'account',
            'symbol': microsoft
                ? 'cloud'
                : 'externaldrive.connected.to.line.below',
            'label': row.displayName,
            'subtitle': subtitle(row),
            'status': model.rowStatus(row),
          },
          actions([
            button(
              'edit:${row.id.value}',
              reconnectLabel(row),
              enabled: !model.busy,
            ),
            if (model.needsKeychainAccess(row))
              button(
                'keychain:${row.id.value}',
                '允许读取本机登录信息',
                enabled: !model.busy,
              ),
            if (canDisconnect(row))
              button(
                'disconnect:${row.id.value}',
                '断开此连接',
                enabled: !model.busy,
              ),
          ]),
        ],
        {'type': 'button', ...button('new', '添加账号', enabled: !model.busy)},
      ];
    }
    return [
      {'type': 'heading', 'label': title},
      if (status != null) {'label': status},
      if (challenge != null) ...[
        {'type': 'heading', 'label': '授权码：${challenge.userCode}'},
        {'label': active ? '先复制授权码，再打开 Microsoft 登录页。' : '授权码已过期，请重新连接。'},
        {'label': challenge.verificationUri.toString()},
        actions([
          button('copy', '复制授权码', enabled: active),
          button('browser', '打开 Microsoft 登录页', enabled: active),
        ]),
      ] else if (!model.busy) ...[
        {'label': help},
        if (kind == CloudSourceKind.nutstore)
          {'label': WebDavStorageSource.nutstoreEndpoint.toString()},
        if (!quark) field('name', '连接名称', name, placeholder: kind.label),
        if (custom)
          field(
            'address',
            '服务器地址',
            address,
            placeholder: 'https://example.com/dav/',
            enabled: reconnect == null,
          ),
        if (microsoft &&
            (_builtInClientId.isEmpty || clientId != _builtInClientId))
          field(
            'clientId',
            '应用 Client ID',
            clientId,
            enabled: reconnect == null,
          ),
        if (webDav) ...[
          field('username', userLabel, username, enabled: reconnect == null),
          field('password', passwordLabel, '', secure: true),
        ],
        if (quark && useQuarkCookie)
          field('password', 'Cookie', '', secure: true),
        if (_showsQuarkPin) field('pin', _quarkPinLabel, '', secure: true),
        actions([
          button('submit', submitLabel, submitFields: true),
          if (quark)
            button('quarkCookie', useQuarkCookie ? '返回网页登录' : '高级：输入 Cookie'),
          if (rows.isNotEmpty) button('cancel', '取消'),
        ]),
      ],
      if (model.authorizing) {'type': 'button', ...button('cancel', '取消连接')},
    ];
  }
}

class CloudAccountForm extends StatefulWidget {
  const CloudAccountForm({super.key, required this.kind, required this.model});
  final CloudSourceKind kind;
  final CloudAccounts model;

  @override
  State<CloudAccountForm> createState() => _CloudAccountFormState();
}

class _CloudAccountFormState extends State<CloudAccountForm> {
  late final _draft = CloudAccountDraft(widget.kind);
  final _formKey = GlobalKey<FormState>();
  final _fields = {
    for (final id in [
      'name',
      'address',
      'username',
      'clientId',
      'password',
      'pin',
    ])
      id: TextEditingController(text: id == 'clientId' ? _builtInClientId : ''),
  };
  String? _copiedCode;

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _edit(SourceAccount? row) {
    _draft.edit(row);
    _copiedCode = null;
    widget.model.clearStatus();
    _resetFields();
    setState(() {});
  }

  void _cancel() {
    final model = widget.model;
    _draft.dismiss();
    _copiedCode = null;
    if (model.authorizing) {
      model.cancel();
    } else {
      model.clearStatus();
    }
    _resetFields();
    setState(() {});
  }

  void _resetFields() {
    _fields['name']!.text = _draft.name;
    _fields['address']!.text = _draft.address;
    _fields['username']!.text = _draft.username;
    _fields['clientId']!.text = _draft.clientId;
    _clearSecrets();
  }

  void _clearSecrets() {
    _fields['password']!.clear();
    _fields['pin']!.clear();
  }

  Future<void> _submit() async {
    if (_formKey.currentState?.validate() != true) return;
    final fields = _fields.map((key, value) => MapEntry(key, value.text));
    _clearSecrets();
    await _draft.submit(widget.model, fields);
    if (mounted) setState(() {});
  }

  Widget _field(
    String id,
    String label, {
    String? hint,
    bool required = true,
    bool readOnly = false,
    bool secret = false,
    TextInputType? keyboardType,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: _fields[id],
      decoration: InputDecoration(labelText: label, hintText: hint),
      enabled: !widget.model.busy,
      readOnly: readOnly,
      obscureText: secret,
      keyboardType: keyboardType,
      autocorrect: !secret,
      enableSuggestions: !secret,
      validator: required
          ? (value) => value == null || (secret ? value : value.trim()).isEmpty
                ? '请填写${label.startsWith('应用') ? ' ' : ''}$label'
                : null
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final rows = model.rows(widget.kind).toList();
    final status = _draft._inputError ?? model.status;
    final showingForm = _draft._showingForm(model, rows);
    final challenge = model.challenge;
    final active = challenge?.expiresAt.isAfter(DateTime.now()) ?? false;
    final theme = Theme.of(context);
    final palette = CNPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showingForm) ...[
          Text(_draft.title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
        ],
        if (status != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(liveRegion: true, child: Text(status)),
          ),
        if (!showingForm) ...[
          for (final row in rows) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(CupertinoIcons.cloud, color: palette.accent, size: 21),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(row.displayName, style: theme.textTheme.titleSmall),
                      Text(
                        _draft.subtitle(row),
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        model.rowStatus(row),
                        style: theme.textTheme.bodySmall,
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: model.busy ? null : () => _edit(row),
                            child: Text(_draft.reconnectLabel(row)),
                          ),
                          if (model.needsKeychainAccess(row))
                            TextButton(
                              onPressed: model.busy
                                  ? null
                                  : () => model.allowKeychainAccess(row),
                              child: const Text('允许读取本机登录信息'),
                            ),
                          if (_draft.canDisconnect(row))
                            TextButton(
                              onPressed: model.busy
                                  ? null
                                  : () => model.disconnect(row.id),
                              child: const Text('断开此连接'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: model.busy ? null : () => _edit(null),
              child: const Text('添加账号'),
            ),
          ),
        ] else ...[
          if (challenge != null)
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      active ? '先复制授权码，再打开 Microsoft 登录页。' : '授权码已过期，请重新连接。',
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      challenge.userCode,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SelectableText(challenge.verificationUri.toString()),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: !active
                              ? null
                              : () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: challenge.userCode),
                                  );
                                  if (mounted) {
                                    setState(
                                      () => _copiedCode = challenge.userCode,
                                    );
                                  }
                                },
                          child: Text(
                            _copiedCode == challenge.userCode
                                ? '已复制授权码'
                                : '复制授权码',
                          ),
                        ),
                        FilledButton(
                          onPressed: active ? model.openBrowser : null,
                          child: const Text('打开 Microsoft 登录页'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else if (model.busy)
            const LinearProgressIndicator()
          else
            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_draft.help, style: theme.textTheme.bodySmall),
                  if (widget.kind == CloudSourceKind.nutstore)
                    SelectableText(
                      WebDavStorageSource.nutstoreEndpoint.toString(),
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: 14),
                  if (!_draft.quark)
                    _field(
                      'name',
                      '连接名称（选填）',
                      hint: widget.kind.label,
                      required: false,
                    ),
                  if (_draft.custom)
                    _field(
                      'address',
                      '服务器地址',
                      hint: 'https://example.com/dav/',
                      readOnly: _draft.reconnect != null,
                    ),
                  if (_draft.microsoft &&
                      (_builtInClientId.isEmpty ||
                          _draft.clientId != _builtInClientId))
                    _field(
                      'clientId',
                      '应用 Client ID',
                      readOnly: _draft.reconnect != null,
                    ),
                  if (_draft.webDav) ...[
                    _field(
                      'username',
                      _draft.userLabel,
                      readOnly: _draft.reconnect != null,
                    ),
                    _field('password', _draft.passwordLabel, secret: true),
                  ],
                  if (_draft.quark && _draft.useQuarkCookie)
                    _field('password', 'Cookie', secret: true),
                  if (_draft._showsQuarkPin)
                    _field(
                      'pin',
                      _draft._quarkPinLabel,
                      required: false,
                      secret: true,
                      keyboardType: TextInputType.number,
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _submit,
                        child: Text(_draft.submitLabel),
                      ),
                      if (_draft.quark)
                        TextButton(
                          onPressed: () => setState(() {
                            _clearSecrets();
                            _draft.toggleQuarkCookie();
                          }),
                          child: Text(
                            _draft.useQuarkCookie ? '返回网页登录' : '高级：输入 Cookie',
                          ),
                        ),
                      if (rows.isNotEmpty)
                        TextButton(onPressed: _cancel, child: const Text('取消')),
                    ],
                  ),
                ],
              ),
            ),
          if (model.authorizing)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _cancel, child: const Text('取消连接')),
            ),
        ],
      ],
    );
  }
}
