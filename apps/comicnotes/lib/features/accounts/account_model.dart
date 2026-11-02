import 'package:flutter/foundation.dart';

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
  const AuthorizationDisplay(this.url, this.code, this.deadline);
  final Uri url;
  final String code;
  final DateTime deadline;
}

abstract class AccountModel extends ChangeNotifier {
  String get configurationHelp => '当前版本尚未配置登录入口。已保存的账号仍可尝试恢复，本地漫画不受影响。';
  bool get needsRecovery => true;
  String get recoveryLabel => '重试恢复 / 保存';
  bool get canAuthorize;
  bool get busy;
  bool get authorizing => busy;
  String get mode;
  String get status;
  List<AccountRow> get rows;
  AuthorizationDisplay? get authorization;
  Future<void> refreshProfiles() async {}
  Future<void> connect({String? sourceId});
  void cancel();
  Future<void> disconnect(String sourceId);
  Future<void> retry();
  Future<void> openBrowser();
}
