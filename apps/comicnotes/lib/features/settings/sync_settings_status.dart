import '../sync/icloud_drive_sync.dart';
import '../sync/nutstore_sync.dart';
import '../sync/reading_progress_sync.dart';
import 'settings_status.dart';

SettingsStatus nutstoreSettingsStatus(NutstoreSyncController model) {
  final target = model.target;
  final (text, tone) = switch (target) {
    _ when model.syncing => ('同步中', SettingsStatusTone.busy),
    _ when model.busy => ('处理中', SettingsStatusTone.busy),
    final target? when !model.canChooseFolder(target.sourceId) => (
      '等待连接',
      SettingsStatusTone.caution,
    ),
    null when model.message != null => ('配置异常', SettingsStatusTone.caution),
    _ when model.message != null => ('同步需查看', SettingsStatusTone.caution),
    null when model.wasConfigured => ('已暂停', SettingsStatusTone.neutral),
    null => ('待配置', SettingsStatusTone.neutral),
    _ when model.lastSuccessfulSyncAt == null => (
      '等待首次同步',
      SettingsStatusTone.neutral,
    ),
    _ => ('已就绪', SettingsStatusTone.good),
  };
  return SettingsStatus(
    label: target != null
        ? '已启用'
        : model.wasConfigured
        ? '已停用'
        : '未启用',
    text: text,
    tone: tone,
    details: [lastSyncSuccessText(model.lastSuccessfulSyncAt)],
  );
}

SettingsStatus iCloudDriveSyncSettingsStatus(ICloudDriveSyncController model) {
  final (text, tone) = switch (model.enabled) {
    _ when model.syncing => ('同步中', SettingsStatusTone.busy),
    _ when model.busy => ('处理中', SettingsStatusTone.busy),
    _ when model.blockedByNutstore => ('坚果云同步已启用', SettingsStatusTone.caution),
    _ when model.message != null => ('同步需查看', SettingsStatusTone.caution),
    false => ('待配置', SettingsStatusTone.neutral),
    true when model.lastSuccessfulSyncAt == null => (
      '等待首次同步',
      SettingsStatusTone.neutral,
    ),
    true => ('已就绪', SettingsStatusTone.good),
  };
  return SettingsStatus(
    label: model.enabled ? '已启用' : '未启用',
    text: text,
    tone: tone,
    details: [lastSyncSuccessText(model.lastSuccessfulSyncAt)],
  );
}

SettingsStatus readingSyncSettingsStatus(ReadingProgressSyncController model) {
  final configured = model.folderName != null;
  final (text, tone) = switch (configured) {
    _ when model.busy => ('处理中', SettingsStatusTone.busy),
    false when model.error != null => ('配置异常', SettingsStatusTone.caution),
    _ when model.error != null => ('同步需查看', SettingsStatusTone.caution),
    _ when model.waitingForICloud => ('等待 iCloud', SettingsStatusTone.caution),
    false => ('待配置', SettingsStatusTone.neutral),
    true when model.nutstoreActive => ('仅手动读取', SettingsStatusTone.neutral),
    true when model.lastSuccessfulSyncAt == null => (
      '等待首次同步',
      SettingsStatusTone.neutral,
    ),
    true => ('已就绪', SettingsStatusTone.good),
  };
  return SettingsStatus(
    label: !configured
        ? '未启用'
        : model.nutstoreActive
        ? '仅迁移'
        : '已启用',
    text: text,
    tone: tone,
    details: [
      if (configured) model.librarySyncEnabled ? '含书库与阅读进度' : '仅阅读进度',
      lastSyncSuccessText(model.lastSuccessfulSyncAt),
    ],
  );
}

String lastSyncSuccessText(DateTime? value) {
  if (value == null) return '上次成功：暂无记录';
  final local = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '上次成功：${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
