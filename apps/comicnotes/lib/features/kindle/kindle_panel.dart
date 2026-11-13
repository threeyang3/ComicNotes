import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'kindle_epub.dart';
import 'kindle_mail.dart';

Future<void> showKindleSettings(KindleMail mail) async {
  KindleMailSettings? saved;
  try {
    saved = await mail.read();
  } catch (_) {
    throw PlatformException(
      code: 'kindle_keychain',
      message: '无法读取本机钥匙串中的 Kindle 发件设置。',
    );
  }
  var feedback = '';
  var busy = false;
  late CNNativePanel panel;
  List<Map<String, Object?>> fields() {
    Map<String, Object?> field(
      String id,
      String label,
      String value, {
      String? placeholder,
      bool secret = false,
    }) => {
      'type': secret ? 'secureField' : 'field',
      'id': id,
      'label': label,
      'value': value,
      'enabled': !busy,
      'placeholder': ?placeholder,
    };

    Map<String, Object?> button(
      String id,
      String label, {
      bool submits = false,
    }) => {
      'type': 'button',
      'id': id,
      'label': label,
      'enabled': !busy,
      'submitFields': submits,
    };

    return [
      {
        'label':
            '在 QQ 邮箱网页版的设置中开启 IMAP/SMTP 服务并生成授权码。请同时在 Amazon 的个人文档设置中认可此发件地址。',
      },
      button('qq', '打开 QQ 邮箱网页版'),
      field(
        'sender',
        'QQ 发件邮箱',
        saved?.sender ?? '',
        placeholder: 'example@qq.com',
      ),
      field(
        'recipient',
        'Kindle 收件邮箱',
        saved?.recipient ?? '',
        placeholder: 'example@kindle.com',
      ),
      field(
        'authorizationCode',
        'QQ 邮箱 SMTP 授权码',
        '',
        secret: true,
        placeholder: saved == null ? '粘贴 QQ 邮箱生成的授权码' : '已保存在钥匙串，留空沿用',
      ),
      field(
        'messageLimitMb',
        '邮件大小上限（MB，含附件编码）',
        (saved?.messageLimitMb ?? 25).toString(),
      ),
      {
        'type': 'buttonRow',
        'buttons': [
          button('save', '保存设置', submits: true),
          button('check', '测试并保存', submits: true),
          if (saved != null) button('remove', '清除发件设置'),
        ],
      },
      if (feedback.isNotEmpty) {'label': feedback, 'busy': busy},
    ];
  }

  panel = CNNativePanel(
    title: '发送到 Kindle',
    parentSettings: true,
    items: fields(),
    onAction: (id, value) async {
      if (busy) return;
      if (id == 'qq') {
        final opened = await const MethodChannel(
          'comicnotes/platform',
        ).invokeMethod<bool>('openQQMail');
        if (opened == true) return;
        feedback = '请在浏览器打开 https://mail.qq.com/';
        await panel.update(fields());
        return;
      }
      busy = true;
      final values = value is Map ? value : const {};
      List<Map<String, Object?>> form() => [
        for (final row in fields())
          if (row['type'] == 'field' &&
              values[row['id']] is String &&
              id != 'remove')
            {...row, 'value': values[row['id']]}
          else
            row,
      ];
      try {
        if (id == 'remove') {
          await mail.remove();
          saved = null;
          feedback = '已清除本机发件设置。';
        } else if (id == 'save' || id == 'check') {
          final draft = KindleMailSettings.fromFields(values, saved: saved);
          if (id == 'check') {
            feedback = '正在连接 QQ 邮箱…';
            await panel.update(form());
            await mail.check(draft);
          }
          await mail.save(draft);
          saved = draft;
          feedback = id == 'check' ? 'QQ 邮箱授权成功，已保存。' : '已保存到本机钥匙串。';
        }
      } on KindleMailException catch (error) {
        feedback = error.message;
      } catch (_) {
        feedback = '操作未完成，请检查本机钥匙串权限后重试。';
      } finally {
        busy = false;
        await panel.update(form());
      }
    },
  );
  await panel.show();
}

Future<void> showKindleSendDialog(
  BuildContext context, {
  required String title,
  String? author,
  required KindleMail mail,
  required KindleMailSettings settings,
  required Future<ComicDocument> Function(CancellationToken) openDocument,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _KindleSendDialog(
    title: title,
    author: author,
    mail: mail,
    settings: settings,
    openDocument: openDocument,
  ),
);

enum _SendStage { ready, opening, converting, sending, sent }

class _KindleSendDialog extends StatefulWidget {
  const _KindleSendDialog({
    required this.title,
    this.author,
    required this.mail,
    required this.settings,
    required this.openDocument,
  });

  final String title;
  final String? author;
  final KindleMail mail;
  final KindleMailSettings settings;
  final Future<ComicDocument> Function(CancellationToken) openDocument;

  @override
  State<_KindleSendDialog> createState() => _KindleSendDialogState();
}

class _KindleSendDialogState extends State<_KindleSendDialog> {
  _SendStage _stage = _SendStage.ready;
  CancellationController? _cancellation;
  String? _error;
  int _page = 0, _total = 0, _bytes = 0;
  bool _cancelling = false;

  bool get _working =>
      _stage == _SendStage.opening ||
      _stage == _SendStage.converting ||
      _stage == _SendStage.sending;

  Future<void> _send() async {
    final cancellation = CancellationController();
    _cancellation = cancellation;
    setState(() {
      _stage = _SendStage.opening;
      _error = null;
    });
    Directory? workspace;
    try {
      workspace = await Directory.systemTemp.createTemp('manjian-kindle-');
      final fileName = widget.title
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\x7f]'), '_')
          .runes
          .take(54)
          .map(String.fromCharCode)
          .join()
          .trim();
      final epub = File(
        '${workspace.path}/${fileName.isEmpty ? '漫画' : fileName}.epub',
      );
      final document = await widget.openDocument(cancellation.token);
      try {
        cancellation.token.throwIfCancelled();
        _bytes = await writeKindleEpub(
          document: document,
          output: epub,
          title: widget.title,
          author: widget.author,
          byteLimit: widget.settings.attachmentBudget,
          cancellation: cancellation.token,
          onPage: (page, total) {
            if (!mounted) return;
            setState(() {
              _stage = _SendStage.converting;
              _page = page;
              _total = total;
            });
          },
        );
      } finally {
        await document.close();
      }
      cancellation.token.throwIfCancelled();
      if (!mounted) return;
      setState(() => _stage = _SendStage.sending);
      await widget.mail.send(widget.settings, epub, widget.title);
      if (mounted) setState(() => _stage = _SendStage.sent);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        final wasSending = _stage == _SendStage.sending;
        _stage = _SendStage.ready;
        _cancelling = false;
        _error = cancellation.token.isCancelled
            ? '已取消转换。'
            : switch (error) {
                KindleEpubException(:final message) => message,
                KindleMailException(:final message) => message,
                _ =>
                  wasSending
                      ? '发送未能确认，请先检查 QQ 邮箱发件箱。'
                      : '无法读取或转换这本漫画。请检查漫画来源与可用空间。',
              };
      });
    } finally {
      if (workspace != null) await workspace.delete(recursive: true);
    }
  }

  void _cancel() {
    setState(() => _cancelling = true);
    _cancellation?.cancel();
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: CNDialog(
      title: const Text('发送到 Kindle'),
      content: SizedBox(
        width: 390,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleSmall),
            Text('收件邮箱  ${widget.settings.recipient}'),
            if (_stage == _SendStage.ready && _error == null)
              Text(
                '将生成不超过 ${(widget.settings.attachmentBudget / 1000000).toStringAsFixed(1)} MB 的 EPUB，并通过 ${widget.settings.sender} 发送。',
              ),
            if (_working) ...[
              LinearProgressIndicator(
                value:
                    _stage == _SendStage.converting &&
                        _total > 0 &&
                        !_cancelling
                    ? _page / _total
                    : null,
              ),
              Text(
                _cancelling
                    ? '正在取消…'
                    : switch (_stage) {
                        _SendStage.opening => '正在打开漫画…',
                        _SendStage.converting => '正在转换页面 $_page / $_total',
                        _ => '正在通过 QQ 邮箱发送…',
                      },
              ),
            ],
            if (_stage == _SendStage.sent)
              Text(
                'QQ 邮箱已接受邮件（EPUB ${(_bytes / 1000000).toStringAsFixed(1)} MB）。请在 Kindle 文库查看投递结果。',
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        if (!_working)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_stage == _SendStage.sent ? '完成' : '关闭'),
          ),
        if (_stage == _SendStage.opening || _stage == _SendStage.converting)
          TextButton(
            onPressed: _cancelling ? null : _cancel,
            child: const Text('取消转换'),
          ),
        if (_stage == _SendStage.ready)
          FilledButton(onPressed: _send, child: const Text('转换并发送')),
      ],
    ),
  );
}
