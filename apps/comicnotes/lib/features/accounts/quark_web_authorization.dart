import 'dart:async';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';

const _platform = MethodChannel('comicnotes/platform');
const _authorization = MethodChannel('comicnotes/quark-authorization');

String? quarkAccountDiagnosticMessage(
  SourceException error, {
  AppLanguage? language,
}) {
  final cause = error.cause;
  if (cause is! QuarkAccountDiagnostic) return null;
  return switch (cause.issue) {
    QuarkAccountIssue.emptyProfile => tr(
      '夸克未识别当前网页登录会话，请重新登录后再试。',
      language: language,
    ),
    QuarkAccountIssue.missingUid => tr(
      '夸克已识别网页登录，但未返回可核验的账号标识，暂时无法连接。',
      language: language,
    ),
    _ => null,
  };
}

/// Keeps the app-owned WebKit session open while the app verifies its cookies.
Future<void> authorizeQuarkInWebView({
  required CancellationToken cancellation,
  required Future<void> Function(QuarkSession, CancellationToken) connect,
  bool confirmAccountManually = false,
}) async {
  cancellation.throwIfCancelled();
  // The native sheet keeps this language until dismissal, even if the system
  // language changes while a verification request is in flight.
  final language = AppLocale.current;
  String message(String source) => tr(source, language: language);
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
      final diagnostic = quarkAccountDiagnosticMessage(
        error,
        language: language,
      );
      if (diagnostic != null) return diagnostic;
      return switch (error.kind) {
        SourceErrorKind.unauthorized => message('夸克接口未接受当前网页会话。可以在此窗口重试。'),
        SourceErrorKind.forbidden => message('夸克接口拒绝连接，请核对网盘权限。'),
        SourceErrorKind.protocol => message('夸克接口未返回可核验的账号或目录信息。'),
        SourceErrorKind.offline => message('暂时无法连接夸克，请检查网络后重试。'),
        SourceErrorKind.timeout => message('夸克接口响应超时，请重试。'),
        SourceErrorKind.cancelled => message('已取消连接。'),
        _ => message('夸克网盘暂时无法连接，请重试。'),
      };
    } on AccountException catch (error) {
      return switch (error.problem) {
        AccountProblem.accountMismatch =>
          confirmAccountManually
              ? message('昵称或连接密码与原来源不一致。请核对账号，或返回修改密码。')
              : message('当前网页账号与原连接不同，请登录原账号。'),
        AccountProblem.missing ||
        AccountProblem.corrupt => message('未取得可核验的夸克网页会话，请重试。'),
        AccountProblem.locked ||
        AccountProblem.denied ||
        AccountProblem.writeFailed => message('无法保存登录信息，请解锁设备后重试。'),
        AccountProblem.cancelled => message('已取消连接。'),
        _ => message('夸克网盘暂时无法连接，请重试。'),
      };
    } catch (_) {
      return message('未能验证夸克会话，请重试。');
    }
  });
  try {
    final verified = await cancellation.wait(
      _platform.invokeMethod<bool>('openQuarkAuthorization', {
        'language': language.code,
        if (confirmAccountManually) 'confirmAccount': 'true',
      }),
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
