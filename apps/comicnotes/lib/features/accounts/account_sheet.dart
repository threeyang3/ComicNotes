import 'dart:async';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'account_model.dart';
import 'cloud_account_form.dart';
import 'cloud_accounts.dart';
import 'cloud_provider_mark.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum _AccountProvider {
  baidu('baidu', '百度网盘'),
  nutstore('nutstore', '坚果云'),
  oneDrive('onedrive', 'OneDrive'),
  webDav('webdav', 'WebDAV'),
  quark('quark', '夸克网盘'),
  p115('115', '115网盘');

  const _AccountProvider(this.id, this._label);
  final String id, _label;
  String get label => tr(_label);
  CloudSourceKind? get cloudKind => CloudSourceKind.of(id);
  CloudSourceKind? formKind(CloudAccounts? cloud) {
    if (this == p115 &&
        (cloud == null ||
            !cloud.canAuthorize115 &&
                cloud.rows(CloudSourceKind.pan115).isEmpty)) {
      return null;
    }
    return cloudKind;
  }

  bool available(CloudAccounts? cloud) {
    final kind = cloudKind;
    return this == p115 || kind == null || (kind.available && cloud != null);
  }
}

String get _p115Status => tr('接入准备中');
String get _p115Notice => tr('115 网盘尚未接通，需先通过开放平台应用审核。');
List<String> get _p115Steps => [
  tr('申请开发者资格。'),
  tr('创建应用并提交审核。'),
  tr('获取 App ID，确认文件浏览和读取权限。'),
];
const _p115Platform = 'https://open.115.com/';
const _p115Docs = 'https://open.115.com/developer-doc';
String get _baiduQuickNotice => tr(
  '在百度官方页面登录并授权 OpenList。OpenList 接收授权结果并续期，文件直接从百度读取。'
  '百度授权可能包含写入权限；通过此入口连接的账号在漫笺中只用于读取。',
);
String get _missingReconnectSource => tr('找不到这条已保存的来源，无法更新原账号的授权。');

_AccountProvider? _providerForSource(
  AccountModel model,
  CloudAccounts? cloud,
  SourceId? source,
) {
  if (source == null || model.rows.any((row) => row.id == source.value)) {
    return _AccountProvider.baidu;
  }
  if (cloud == null) return null;
  return _AccountProvider.values.where((provider) {
    final kind = provider.formKind(cloud);
    return kind != null &&
        provider.available(cloud) &&
        cloud.rows(kind).any((row) => row.id == source);
  }).firstOrNull;
}

Iterable<AccountRow> _baiduRows(AccountModel model, SourceId? source) =>
    model.rows.where((row) => source == null || row.id == source.value);

class AccountSheet extends StatefulWidget {
  const AccountSheet({
    super.key,
    required this.model,
    this.cloud,
    this.reconnectSource,
    this.phone = false,
  });
  final AccountModel model;
  final CloudAccounts? cloud;
  final SourceId? reconnectSource;
  final bool phone;
  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  Timer? _ticker;
  String? _copiedCode;
  String _feedback = '';
  late _AccountProvider _provider;
  late final bool _targetUnavailable;

  void _select(_AccountProvider provider) {
    if (provider == _provider || widget.cloud?.busy == true) return;
    if (widget.model.authorizing) widget.model.cancel();
    widget.cloud?.clearStatus();
    setState(() {
      _provider = provider;
      _feedback = '';
      _copiedCode = null;
    });
  }

  Future<void> _copySetupLink(String url) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) setState(() => _feedback = tr('已复制链接'));
    } catch (_) {
      if (mounted) setState(() => _feedback = tr('复制失败，请选中链接手动复制。'));
    }
  }

  Future<void> _copyCode(AuthorizationDisplay auth) async {
    try {
      await Clipboard.setData(ClipboardData(text: auth.code));
      if (mounted) setState(() => _copiedCode = auth.code);
    } catch (_) {
      if (mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('复制失败，请选中授权码手动复制。'), kind: CNNoticeKind.warning),
          replaceCurrent: true,
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    final provider = _providerForSource(
      widget.model,
      widget.cloud,
      widget.reconnectSource,
    );
    _provider = provider ?? _AccountProvider.baidu;
    _targetUnavailable = provider == null;
    if (widget.reconnectSource == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(widget.model.refreshProfiles());
      });
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted &&
          (_provider == _AccountProvider.baidu &&
                  widget.model.authorization != null ||
              _provider == _AccountProvider.oneDrive &&
                  widget.cloud?.challenge != null)) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    if (!_targetUnavailable) {
      if (widget.reconnectSource == null ||
          _provider == _AccountProvider.baidu) {
        widget.model.cancel();
      }
      if (widget.reconnectSource == null ||
          _provider != _AccountProvider.baidu) {
        widget.cloud?.cancel();
      }
    }
    super.dispose();
  }

  Widget _buildProvider(BuildContext context) {
    if (_targetUnavailable) return Text(_missingReconnectSource);
    if (_provider.formKind(widget.cloud) case final kind?) {
      return CloudAccountForm(
        kind: kind,
        model: widget.cloud!,
        reconnectSource: widget.reconnectSource,
        phone: widget.phone,
      );
    }
    if (_provider == _AccountProvider.baidu) return _buildBaidu(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_p115Status, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(_p115Notice),
        const SizedBox(height: 16),
        Text(
          _p115Steps.indexed
              .map((step) => '${step.$1 + 1}. ${step.$2}')
              .join('\n'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        const SelectableText(_p115Platform),
        TextButton.icon(
          onPressed: () => _copySetupLink(_p115Platform),
          icon: _phoneSymbol(
            'doc.on.doc',
            CupertinoIcons.doc_on_doc,
            CupertinoIcons.doc_on_doc,
          ),
          label: Text(tr('复制开放平台地址')),
        ),
        SelectableText(_p115Docs),
        TextButton.icon(
          onPressed: () => _copySetupLink(_p115Docs),
          icon: _phoneSymbol(
            'doc.on.doc',
            CupertinoIcons.doc_on_doc,
            CupertinoIcons.doc_on_doc,
          ),
          label: Text(tr('复制开放文档地址')),
        ),
        if (_feedback.isNotEmpty) Text(_feedback),
      ],
    );
  }

  Widget _phoneSymbol(
    String symbol,
    IconData phoneIcon,
    IconData regularIcon,
  ) => widget.phone
      ? CNSystemSymbol(symbol, fallback: phoneIcon, size: 16)
      : Icon(regularIcon, size: 16);

  Widget _buildBaidu(BuildContext context) {
    final m = widget.model;
    final rows = _baiduRows(m, widget.reconnectSource);
    final general = widget.reconnectSource == null;
    final auth = m.authorization;
    final remaining = auth?.deadline.difference(DateTime.now()).inSeconds ?? 0;
    final expired = remaining <= 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(m.status, style: const TextStyle(fontSize: 15)),
        const SizedBox(height: 6),
        if (!m.canAuthorize)
          Text(m.mode, style: Theme.of(context).textTheme.bodySmall),
        if (!m.canAuthorize)
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(m.configurationHelp),
          ),
        if (m.canQuickAuthorize && auth == null) ...[
          Text(_baiduQuickNotice, style: Theme.of(context).textTheme.bodySmall),
          if (rows.any((row) => m.canUpgradeAuthorization(row.id)))
            Text(tr('切换到快捷授权后，原卷册、进度和笔记保留，停止使用此账号上传。')),
        ],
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
                Text(
                  widget.phone
                      ? tr('打开百度网页并输入授权码，也可以用另一台设备扫描二维码。')
                      : tr('用手机扫描二维码，在百度页面确认授权。漫笺会自动完成连接。'),
                ),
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
                          errorBuilder: (_, _, _) => Text(
                            tr('二维码加载失败，请使用网页授权。'),
                            style: TextStyle(color: Colors.black),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Text(expired ? tr('二维码已过期，请重新登录。') : m.qrStatus),
                const SizedBox(height: 12),
                SelectableText(
                  trf('授权码：{code}', {'code': auth.code}),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  expired
                      ? tr('授权码已过期，请重新连接。')
                      : trf('剩余 {remaining} 分 {remaining2} 秒 · 正在等待授权', {
                          'remaining': remaining ~/ 60,
                          'remaining2': remaining % 60,
                        }),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: expired ? null : m.openBrowser,
                      child: Text(tr('使用网页授权')),
                    ),
                    TextButton.icon(
                      onPressed: expired ? null : () => _copyCode(auth),
                      icon: _copiedCode == auth.code
                          ? _phoneSymbol(
                              'checkmark',
                              CupertinoIcons.checkmark,
                              CupertinoIcons.check_mark,
                            )
                          : _phoneSymbol(
                              'doc.on.doc',
                              CupertinoIcons.doc_on_doc,
                              CupertinoIcons.doc_on_doc,
                            ),
                      label: Text(
                        _copiedCode == auth.code ? tr('已复制授权码') : tr('复制授权码'),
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
        if (rows.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(tr('已保存账号'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
        ],
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: CloudAccountCard(
              providerId: _AccountProvider.baidu.id,
              name: row.name,
              subtitle: row.accountId == null
                  ? null
                  : trf('百度账号 ID：{accountId}', {'accountId': row.accountId}),
              status: row.status,
              avatar: row.avatarUrl,
              phone: widget.phone,
              actions: [
                TextButton.icon(
                  onPressed: m.canReconnect(row.id) && !m.busy
                      ? () => m.connect(sourceId: row.id)
                      : null,
                  icon: _phoneSymbol(
                    'arrow.clockwise',
                    CupertinoIcons.arrow_clockwise,
                    CupertinoIcons.arrow_clockwise,
                  ),
                  label: Text(tr('重新授权')),
                ),
                if (m.canUpgradeAuthorization(row.id))
                  TextButton(
                    onPressed: m.busy
                        ? null
                        : () => m.upgradeAuthorization(row.id),
                    child: Text(tr('改用快捷授权')),
                  ),
                TextButton.icon(
                  onPressed: m.busy ? null : () => m.disconnect(row.id),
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
        if (rows.isNotEmpty)
          Text(
            tr('断开后保留漫画、进度和笔记。'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (general)
              FilledButton.icon(
                onPressed: m.canAuthorize && !m.busy ? m.connect : null,
                icon: _phoneSymbol(
                  'plus',
                  CupertinoIcons.plus,
                  CupertinoIcons.plus,
                ),
                label: Text(rows.isEmpty ? tr('登录百度网盘') : tr('添加其他账号')),
              ),
            if (general && m.canQuickAuthorize && m.canUsePersonalAuthorization)
              TextButton(
                onPressed: m.busy ? null : m.connectPersonal,
                child: Text(tr('高级：使用本机配置')),
              ),
            if (general && rows.isNotEmpty)
              TextButton(
                onPressed: m.busy ? null : m.refreshProfiles,
                child: Text(tr('刷新账号资料')),
              ),
            if (m.authorizing)
              TextButton(onPressed: m.cancel, child: Text(tr('取消授权'))),
            if (m.needsRecovery)
              TextButton(
                onPressed: m.busy ? null : m.retry,
                child: Text(m.recoveryLabel),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPhone(BuildContext context) {
    final theme = Theme.of(context);
    final palette = CNPalette.of(context);
    final groupedBackground = Color.lerp(palette.canvas, palette.sidebar, .55);
    return Scaffold(
      backgroundColor: groupedBackground,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        centerTitle: true,
        backgroundColor: groupedBackground,
        title: Text(
          tr('网盘账号'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: CNGlassCapsule(
                child: TextButton.icon(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(minimumSize: const Size(68, 44)),
                  icon: const CNSystemSymbol(
                    'checkmark',
                    fallback: CupertinoIcons.checkmark,
                    size: 15,
                  ),
                  label: Text(tr('完成')),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.reconnectSource == null) ...[
                CNPopupMenuButton<_AccountProvider>(
                  enabled: widget.cloud?.busy != true,
                  tooltip: tr('选择网盘服务'),
                  initialValue: _provider,
                  onSelected: _select,
                  itemBuilder: (_) => [
                    for (final provider in _AccountProvider.values)
                      if (provider.available(widget.cloud))
                        CheckedPopupMenuItem(
                          key: ValueKey('account-tab-${provider.id}'),
                          value: provider,
                          checked: _provider == provider,
                          child: Text(provider.label),
                        ),
                  ],
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: palette.separator, width: .5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          CloudProviderMark(providerId: _provider.id, size: 29),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _provider.label,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          CNSystemSymbol(
                            'chevron.up.chevron.down',
                            fallback: CupertinoIcons.chevron_up_chevron_down,
                            size: 14,
                            color: palette.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],
              KeyedSubtree(
                key: ValueKey(_provider),
                child: _buildProvider(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.model, widget.cloud]),
    builder: (context, _) {
      if (widget.phone) return _buildPhone(context);
      return CNDialog(
        maxWidth: 620,
        scrollable: false,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('网盘账号')),
            if (widget.reconnectSource == null) ...[
              const SizedBox(height: 16),
              _ProviderTabs(
                providers: _AccountProvider.values.where(
                  (provider) => provider.available(widget.cloud),
                ),
                selected: _provider,
                onSelect: widget.cloud?.busy == true ? null : _select,
              ),
            ],
          ],
        ),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            key: ValueKey(_provider),
            child: _buildProvider(context),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
        ],
      );
    },
  );
}

class _ProviderTabs extends StatelessWidget {
  const _ProviderTabs({
    required this.providers,
    required this.selected,
    this.onSelect,
  });

  final Iterable<_AccountProvider> providers;
  final _AccountProvider selected;
  final ValueChanged<_AccountProvider>? onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return FocusTraversalGroup(
      child: Semantics(
        container: true,
        label: tr('网盘服务'),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.sidebar,
            borderRadius: CNRadius.control,
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final provider in providers)
                  Semantics(
                    selected: selected == provider,
                    child: TextButton(
                      key: ValueKey('account-tab-${provider.id}'),
                      onPressed: onSelect == null
                          ? null
                          : () => onSelect!(provider),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(84, 54),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: CNRadius.surface,
                        ),
                        foregroundColor: selected == provider
                            ? palette.textPrimary
                            : palette.textSecondary,
                        backgroundColor: selected == provider
                            ? palette.selected
                            : null,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CloudProviderMark(providerId: provider.id, size: 22),
                          const SizedBox(height: 4),
                          Text(
                            provider.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: selected == provider
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showAccountPanel(
  BuildContext context,
  AccountModel model, {
  CloudAccounts? cloud,
  SourceId? reconnectSource,
  bool parentSettings = false,
  bool phone = false,
}) async {
  final general = reconnectSource == null;
  if (!general && (model.busy || cloud?.busy == true)) return;
  if (phone) {
    await Navigator.of(context).push<void>(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => AccountSheet(
          model: model,
          cloud: cloud,
          reconnectSource: reconnectSource,
          phone: true,
        ),
      ),
    );
    return;
  }
  if (!CNNativeForms.available) {
    await showDialog<void>(
      context: context,
      builder: (_) => AccountSheet(
        model: model,
        cloud: cloud,
        reconnectSource: reconnectSource,
      ),
    );
    return;
  }
  String feedback = '';
  final initial = _providerForSource(model, cloud, reconnectSource);
  var provider = initial ?? _AccountProvider.baidu;
  CloudAccountDraft? draft = switch (initial?.formKind(cloud)) {
    final kind? => CloudAccountDraft(kind, reconnectSource: reconnectSource),
    null => null,
  };
  late CNNativePanel panel;
  List<Map<String, Object?>> content() {
    if (initial == null) {
      return [
        {'label': _missingReconnectSource},
      ];
    }
    Map<String, Object?> button(
      String id,
      String label, {
      bool enabled = true,
      String? symbol,
      bool destructive = false,
    }) => {
      'type': 'button',
      'id': id,
      'label': label,
      'enabled': enabled,
      'symbol': ?symbol,
      if (destructive) 'destructive': true,
    };
    Map<String, Object?> buttonRow(List<Map<String, Object?>> buttons) => {
      'type': 'buttonRow',
      'buttons': buttons,
    };
    final selector = <String, Object?>{
      'type': 'providerTabs',
      'id': 'provider',
      'label': tr('网盘服务'),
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
        if (general) selector,
        ...form.nativeItems(cloud!),
        if (feedback.isNotEmpty) {'label': feedback},
      ];
    }
    if (provider == _AccountProvider.p115) {
      return [
        selector,
        {'type': 'heading', 'label': _p115Status},
        {'label': _p115Notice},
        {
          'label': _p115Steps.indexed
              .map((step) => '${step.$1 + 1}. ${step.$2}')
              .join('\n'),
        },
        buttonRow([
          button('115:platform', tr('复制开放平台地址'), symbol: 'doc.on.doc'),
          button('115:docs', tr('复制开放文档地址'), symbol: 'doc.on.doc'),
        ]),
        if (feedback.isNotEmpty) {'label': feedback},
      ];
    }
    final rows = _baiduRows(model, reconnectSource);
    final auth = model.authorization;
    final active = auth != null && auth.deadline.isAfter(DateTime.now());
    return [
      if (general) selector,
      {'label': model.status},
      if (!model.canAuthorize) {'label': model.mode},
      if (!model.canAuthorize) {'label': model.configurationHelp},
      if (model.canQuickAuthorize && auth == null) ...[
        {'label': _baiduQuickNotice},
        if (rows.any((row) => model.canUpgradeAuthorization(row.id)))
          {'label': tr('切换到快捷授权后，原卷册、进度和笔记保留，停止使用此账号上传。')},
      ],
      if (auth != null) ...[
        {'type': 'heading', 'label': tr('扫码授权')},
        if (active && model.authorizationQr != null)
          {
            'type': 'image',
            'label': tr('百度官方授权二维码'),
            'bytes': model.authorizationQr,
          },
        {
          'label': !active
              ? tr('二维码已过期，请重新登录。')
              : model.authorizationQr == null
              ? model.qrStatus
              : tr('用手机扫描二维码，在百度页面确认授权，漫笺会自动连接。'),
        },
        {
          'label': trf('剩余 {clamp} 秒', {
            'clamp': auth.deadline
                .difference(DateTime.now())
                .inSeconds
                .clamp(0, 99999),
          }),
        },
        {
          'label': trf('网页备用授权码：{code}', {'code': auth.code}),
        },
        buttonRow([
          button('browser', tr('使用网页授权'), enabled: active),
          button('copy', tr('复制授权码'), enabled: active),
          if (model.authorizing) button('cancel', tr('取消授权')),
        ]),
      ],
      if (rows.isNotEmpty) {'type': 'heading', 'label': tr('已保存账号')},
      for (final row in rows)
        {
          'type': 'account',
          'provider': _AccountProvider.baidu.id,
          'label': row.name,
          'subtitle': trf('百度账号 ID：{accountId}', {
            'accountId': row.accountId ?? tr('未知'),
          }),
          'status': row.status,
          'avatar': row.avatarUrl?.toString(),
          'buttons': [
            button(
              'connect:${row.id}',
              tr('重新授权'),
              enabled: model.canReconnect(row.id) && !model.busy,
              symbol: 'arrow.clockwise',
            ),
            if (model.canUpgradeAuthorization(row.id))
              button('upgrade:${row.id}', tr('改用快捷授权'), enabled: !model.busy),
            button(
              'disconnect:${row.id}',
              tr('断开连接'),
              enabled: !model.busy,
              symbol: 'xmark',
              destructive: true,
            ),
          ],
        },
      if (rows.isNotEmpty) {'label': tr('断开后保留漫画、进度和笔记。')},
      buttonRow([
        if (general)
          button(
            'connect',
            rows.isEmpty ? tr('登录百度网盘') : tr('添加其他账号'),
            enabled: model.canAuthorize && !model.busy,
            symbol: 'plus',
          ),
        if (general &&
            model.canQuickAuthorize &&
            model.canUsePersonalAuthorization)
          button('personal', tr('高级：使用本机配置'), enabled: !model.busy),
        if (general && rows.isNotEmpty)
          button('profile', tr('刷新账号资料'), enabled: !model.busy),
        if (model.authorizing && auth == null) button('cancel', tr('取消授权')),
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
    parentSettings: parentSettings,
    title: tr('网盘账号'),
    items: content(),
    onAction: (id, value) async {
      if (initial == null) return;
      try {
        if (id == 'provider') {
          if (!general || cloud?.busy == true) return;
          final selected = _AccountProvider.values.firstWhere(
            (p) => p.id == value,
          );
          if (selected == provider || !selected.available(cloud)) return;
          if (model.authorizing) model.cancel();
          provider = selected;
          final kind = selected.formKind(cloud);
          draft = kind == null ? null : CloudAccountDraft(kind);
          cloud?.clearStatus();
          feedback = '';
          refresh();
          return;
        }
        if (draft case final form?) {
          if (id == 'cloud:submit' && (value is Map || form.pan115)) {
            feedback = '';
            await form.submit(cloud!, value is Map ? value : const {});
          } else if (id == 'cloud:retry115' && form.pan115) {
            feedback = '';
            await form.retry115Verification(cloud!);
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
            feedback = tr('已复制授权码');
          } else if (general && id == 'cloud:new') {
            cloud!.clearStatus();
            form.edit(null);
          } else if (id.startsWith('cloud:edit:')) {
            cloud!.clearStatus();
            form.edit(
              form
                  .rows(cloud)
                  .firstWhere(
                    (row) => row.id.value == id.substring('cloud:edit:'.length),
                  ),
            );
          } else if (id.startsWith('cloud:keychain:') ||
              id.startsWith('cloud:disconnect:')) {
            final row = form
                .rows(cloud!)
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
            feedback = tr('已复制链接');
          }
          refresh();
          return;
        }
        if (general && id == 'profile') await model.refreshProfiles();
        if (id == 'browser') await model.openBrowser();
        if (id == 'copy' && model.authorization != null) {
          await Clipboard.setData(
            ClipboardData(text: model.authorization!.code),
          );
          feedback = tr('已复制授权码');
        }
        if (general && id == 'connect') await model.connect();
        if (general && id == 'personal') await model.connectPersonal();
        for (final row in _baiduRows(model, reconnectSource)) {
          if (id == 'upgrade:${row.id}') {
            await model.upgradeAuthorization(row.id);
          }
          if (id == 'connect:${row.id}') await model.connect(sourceId: row.id);
          if (id == 'disconnect:${row.id}') await model.disconnect(row.id);
        }
        if (id == 'cancel') model.cancel();
        if (id == 'retry') await model.retry();
      } catch (_) {
        feedback = tr('操作未完成，请检查连接状态后重试。');
      }
      refresh();
    },
  );
  model.addListener(refreshBaidu);
  cloud?.addListener(refreshCloud);
  if (general) unawaited(model.refreshProfiles());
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
    if (initial != null) {
      if (general || provider == _AccountProvider.baidu) model.cancel();
      if (general || provider != _AccountProvider.baidu) cloud?.cancel();
    }
  }
}
