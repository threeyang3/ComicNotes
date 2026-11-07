import 'dart:async';

import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';

const _platform = MethodChannel('comicnotes/platform');
const _authorization = MethodChannel('comicnotes/quark-authorization');

/// Keeps the app-owned WebKit session open while the app verifies its cookies.
Future<void> authorizeQuarkInWebView({
  required CancellationToken cancellation,
  required Future<void> Function(QuarkSession, CancellationToken) connect,
}) async {
  cancellation.throwIfCancelled();
  final attempt = CancellationController();
  final detach = cancellation.onCancel(() {
    attempt.cancel();
    unawaited(_closeWindow());
  });
  _authorization.setMethodCallHandler((call) async {
    if (call.method != 'verifyQuarkAuthorization') {
      throw MissingPluginException();
    }
    try {
      attempt.token.throwIfCancelled();
      final cookies = (call.arguments as List<Object?>).cast<Map>();
      final session = QuarkSession.fromCookies([
        for (final cookie in cookies) Map<String, Object?>.from(cookie),
      ]);
      await connect(session, attempt.token);
      attempt.token.throwIfCancelled();
      return null;
    } on SourceException catch (error) {
      final cause = error.cause;
      final issue = cause is QuarkAccountDiagnostic ? cause.issue : null;
      if (issue == QuarkAccountIssue.emptyProfile) {
        return '夸克账号接口返回了空资料，未识别当前网页会话。';
      }
      if (issue == QuarkAccountIssue.missingUid) {
        return '夸克返回了账号资料，但缺少可核验的账号标识。';
      }
      return switch (error.kind) {
        SourceErrorKind.unauthorized => '夸克接口未接受当前网页会话。可以在此窗口重试。',
        SourceErrorKind.forbidden => '夸克接口拒绝连接，请核对网盘权限。',
        SourceErrorKind.protocol => '夸克接口未返回可核验的账号或目录信息。',
        SourceErrorKind.offline => '暂时无法连接夸克，请检查网络后重试。',
        SourceErrorKind.timeout => '夸克接口响应超时，请重试。',
        SourceErrorKind.cancelled => '已取消连接。',
        _ => '夸克网盘暂时无法连接，请重试。',
      };
    } on AccountException catch (error) {
      return switch (error.problem) {
        AccountProblem.accountMismatch => '当前网页账号与原连接不同，请登录原账号。',
        AccountProblem.missing ||
        AccountProblem.corrupt => '未取得可核验的夸克网页会话，请重试。',
        AccountProblem.locked ||
        AccountProblem.denied ||
        AccountProblem.writeFailed => '无法保存登录信息，请检查 macOS 钥匙串。',
        AccountProblem.cancelled => '已取消连接。',
        _ => '夸克网盘暂时无法连接，请重试。',
      };
    } catch (_) {
      return '未能验证夸克会话，请重试。';
    }
  });
  try {
    final verified = await cancellation.wait(
      _platform.invokeMethod<bool>('openQuarkAuthorization'),
    );
    cancellation.throwIfCancelled();
    if (verified != true) {
      throw const AccountException(AccountProblem.cancelled);
    }
  } finally {
    attempt.cancel();
    _authorization.setMethodCallHandler(null);
    detach();
  }
}

Future<void> _closeWindow() async {
  try {
    await _platform.invokeMethod<void>('closeQuarkAuthorization');
  } on PlatformException {
    // The verification token has already been cancelled.
  } on MissingPluginException {
    // There is no native window on this platform.
  }
}
