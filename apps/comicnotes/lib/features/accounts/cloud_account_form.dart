import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cloud_accounts.dart';
import 'cloud_provider_mark.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

const _builtInClientId = String.fromEnvironment(
  'COMICNOTES_ONEDRIVE_CLIENT_ID',
);
final _quarkPin = RegExp(r'^[0-9]{6}$');

class CloudAccountDraft {
  CloudAccountDraft(this.kind, {this.reconnectSource});
  final CloudSourceKind kind;
  final SourceId? reconnectSource;
  Iterable<SourceAccount> rows(CloudAccounts model) => model
      .rows(kind)
      .where((row) => reconnectSource == null || row.id == reconnectSource);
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
  bool get pan115 => kind == CloudSourceKind.pan115;
  bool get webDav => !microsoft && !quark && !pan115;
  bool canAuthorize(CloudAccounts model) => !pan115 || model.canAuthorize115;
  bool canRetryVerification(CloudAccounts model) =>
      pan115 &&
      _matchesReconnectTarget(model) &&
      model.canRetry115Verification(reconnect);
  bool _matchesReconnectTarget(CloudAccounts model) =>
      reconnectSource == null ||
      (reconnect == reconnectSource && rows(model).isNotEmpty);
  bool get _showsQuarkPin =>
      quark && (reconnect == null || _updatingLocalQuark);
  String get _quarkPinLabel =>
      _updatingLocalQuark ? tr('6 位数字连接密码') : tr('6 位数字连接密码（选填）');

  void toggleQuarkCookie() {
    if (!quark) return;
    useQuarkCookie = !useQuarkCookie;
    _inputError = null;
  }

  String get title => _updatingLocalQuark
      ? tr('更新夸克会话')
      : reconnect != null
      ? trf('重新连接 {kindLabel}', {'kindLabel': kind.label})
      : trf('连接 {kindLabel}', {'kindLabel': kind.label});
  String get submitLabel => pan115
      ? tr('继续到115网盘')
      : !quark
      ? title
      : useQuarkCookie
      ? tr('确认账号一致并连接')
      : _updatingLocalQuark
      ? tr('同意并登录同一夸克账号')
      : tr('同意并打开夸克登录页');
  String get userLabel => custom ? tr('用户名') : tr('坚果云邮箱');
  String get passwordLabel => custom ? tr('密码') : tr('应用密码');
  String get _quarkBindingHelp => _updatingLocalQuark
      ? tr('请确认登录同一个夸克账号，并输入这条来源的连接密码。旧来源尚未设置密码时，可在原设备设置。漫笺会核对夸克返回的昵称。')
      : reconnect != null
      ? tr('只有核验为原账号才能恢复连接。')
      : tr(
          '要跨设备接续，请在各设备选择同一个坚果云同步目录，并登录同一个夸克账号。建议设置连接密码；夸克未返回稳定账号标识时，其他设备需要用原昵称和连接密码认领来源。未设置密码的旧来源需先在原设备设置后同步。',
        );
  String get help => switch (kind) {
    CloudSourceKind.nutstore => tr(
      '在坚果云网页「账户信息 → 安全选项 → 第三方应用管理」生成应用密码。使用注册邮箱登录。',
    ),
    CloudSourceKind.webDav => tr('填写服务提供的 HTTPS 目录地址。漫笺只读取此目录及其子目录。'),
    CloudSourceKind.pan115 => tr(
      '在115官方页面登录并授权 OpenList。OpenList 会接收授权结果。漫笺把登录信息保存在本机，续期和文件访问直接连接115。115 会申请查看、增加、删除及修改云盘文件的权限，漫笺只使用读取能力。'
      ' 同一账号在同一应用中最多保留两份续期凭据。第三次授权可能使最早的一份失效。',
    ),
    CloudSourceKind.quark =>
      useQuarkCookie
          ? trf(
              '从夸克网页的请求标头复制 Cookie，只粘贴到此处。请确认 Cookie 来自你要连接的账号。核验通过后，登录信息保存在本机钥匙串。{_quarkBindingHelp}',
              {'_quarkBindingHelp': _quarkBindingHelp},
            )
          : trf('在漫笺内登录夸克。漫笺会核验登录会话，只读访问网盘，登录信息保存在本机钥匙串。{_quarkBindingHelp}', {
              '_quarkBindingHelp': _quarkBindingHelp,
            }),
    CloudSourceKind.oneDrive =>
      _builtInClientId.isEmpty
          ? tr(
              '使用在 Microsoft Entra 注册的应用 Client ID。应用需支持个人 Microsoft 账号，并启用公共客户端流；授权只读取 OneDrive 文件。',
            )
          : tr('在 Microsoft 页面确认授权后，可浏览和读取 OneDrive 文件。'),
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

  Future<void> retry115Verification(CloudAccounts model) async {
    if (!_matchesReconnectTarget(model)) return;
    if (await model.retry115Verification(reconnect: reconnect)) dismiss();
  }

  bool _showingForm(CloudAccounts model) => _editing || model.authorizing;

  String get emptyHelp => switch (kind) {
    CloudSourceKind.nutstore => tr('使用坚果云邮箱和应用密码连接。'),
    CloudSourceKind.webDav => tr('使用服务器地址和登录信息连接。'),
    CloudSourceKind.quark => tr('登录夸克后浏览网盘文件。'),
    CloudSourceKind.oneDrive => tr('授权 Microsoft 账号后浏览 OneDrive 文件。'),
    CloudSourceKind.pan115 => tr('登录115网盘后，可以选择漫画文件夹或卷册。'),
  };

  Future<void> submit(
    CloudAccounts accounts,
    Map<Object?, Object?> fields,
  ) async {
    if (accounts.busy || !_matchesReconnectTarget(accounts)) return;
    _editing = true;
    _inputError = null;
    final enteredPin = _showsQuarkPin
        ? (fields['pin'] as String?)?.trim()
        : null;
    final pin = enteredPin == null || enteredPin.isEmpty ? null : enteredPin;
    if ((_updatingLocalQuark && pin == null) ||
        (pin != null && !_quarkPin.hasMatch(pin))) {
      _inputError = tr('请输入 6 位数字连接密码。');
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
      CloudSourceKind.pan115 => await accounts.connect115(reconnect: reconnect),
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

  String? subtitle(SourceAccount row) => custom
      ? '${row.accountId} · ${row.authProfileId}'
      : isLocalQuarkSource(row)
      ? tr('按昵称匹配')
      : microsoft || quark
      ? null
      : row.accountId;

  bool canDisconnect(SourceAccount row) =>
      row.lifecycle != SourceLifecycle.disconnected;
  String reconnectLabel(SourceAccount row) =>
      quark && row.lifecycle == SourceLifecycle.disconnected
      ? tr('在此设备授权')
      : isLocalQuarkSource(row)
      ? tr('更新会话')
      : pan115
      ? tr('更新授权')
      : tr('重新连接');

  List<Map<String, Object?>> nativeItems(CloudAccounts model) {
    final rows = this.rows(model).toList();
    final status = _inputError ?? model.status;
    final retryVerification = canRetryVerification(model);
    final challenge = model.challenge;
    final active = challenge?.expiresAt.isAfter(DateTime.now()) ?? false;
    final draftKey =
        '${kind.id}:${reconnect?.value ?? 'new'}'
        '${quark && useQuarkCookie ? ':cookie' : ''}';
    Map<String, Object?> button(
      String id,
      String label, {
      bool enabled = true,
      bool submitFields = false,
      String? symbol,
      bool destructive = false,
    }) => {
      'id': 'cloud:$id',
      'label': label,
      'enabled': enabled,
      if (submitFields) 'submitFields': true,
      'symbol': ?symbol,
      if (destructive) 'destructive': true,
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
      'draftKey': draftKey,
    };
    if (!_showingForm(model)) {
      return [
        if (quark) {'label': tr('登录信息保存在当前设备；书库与进度通过坚果云同步。')},
        if (status != null) {'label': status},
        {'type': 'heading', 'label': rows.isEmpty ? tr('尚未连接') : tr('已保存账号')},
        if (rows.isEmpty) {'label': emptyHelp},
        for (final row in rows)
          {
            'type': 'account',
            'provider': kind.id,
            'label': row.displayName,
            'subtitle': subtitle(row),
            'status': model.rowStatus(row),
            'buttons': [
              button(
                'edit:${row.id.value}',
                reconnectLabel(row),
                enabled: !model.busy && canAuthorize(model),
                symbol: 'arrow.clockwise',
              ),
              if (model.needsKeychainAccess(row))
                button(
                  'keychain:${row.id.value}',
                  model.keychainRecoveryLabel,
                  enabled: !model.busy,
                  symbol: 'key',
                ),
              if (canDisconnect(row))
                button(
                  'disconnect:${row.id.value}',
                  tr('断开连接'),
                  enabled: !model.busy,
                  symbol: 'xmark',
                  destructive: true,
                ),
            ],
          },
        if (reconnectSource == null)
          {
            'type': 'button',
            ...button(
              'new',
              tr('添加账号'),
              enabled: !model.busy && canAuthorize(model),
              symbol: 'plus',
            ),
          },
      ];
    }
    return [
      {'type': 'heading', 'label': title, 'draftKey': draftKey},
      if (status != null) {'label': status},
      if (challenge != null) ...[
        {
          'type': 'heading',
          'label': trf('授权码：{userCode}', {'userCode': challenge.userCode}),
        },
        {
          'label': active
              ? tr('先复制授权码，再打开 Microsoft 登录页。')
              : tr('授权码已过期，请重新连接。'),
        },
        {'label': challenge.verificationUri.toString()},
        actions([
          button('copy', tr('复制授权码'), enabled: active),
          button('browser', tr('打开 Microsoft 登录页'), enabled: active),
        ]),
      ] else if (!model.busy) ...[
        if (!retryVerification) {'label': help},
        if (kind == CloudSourceKind.nutstore)
          {'label': WebDavStorageSource.nutstoreEndpoint.toString()},
        if (!quark && !pan115)
          field('name', tr('连接名称'), name, placeholder: kind.label),
        if (custom)
          field(
            'address',
            tr('服务器地址'),
            address,
            placeholder: 'https://example.com/dav/',
            enabled: reconnect == null,
          ),
        if (microsoft &&
            (_builtInClientId.isEmpty || clientId != _builtInClientId))
          field(
            'clientId',
            tr('应用 Client ID'),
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
          if (retryVerification)
            button('retry115', tr('重试验证'))
          else
            button('submit', submitLabel, submitFields: !pan115),
          if (quark)
            button(
              'quarkCookie',
              useQuarkCookie ? tr('返回网页登录') : tr('高级：输入 Cookie'),
            ),
          button('cancel', tr('取消')),
        ]),
      ],
      if (model.authorizing)
        {'type': 'button', ...button('cancel', tr('取消连接'))},
    ];
  }
}

class CloudAccountForm extends StatefulWidget {
  const CloudAccountForm({
    super.key,
    required this.kind,
    required this.model,
    this.reconnectSource,
    this.phone = false,
  });
  final CloudSourceKind kind;
  final CloudAccounts model;
  final SourceId? reconnectSource;
  final bool phone;

  @override
  State<CloudAccountForm> createState() => _CloudAccountFormState();
}

class CloudAccountCard extends StatelessWidget {
  const CloudAccountCard({
    super.key,
    required this.providerId,
    required this.name,
    this.subtitle,
    required this.status,
    this.avatar,
    required this.actions,
    this.phone = false,
  });

  final String providerId, name, status;
  final String? subtitle;
  final Uri? avatar;
  final List<Widget> actions;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = CNPalette.of(context);
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      color: palette.textSecondary,
    );
    final mark = CloudProviderMark(providerId: providerId, size: 32);
    final identity = Row(
      children: [
        if (avatar case final url?)
          ClipOval(
            child: Image.network(
              url.toString(),
              width: 36,
              height: 36,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => mark,
            ),
          )
        else
          mark,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(name, style: theme.textTheme.titleSmall),
              if (subtitle case final subtitle?)
                SelectableText(subtitle, style: detailStyle),
              Text(status, style: detailStyle),
            ],
          ),
        ),
      ],
    );
    final controls = Wrap(spacing: 4, children: actions);
    return Container(
      decoration: BoxDecoration(
        color: phone
            ? palette.surfaceElevated
            : theme.colorScheme.surfaceContainerLow,
        borderRadius: phone ? BorderRadius.circular(16) : CNRadius.control,
        border: Border.all(color: palette.separator, width: phone ? .5 : 1),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: phone ? 14 : 12,
        vertical: phone ? 12 : 8,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth >= 440 &&
                actions.length <= 2 &&
                MediaQuery.textScalerOf(context).scale(12) <= 16
            ? Row(
                children: [
                  Expanded(child: identity),
                  const SizedBox(width: 8),
                  controls,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [identity, const SizedBox(height: 4), controls],
              ),
      ),
    );
  }
}

class _CloudAccountFormState extends State<CloudAccountForm> {
  late final _draft = CloudAccountDraft(
    widget.kind,
    reconnectSource: widget.reconnectSource,
  );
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

  Widget _phoneSymbol(
    String symbol,
    IconData phoneIcon,
    IconData regularIcon,
  ) => widget.phone
      ? CNSystemSymbol(symbol, fallback: phoneIcon, size: 16)
      : Icon(regularIcon, size: 16);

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

  Future<void> _retry115Verification() async {
    await _draft.retry115Verification(widget.model);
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
                ? trf('请填写{startsWith}{label}', {
                    'startsWith': label.startsWith('应用') ? ' ' : '',
                    'label': label,
                  })
                : null
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final rows = _draft.rows(model).toList();
    final status = _draft._inputError ?? model.status;
    final retryVerification = _draft.canRetryVerification(model);
    final showingForm = _draft._showingForm(model);
    final challenge = model.challenge;
    final active = challenge?.expiresAt.isAfter(DateTime.now()) ?? false;
    final theme = Theme.of(context);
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
          Row(
            children: [
              Text(
                rows.isEmpty ? tr('尚未连接') : tr('已保存账号'),
                style: theme.textTheme.titleSmall,
              ),
              if (_draft.quark) ...[
                const SizedBox(width: 8),
                Text(tr('每台设备独立登录'), style: theme.textTheme.bodySmall),
              ],
            ],
          ),
          const SizedBox(height: 8),
          if (rows.isEmpty)
            Text(_draft.emptyHelp, style: theme.textTheme.bodySmall),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CloudAccountCard(
                providerId: widget.kind.id,
                name: row.displayName,
                subtitle: _draft.subtitle(row),
                status: model.rowStatus(row),
                phone: widget.phone,
                actions: [
                  TextButton.icon(
                    onPressed: model.busy || !_draft.canAuthorize(model)
                        ? null
                        : () => _edit(row),
                    icon: _phoneSymbol(
                      'arrow.clockwise',
                      CupertinoIcons.arrow_clockwise,
                      CupertinoIcons.arrow_clockwise,
                    ),
                    label: Text(_draft.reconnectLabel(row)),
                  ),
                  if (model.needsKeychainAccess(row))
                    TextButton.icon(
                      onPressed: model.busy
                          ? null
                          : () => model.allowKeychainAccess(row),
                      icon: _phoneSymbol(
                        'key',
                        CupertinoIcons.lock,
                        CupertinoIcons.lock,
                      ),
                      label: Text(model.keychainRecoveryLabel),
                    ),
                  if (_draft.canDisconnect(row))
                    TextButton.icon(
                      onPressed: model.busy
                          ? null
                          : () => model.disconnect(row.id),
                      icon: _phoneSymbol(
                        'xmark.circle',
                        CupertinoIcons.xmark_circle,
                        CupertinoIcons.xmark_circle,
                      ),
                      label: Text(tr('断开连接')),
                    ),
                ],
              ),
            ),
          if (widget.reconnectSource == null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: model.busy || !_draft.canAuthorize(model)
                    ? null
                    : () => _edit(null),
                icon: _phoneSymbol(
                  'plus',
                  CupertinoIcons.plus,
                  CupertinoIcons.plus,
                ),
                label: Text(tr('添加账号')),
              ),
            ),
          ],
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
                      active
                          ? tr('先复制授权码，再打开 Microsoft 登录页。')
                          : tr('授权码已过期，请重新连接。'),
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
                                ? tr('已复制授权码')
                                : tr('复制授权码'),
                          ),
                        ),
                        FilledButton(
                          onPressed: active ? model.openBrowser : null,
                          child: Text(tr('打开 Microsoft 登录页')),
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
                  if (!retryVerification)
                    Text(_draft.help, style: theme.textTheme.bodySmall),
                  if (widget.kind == CloudSourceKind.nutstore)
                    SelectableText(
                      WebDavStorageSource.nutstoreEndpoint.toString(),
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: 14),
                  if (!_draft.quark && !_draft.pan115)
                    _field(
                      'name',
                      tr('连接名称（选填）'),
                      hint: widget.kind.label,
                      required: false,
                    ),
                  if (_draft.custom)
                    _field(
                      'address',
                      tr('服务器地址'),
                      hint: 'https://example.com/dav/',
                      readOnly: _draft.reconnect != null,
                    ),
                  if (_draft.microsoft &&
                      (_builtInClientId.isEmpty ||
                          _draft.clientId != _builtInClientId))
                    _field(
                      'clientId',
                      tr('应用 Client ID'),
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
                        onPressed: retryVerification
                            ? _retry115Verification
                            : _submit,
                        child: Text(
                          retryVerification ? tr('重试验证') : _draft.submitLabel,
                        ),
                      ),
                      if (_draft.quark)
                        TextButton(
                          onPressed: () => setState(() {
                            _clearSecrets();
                            _draft.toggleQuarkCookie();
                          }),
                          child: Text(
                            _draft.useQuarkCookie
                                ? tr('返回网页登录')
                                : tr('高级：输入 Cookie'),
                          ),
                        ),
                      TextButton(onPressed: _cancel, child: Text(tr('取消'))),
                    ],
                  ),
                ],
              ),
            ),
          if (model.authorizing)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _cancel, child: Text(tr('取消连接'))),
            ),
        ],
      ],
    );
  }
}
