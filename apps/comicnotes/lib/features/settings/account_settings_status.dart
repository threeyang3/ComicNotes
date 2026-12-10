import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import '../discovery/bangumi_account.dart';
import '../sources/sources_controller.dart';
import 'settings_status.dart';

const _rawCloudLabels = {
  'baidu': '百度网盘', // l10n-ignore
  '115': '115网盘', // l10n-ignore
  'nutstore': '坚果云', // l10n-ignore
  'onedrive': 'OneDrive',
  'webdav': 'WebDAV',
  'quark': '夸克网盘', // l10n-ignore
};

Map<String, String> get _cloudLabels => {
  'baidu': tr('百度网盘'),
  '115': tr('115网盘'),
  'nutstore': tr('坚果云'),
  'onedrive': 'OneDrive',
  'webdav': 'WebDAV',
  'quark': tr('夸克网盘'),
};

/// The username or display name already saved when the source was connected.
String? savedCloudAccountName(SourceAccount account) {
  final id = account.accountId.trim();
  if (account.provider == 'nutstore' || account.provider == 'webdav') {
    return id.isEmpty ? null : id;
  }
  final label = _cloudLabels[account.provider];
  final rawLabel = _rawCloudLabels[account.provider];
  final name = account.displayName.trim();
  if (label == null ||
      name.isEmpty ||
      name == id ||
      name == label ||
      name == rawLabel ||
      (account.provider == 'baidu' &&
          (name == '百度账号 $id' || // l10n-ignore
              name == trf('百度账号 {accountId}', {'accountId': id}))) ||
      (account.provider == 'quark' &&
          (name == '夸克网盘（实验性）' || // l10n-ignore
              name == tr('夸克网盘（实验性）')))) {
    return null;
  }
  return name;
}

/// Summarizes saved sources and the current local runtime. This reads the
/// app's existing connection state without polling the services.
List<SettingsStatus> cloudAccountSettingsStatuses(SourcesController? sources) {
  if (sources == null) return const [];
  final restoring = sources.restoring;
  final providers = <String, List<BrowseSourceInfo>>{};
  for (final source in sources.sources) {
    final provider = source.providerId;
    if (provider != null && _cloudLabels.containsKey(provider)) {
      (providers[provider] ??= []).add(source);
    }
  }

  if (providers.isEmpty) {
    return [
      restoring
          ? SettingsStatus(text: tr('正在恢复连接'), tone: SettingsStatusTone.busy)
          : SettingsStatus(
              text: tr('未连接任何网盘'),
              tone: SettingsStatusTone.neutral,
            ),
    ];
  }
  return [
    for (final entry in _cloudLabels.entries)
      if (providers[entry.key] case final records?)
        _cloudProviderStatus(
          sources,
          records,
          entry.key,
          entry.value,
          restoring: restoring,
        ),
  ];
}

SettingsStatus _cloudProviderStatus(
  SourcesController sources,
  List<BrowseSourceInfo> records,
  String providerId,
  String label, {
  required bool restoring,
}) {
  var connected = 0;
  var needsAttention = false;
  if (!restoring) {
    for (final source in records) {
      if (source.connectionNeedsAttention) {
        needsAttention = true;
      } else if (!source.disconnected) {
        if (sources.available(source.id)) {
          connected++;
        } else {
          needsAttention = true;
        }
      }
    }
  }
  final (text, tone) = switch ((restoring, needsAttention, connected)) {
    (true, _, _) => (tr('正在恢复'), SettingsStatusTone.busy),
    (_, true, 0) => (tr('连接需处理'), SettingsStatusTone.caution),
    (_, true, _) => (tr('部分连接需处理'), SettingsStatusTone.caution),
    (_, _, 0) => (tr('未连接'), SettingsStatusTone.neutral),
    (_, _, 1) => (tr('已连接'), SettingsStatusTone.good),
    _ => (trf('{count} 个账号已连接', {'count': connected}), SettingsStatusTone.good),
  };
  return SettingsStatus(
    label: label,
    providerId: providerId,
    text: text,
    tone: tone,
    accountNames: {
      for (final source in records)
        if (source.accountName case final name? when name.isNotEmpty) name,
    }.toList(),
  );
}

SettingsStatus bangumiSettingsStatus(BangumiAccount model) {
  final profile = model.profile;
  final accountNames = switch (profile) {
    final profile? when profile.username != '${profile.id}' => [
      '@${profile.username}',
    ],
    final profile? when profile.nickname != '${profile.id}' => [
      profile.nickname,
    ],
    _ => const <String>[],
  };
  if (model.busy) {
    return SettingsStatus(
      text: tr('正在处理'),
      tone: SettingsStatusTone.busy,
      accountNames: accountNames,
    );
  }
  if (profile != null) {
    return SettingsStatus(
      text: tr('已连接'),
      tone: SettingsStatusTone.good,
      accountNames: accountNames,
    );
  }
  if (model.restoreError != null || model.hasSavedCredentials) {
    return SettingsStatus(text: tr('连接需处理'), tone: SettingsStatusTone.caution);
  }
  return SettingsStatus(text: tr('未连接'), tone: SettingsStatusTone.neutral);
}
