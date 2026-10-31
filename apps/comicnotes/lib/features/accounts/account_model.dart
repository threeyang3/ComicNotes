import 'package:flutter/foundation.dart';

class AccountRow {
  const AccountRow(this.id, this.name, this.status);
  final String id, name, status;
}

class AuthorizationDisplay {
  const AuthorizationDisplay(this.url, this.code, this.deadline);
  final Uri url;
  final String code;
  final DateTime deadline;
}

abstract class AccountModel extends ChangeNotifier {
  bool get canAuthorize;
  bool get busy;
  String get mode;
  String get status;
  List<AccountRow> get rows;
  AuthorizationDisplay? get authorization;
  Future<void> connect({String? sourceId});
  void cancel();
  Future<void> disconnect(String sourceId);
  Future<void> retry();
  Future<void> openBrowser();
}
