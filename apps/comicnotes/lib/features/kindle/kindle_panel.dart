import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'kindle_epub.dart';
import 'kindle_mail.dart';
import 'kindle_options.dart';

Future<void> showKindleSettings(
  KindleMail mail, {
  bool parentSettings = false,
}) async {
  KindleMailSettings? saved;
  try {
    saved = await mail.read();
  } catch (_) {
    throw PlatformException(
      code: 'kindle_keychain',
      message: '无法读取本机钥匙串中的 Kindle 发件设置。',
    );
  }
  var options = saved?.options ?? const KindleOptions();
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
      {'type': 'heading', 'label': '转换与发送'},
      for (final (id, label, choices) in [
        (
          'size',
          '页面尺寸',
          {for (final size in KindleSize.values) size.name: size.display},
        ),
        (
          'spread',
          '横向双页',
          {for (final spread in KindleSpread.values) spread.name: spread.label},
        ),
        (
          'cover',
          '封面',
          {for (final cover in KindleCover.values) cover.name: cover.label},
        ),
        ('delivery', '发送方式', {'dialog': '发送前确认', 'background': '后台静默发送'}),
      ])
        {
          'type': 'choice',
          'id': id,
          'label': label,
          'value': options.toFields()[id],
          'enabled': !busy,
          'options': [
            for (final entry in choices.entries)
              {'label': entry.value, 'value': entry.key},
          ],
        },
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
    parentSettings: parentSettings,
    items: fields(),
    onAction: (id, value) async {
      if (busy) return;
      if (const {'size', 'spread', 'cover', 'delivery'}.contains(id)) {
        options = KindleOptions.fromFields({id: value}, defaults: options);
        return;
      }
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
          options = const KindleOptions();
          feedback = '已清除本机发件设置。';
        } else if (id == 'save' || id == 'check') {
          final draft = KindleMailSettings.fromFields({
            ...values,
            ...options.toFields(),
          }, saved: saved);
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

enum KindleSendStage {
  ready,
  opening,
  converting,
  sending,
  sent,
  failed,
  cancelled,
}

class KindleSendJob extends ChangeNotifier {
  KindleSendJob({
    required this.title,
    this.author,
    required this.mail,
    required this.settings,
    required this.openDocument,
    this.cover,
  }) : options = settings.options;

  final String title;
  final String? author;
  final KindleMail mail;
  final KindleMailSettings settings;
  final Future<ComicDocument> Function(CancellationToken) openDocument;
  final Future<Uint8List?> Function()? cover;
  KindleOptions options;
  KindleSendStage stage = KindleSendStage.ready;
  int page = 0, total = 0, bytes = 0;
  Duration conversionTime = Duration.zero, sendTime = Duration.zero;
  String? error;
  CancellationController? _cancellation;
  bool _disposed = false, _optimizing = false;

  bool get running =>
      stage == KindleSendStage.opening ||
      stage == KindleSendStage.converting ||
      stage == KindleSendStage.sending;
  bool get canCancel =>
      _cancellation?.token.isCancelled == false &&
      (stage == KindleSendStage.opening || stage == KindleSendStage.converting);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void cancel() {
    if (!canCancel) return;
    _cancellation?.cancel();
    _changed();
  }

  Future<void> run() async {
    if (running || stage == KindleSendStage.sent) return;
    final cancellation = CancellationController();
    _cancellation = cancellation;
    stage = KindleSendStage.opening;
    error = null;
    _optimizing = false;
    page = total = bytes = 0;
    conversionTime = sendTime = Duration.zero;
    _changed();
    Directory? workspace;
    final timer = Stopwatch()..start();
    try {
      workspace = await Directory.systemTemp.createTemp('manjian-kindle-');
      final fileName = title
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\x7f]'), '_')
          .runes
          .take(54)
          .map(String.fromCharCode)
          .join()
          .trim();
      final epub = File(
        '${workspace.path}/${fileName.isEmpty ? '漫画' : fileName}.epub',
      );
      cancellation.token.throwIfCancelled();
      final document = await openDocument(cancellation.token);
      try {
        final override = await cover?.call();
        bytes = await writeKindleEpub(
          document: document,
          output: epub,
          title: title,
          author: author,
          byteLimit: settings.attachmentBudget,
          cancellation: cancellation.token,
          options: options,
          coverOverride: override,
          onOptimizing: () => _optimizing = true,
          onPage: (page, total) {
            stage = KindleSendStage.converting;
            this.page = page;
            this.total = total;
            _changed();
          },
        );
      } finally {
        await document.close();
      }
      cancellation.token.throwIfCancelled();
      conversionTime = timer.elapsed;
      stage = KindleSendStage.sending;
      timer.reset();
      _changed();
      await mail.send(settings, epub, title);
      sendTime = timer.elapsed;
      stage = KindleSendStage.sent;
    } catch (failure) {
      final wasSending = stage == KindleSendStage.sending;
      if (wasSending) sendTime = timer.elapsed;
      if (cancellation.token.isCancelled) {
        stage = KindleSendStage.cancelled;
      } else {
        stage = KindleSendStage.failed;
        error = switch (failure) {
          KindleEpubException(:final message) => message,
          KindleMailException(:final message) => message,
          _ =>
            wasSending ? '发送未能确认，请先检查 QQ 邮箱发件箱。' : '无法读取或转换这本漫画，请检查文件来源与可用空间。',
        };
      }
    } finally {
      try {
        if (workspace != null) await workspace.delete(recursive: true);
      } on FileSystemException {
        // Keep the SMTP outcome, especially after the server accepted the mail.
      }
      _cancellation = null;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (canCancel) _cancellation?.cancel();
    super.dispose();
  }

  String get status => switch (stage) {
    KindleSendStage.ready => '准备发送',
    KindleSendStage.opening => canCancel ? '正在打开漫画' : '正在取消',
    KindleSendStage.converting =>
      !canCancel
          ? '正在取消'
          : _optimizing
          ? '正在压缩以适配附件上限 $page / $total'
          : '正在转换 $page / $total',
    KindleSendStage.sending => '正在通过 QQ 邮箱发送',
    KindleSendStage.sent => 'QQ 邮箱已接受邮件',
    KindleSendStage.failed => '发送失败',
    KindleSendStage.cancelled => '已取消转换',
  };
}

Future<void> showKindleSendDialog(
  BuildContext context,
  KindleSendJob job, {
  required VoidCallback onSend,
}) => showDialog<void>(
  context: context,
  builder: (context) => _KindleSendDialog(job: job, onSend: onSend),
);

class _KindleSendDialog extends StatefulWidget {
  const _KindleSendDialog({required this.job, required this.onSend});

  final KindleSendJob job;
  final VoidCallback onSend;

  @override
  State<_KindleSendDialog> createState() => _KindleSendDialogState();
}

class _KindleSendDialogState extends State<_KindleSendDialog> {
  KindleSendJob get job => widget.job;

  void _select({KindleSize? size, KindleSpread? spread, KindleCover? cover}) {
    setState(() {
      final options = job.options;
      job.options = KindleOptions(
        size: size ?? options.size,
        spread: spread ?? options.spread,
        cover: cover ?? options.cover,
      );
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: job,
    builder: (context, _) {
      final palette = CNPalette.of(context);
      final ready = job.stage == KindleSendStage.ready;
      return CNDialog(
        title: const Text('发送到 Kindle'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Row(
                spacing: 12,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.sidebar,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Icon(
                        CupertinoIcons.book,
                        size: 20,
                        color: palette.accent,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Text(
                          job.title,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Text(
                          job.settings.recipient,
                          style: TextStyle(color: palette.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (ready) ...[
                _choice(
                  '页面尺寸',
                  job.options.size,
                  KindleSize.values,
                  (v) => v.display,
                  (v) => _select(size: v),
                ),
                _choice(
                  '横向双页',
                  job.options.spread,
                  KindleSpread.values,
                  (v) => v.label,
                  (v) => _select(spread: v),
                ),
                if (job.options.spread == KindleSpread.both)
                  Text(
                    '识别到画面跨过中缝时，会在拆页后附上完整图。',
                    style: TextStyle(color: palette.textSecondary),
                  ),
                _choice(
                  '封面',
                  job.options.cover,
                  KindleCover.values,
                  (v) => v.label,
                  (v) => _select(cover: v),
                ),
                Text(
                  'EPUB 上限 ${(job.settings.attachmentBudget / 1000000).toStringAsFixed(1)} MB',
                  style: TextStyle(color: palette.textSecondary),
                ),
              ] else ...[
                Text(job.status, style: Theme.of(context).textTheme.titleSmall),
                if (job.running)
                  LinearProgressIndicator(
                    value:
                        job.stage == KindleSendStage.converting && job.total > 0
                        ? job.page / job.total
                        : null,
                  ),
                if (job.stage == KindleSendStage.sent)
                  Text(
                    '${(job.bytes / 1000000).toStringAsFixed(1)} MB EPUB  ·  '
                    '转换 ${job.conversionTime.inSeconds} 秒  ·  发送 ${job.sendTime.inSeconds} 秒',
                    style: TextStyle(color: palette.textSecondary),
                  ),
                if (job.error case final error?)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              job.running
                  ? '在后台继续'
                  : ready
                  ? '取消'
                  : '关闭',
            ),
          ),
          if (job.canCancel)
            TextButton(onPressed: job.cancel, child: const Text('取消转换')),
          if (ready)
            FilledButton(onPressed: widget.onSend, child: const Text('转换并发送')),
        ],
      );
    },
  );

  Widget _choice<T>(
    String label,
    T value,
    List<T> values,
    String Function(T) display,
    ValueChanged<T> change,
  ) => Row(
    spacing: 12,
    children: [
      SizedBox(width: 66, child: Text(label)),
      Expanded(
        child: DropdownButton<T>(
          isExpanded: true,
          value: value,
          items: [
            for (final option in values)
              DropdownMenuItem(
                value: option,
                child: Text(display(option), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (option) {
            if (option != null) change(option);
          },
        ),
      ),
    ],
  );
}
