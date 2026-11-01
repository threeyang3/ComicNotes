import 'dart:convert';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

/// Owner-provisioned configuration for this Mac, never a bundled shared secret.
class PersonalBaiduConfiguration {
  const PersonalBaiduConfiguration(this.clientId, this.secret);
  final String clientId, secret;
  static const key = 'comicnotes/personal-baidu-app/v1';

  static Future<PersonalBaiduConfiguration?> load({
    bool allowInteraction = false,
    MethodChannel channel = const MethodChannel('comicnotes/platform'),
  }) async {
    try {
      final request = allowInteraction
          ? channel.invokeMethod<String>('readPersonalConfiguration')
          : channel.invokeMethod<String>('read', {'key': key});
      final raw = await (allowInteraction
          ? request
          : request.timeout(const Duration(seconds: 5)));
      if (raw == null) return null;
      final value = jsonDecode(raw);
      if (value is! Map ||
          value['version'] != 1 ||
          value['clientId'] is! String ||
          value['secret'] is! String ||
          !RegExp(
            r'^[A-Za-z0-9]{15,80}$',
          ).hasMatch(value['clientId'] as String) ||
          !RegExp(
            r'^[A-Za-z0-9]{15,80}$',
          ).hasMatch(value['secret'] as String)) {
        throw const AccountException(AccountProblem.corrupt);
      }
      return PersonalBaiduConfiguration(
        value['clientId'] as String,
        value['secret'] as String,
      );
    } on PlatformException catch (e) {
      throw AccountException(
        e.code == 'locked' ? AccountProblem.locked : AccountProblem.denied,
      );
    } on TimeoutException {
      throw const AccountException(AccountProblem.timeout);
    } on FormatException {
      throw const AccountException(AccountProblem.corrupt);
    }
  }

  @override
  String toString() => 'PersonalBaiduConfiguration(redacted)';
}
