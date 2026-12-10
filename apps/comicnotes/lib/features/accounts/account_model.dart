import 'package:flutter/foundation.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class AccountRow {
  const AccountRow(
    this.id,
    this.name,
    this.status, {
    this.accountId,
    this.avatarUrl,
  });
  final String? accountId;
  final Uri? avatarUrl;
  final String id, name, status;
}

class AuthorizationDisplay {
  const AuthorizationDisplay(
    this.url,
    this.code,
    this.deadline, {
    this.qrCodeUrl,
  });
  final Uri? qrCodeUrl;
  final Uri url;
  final String code;
  final DateTime deadline;
}

abstract class AccountModel extends ChangeNotifier {
  String get configurationHelp => tr('当前版本尚未配置登录入口。已保存的账号仍可尝试恢复，本地漫画不受影响。');
  bool get needsRecovery => true;
  String get recoveryLabel => tr('重试恢复 / 保存');
  bool get canAuthorize;
  bool get canQuickAuthorize => false;
  bool get canUsePersonalAuthorization => false;
  bool canReconnect(String sourceId) => canAuthorize;
  bool canUpgradeAuthorization(String sourceId) => false;
  bool get busy;
  bool get authorizing => busy;
  String get mode;
  String get status;
  List<AccountRow> get rows;
  AuthorizationDisplay? get authorization;
  Uint8List? get authorizationQr => null;
  String get qrStatus => '正在加载二维码…';
  Future<void> refreshProfiles() async {}
  Future<void> connect({String? sourceId});
  Future<void> connectPersonal() => connect();
  Future<void> upgradeAuthorization(String sourceId) =>
      connect(sourceId: sourceId);
  void cancel();
  Future<void> disconnect(String sourceId);
  Future<void> retry();
  Future<void> openBrowser();
}
