import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:mailer/mailer.dart' as mail;
import 'package:mailer/smtp_server.dart';

import '../../platform/keychain_credential_store.dart';
import 'kindle_epub.dart';
import 'kindle_options.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class KindleMailSettings {
  const KindleMailSettings({
    required this.sender,
    required this.recipient,
    required this.authorizationCode,
    required this.messageLimitMb,
    this.options = const KindleOptions(),
  });

  final String sender;
  final String recipient;
  final String authorizationCode;
  final int messageLimitMb;
  final KindleOptions options;

  // Base64 encodes every 3 bytes as 4 characters and adds CRLF per 76.
  // Leave additional room for the envelope, headers and multipart boundaries.
  int get attachmentBudget {
    final available = messageLimitMb * 1000000 - 65536;
    return math.min(kindleAttachmentLimit - 1, (available ~/ 78) * 57);
  }

  factory KindleMailSettings.fromFields(
    Map<dynamic, dynamic> fields, {
    KindleMailSettings? saved,
  }) {
    String field(String name) => (fields[name] as String?)?.trim() ?? '';
    final sender = field('sender').toLowerCase();
    final recipient = field('recipient');
    final code = field('authorizationCode').replaceAll(RegExp(r'\s'), '');
    final authorizationCode = code.isEmpty && saved?.sender == sender
        ? saved!.authorizationCode
        : code;
    final limit = int.tryParse(field('messageLimitMb'));
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]*@qq\.com$').hasMatch(sender)) {
      throw KindleMailException(tr('请输入完整的 QQ 邮箱地址。'));
    }
    if (!RegExp(
      r'^[A-Za-z0-9][A-Za-z0-9._+-]*@kindle\.com$',
      caseSensitive: false,
    ).hasMatch(recipient)) {
      throw KindleMailException(tr('请输入 Amazon 分配的 @kindle.com 收件地址。'));
    }
    if (authorizationCode.isEmpty) {
      throw KindleMailException(tr('请输入 QQ 邮箱生成的 SMTP 授权码。'));
    }
    if (limit == null || limit < 5 || limit > 100) {
      throw KindleMailException(tr('邮件大小上限请输入 5 到 100 MB 的整数。'));
    }
    return KindleMailSettings(
      sender: sender,
      recipient: recipient,
      authorizationCode: authorizationCode,
      messageLimitMb: limit,
      options: KindleOptions.fromFields(
        fields,
        defaults: saved?.options ?? const KindleOptions(),
      ),
    );
  }
}

class KindleMailException implements Exception {
  const KindleMailException(this.message);
  final String message;
}

class KindleMail {
  const KindleMail({
    this.keychain = const KeychainCredentialStore(),
    this.smtpServer = qq,
  });

  final KeychainCredentialStore keychain;
  final SmtpServer Function(String, String) smtpServer;
  static const _key = 'comicnotes/kindle/qq-smtp';
  static const _timeout = Duration(seconds: 75);

  Future<KindleMailSettings?> read() async {
    final value = await keychain.readSecret(_key);
    if (value == null) return null;
    return KindleMailSettings.fromFields(jsonDecode(value) as Map);
  }

  Future<void> save(KindleMailSettings settings) => keychain.writeSecret(
    _key,
    jsonEncode({
      'sender': settings.sender,
      'recipient': settings.recipient,
      'authorizationCode': settings.authorizationCode,
      'messageLimitMb': settings.messageLimitMb.toString(),
      ...settings.options.toFields(),
    }),
  );

  Future<void> remove() => keychain.delete(_key);

  Future<void> check(KindleMailSettings settings) => _smtp(
    () => mail.checkCredentials(
      smtpServer(settings.sender, settings.authorizationCode),
      timeout: _timeout,
    ),
  );

  Future<void> send(
    KindleMailSettings settings,
    File attachment,
    String title,
  ) async {
    final length = await attachment.length();
    if (length == 0 || length > settings.attachmentBudget) {
      throw KindleMailException(tr('EPUB 附件超过当前邮件大小上限或为空。'));
    }
    final subject = title.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();
    final message = mail.Message()
      ..from = mail.Address(settings.sender)
      ..recipients.add(settings.recipient)
      ..subject = subject
      ..text = 'EPUB'
      ..attachments.add(
        mail.FileAttachment(attachment, contentType: 'application/epub+zip'),
      );
    await _smtp(() async {
      await mail.send(
        message,
        smtpServer(settings.sender, settings.authorizationCode),
        timeout: _timeout,
      );
    });
  }
}

Future<void> _smtp(Future<void> Function() operation) async {
  try {
    await operation();
  } on mail.SmtpClientAuthenticationException {
    throw KindleMailException(tr('QQ 邮箱授权失败。请确认已开启 SMTP 服务，并检查授权码。'));
  } on HandshakeException {
    throw KindleMailException(tr('无法与 QQ 邮箱建立加密连接。'));
  } on mail.SmtpUnsecureException {
    throw KindleMailException(tr('无法与 QQ 邮箱建立加密连接。'));
  } on TimeoutException {
    throw KindleMailException(tr('QQ 邮箱连接或发送超时。若已开始发送，请先检查邮箱。'));
  } on SocketException {
    throw KindleMailException(tr('连接 QQ 邮箱失败，请检查网络。若已开始发送，请先检查邮箱。'));
  } on mail.MailerException catch (error) {
    if (RegExp(r'\b552\b|\b5\.3\.4\b').hasMatch(error.message)) {
      throw KindleMailException(tr('发件服务器拒绝了邮件大小，请调低邮件大小上限后重试。'));
    }
    throw KindleMailException(tr('QQ 邮箱未确认发送。请检查发件箱、授权状态及邮件大小上限。'));
  }
}
