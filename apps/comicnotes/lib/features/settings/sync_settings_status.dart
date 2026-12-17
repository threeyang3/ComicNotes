import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import '../manjian_cloud/cloud_account.dart';
import '../sync/icloud_drive_sync.dart';
import '../sync/nutstore_sync.dart';
import '../sync/reading_progress_sync.dart';
import 'settings_catalog.dart' show manjianAccountDescription;
import 'settings_status.dart';

SettingsStatus manjianAccountStatus(CloudAccount model) {
  // Keep credentials, identifiers and service errors out of the native
  // preferences snapshot. The account panel owns the signed-in profile.
  final (text, tone) = switch (model.signedIn) {
    _ when model.busy => (tr('处理中'), SettingsStatusTone.busy),
    false when model.canRetryRestore => (tr('未登录'), SettingsStatusTone.caution),
    false => (tr('未登录'), SettingsStatusTone.neutral),
    true
        when model.error != null ||
            model.syncReport?.phase == CloudSyncPhase.failed =>
      (tr('同步需查看'), SettingsStatusTone.caution),
    true => (
      (model.autoSync || model.autoLibrary) ? tr('自动同步') : tr('手动同步'),
      SettingsStatusTone.good,
    ),
  };
  return SettingsStatus(
    label: model.signedIn ? tr('已登录') : null,
    text: text,
    tone: tone,
    details: [
      manjianAccountDescription,
      if (model.signedIn) ...[
        ?model.syncReport?.summary,
        lastSyncSuccessText(model.lastSync),
      ],
    ],
  );
}

SettingsStatus nutstoreSettingsStatus(NutstoreSyncController model) {
  final target = model.target;
  final (text, tone) = switch (target) {
    _ when model.syncing => (tr('同步中'), SettingsStatusTone.busy),
    _ when model.busy => (tr('处理中'), SettingsStatusTone.busy),
    final target? when !model.canChooseFolder(target.sourceId) => (
      tr('等待连接'),
      SettingsStatusTone.caution,
    ),
    null when model.message != null => (tr('配置异常'), SettingsStatusTone.caution),
    _ when model.message != null => (tr('同步需查看'), SettingsStatusTone.caution),
    null when model.wasConfigured => (tr('已暂停'), SettingsStatusTone.neutral),
    null => (tr('待配置'), SettingsStatusTone.neutral),
    _ when model.lastSuccessfulSyncAt == null => (
      tr('等待首次同步'),
      SettingsStatusTone.neutral,
    ),
    _ => (tr('已就绪'), SettingsStatusTone.good),
  };
  return SettingsStatus(
    label: target != null
        ? tr('已启用')
        : model.wasConfigured
        ? tr('已停用')
        : tr('未启用'),
    text: text,
    tone: tone,
    details: [
      ...?model.lastReport?.details,
      lastSyncSuccessText(model.lastSuccessfulSyncAt),
    ],
  );
}

SettingsStatus iCloudDriveSyncSettingsStatus(ICloudDriveSyncController model) {
  final (text, tone) = switch (model.enabled) {
    _ when model.syncing => (tr('同步中'), SettingsStatusTone.busy),
    _ when model.busy => (tr('处理中'), SettingsStatusTone.busy),
    _ when model.blockedByNutstore => (
      tr('坚果云同步已启用'),
      SettingsStatusTone.caution,
    ),
    _ when model.message != null => (tr('同步需查看'), SettingsStatusTone.caution),
    false => (tr('待配置'), SettingsStatusTone.neutral),
    true when model.lastSuccessfulSyncAt == null => (
      tr('等待首次同步'),
      SettingsStatusTone.neutral,
    ),
    true => (tr('已就绪'), SettingsStatusTone.good),
  };
  return SettingsStatus(
    label: model.enabled ? tr('已启用') : tr('未启用'),
    text: text,
    tone: tone,
    details: [
      ...?model.lastReport?.details,
      lastSyncSuccessText(model.lastSuccessfulSyncAt),
    ],
  );
}

SettingsStatus readingSyncSettingsStatus(ReadingProgressSyncController model) {
  final configured = model.folderName != null;
  final (text, tone) = switch (configured) {
    _ when model.busy => (tr('处理中'), SettingsStatusTone.busy),
    false when model.error != null => (tr('配置异常'), SettingsStatusTone.caution),
    _ when model.error != null => (tr('同步需查看'), SettingsStatusTone.caution),
    _ when model.waitingForICloud => (
      tr('等待 iCloud'),
      SettingsStatusTone.caution,
    ),
    false => (tr('待配置'), SettingsStatusTone.neutral),
    true when model.nutstoreActive => (tr('仅手动读取'), SettingsStatusTone.neutral),
    true when model.lastSuccessfulSyncAt == null => (
      tr('等待首次同步'),
      SettingsStatusTone.neutral,
    ),
    true => (tr('已就绪'), SettingsStatusTone.good),
  };
  return SettingsStatus(
    label: !configured
        ? tr('未启用')
        : model.nutstoreActive
        ? tr('仅迁移')
        : tr('已启用'),
    text: text,
    tone: tone,
    details: [
      if (configured) model.librarySyncEnabled ? tr('含书库与阅读进度') : tr('仅阅读进度'),
      lastSyncSuccessText(model.lastSuccessfulSyncAt),
    ],
  );
}

String lastSyncSuccessText(DateTime? value) {
  if (value == null) return tr('上次成功：暂无记录');
  final local = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  final timestamp =
      '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
  return trf('上次成功：{timestamp}', {'timestamp': timestamp});
}
