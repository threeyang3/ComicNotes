import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'kindle_epub.dart';
import 'kindle_mail.dart';
import 'kindle_options.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<void> showKindleSettings(
  KindleMail mail, {
  bool parentSettings = false,
  BuildContext? context,
}) async {
  KindleMailSettings? saved;
  try {
    saved = await mail.read();
  } catch (_) {
    throw PlatformException(
      code: 'kindle_keychain',
      message: Platform.isWindows
          ? tr('无法读取 Windows 本机凭据中的 Kindle 发件设置。')
          : tr('无法读取本机钥匙串中的 Kindle 发件设置。'),
    );
  }
  if (Platform.isWindows) {
    if (context == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _WindowsKindleSettings(mail: mail, saved: saved),
    );
    return;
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
        'label': tr(
          '在 QQ 邮箱网页版的设置中开启 IMAP/SMTP 服务并生成授权码。请同时在 Amazon 的个人文档设置中认可此发件地址。',
        ),
      },
      button('qq', tr('打开 QQ 邮箱网页版')),
      field(
        'sender',
        tr('QQ 发件邮箱'),
        saved?.sender ?? '',
        placeholder: 'example@qq.com',
      ),
      field(
        'recipient',
        tr('Kindle 收件邮箱'),
        saved?.recipient ?? '',
        placeholder: 'example@kindle.com',
      ),
      field(
        'authorizationCode',
        tr('QQ 邮箱 SMTP 授权码'),
        '',
        secret: true,
        placeholder: saved == null ? tr('粘贴 QQ 邮箱生成的授权码') : tr('已保存在钥匙串，留空沿用'),
      ),
      field(
        'messageLimitMb',
        tr('邮件大小上限（MB，含附件编码）'),
        (saved?.messageLimitMb ?? 25).toString(),
      ),
      {'type': 'heading', 'label': tr('转换与发送')},
      for (final (id, label, choices) in [
        (
          'size',
          tr('页面尺寸'),
          {for (final size in KindleSize.values) size.name: size.display},
        ),
        (
          'spread',
          tr('横向双页'),
          {for (final spread in KindleSpread.values) spread.name: spread.label},
        ),
        (
          'cover',
          tr('封面'),
          {for (final cover in KindleCover.values) cover.name: cover.label},
        ),
        (
          'delivery',
          tr('发送方式'),
          {'dialog': tr('发送前确认'), 'background': tr('后台静默发送')},
        ),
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
          button('save', tr('保存设置'), submits: true),
          button('check', tr('测试并保存'), submits: true),
          if (saved != null) button('remove', tr('清除发件设置')),
        ],
      },
      if (feedback.isNotEmpty) {'label': feedback, 'busy': busy},
    ];
  }

  panel = CNNativePanel(
    title: tr('发送到 Kindle'),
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
        feedback = tr('请在浏览器打开 https://mail.qq.com/');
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
          feedback = tr('已清除本机发件设置。');
        } else if (id == 'save' || id == 'check') {
          final draft = KindleMailSettings.fromFields({
            ...values,
            ...options.toFields(),
          }, saved: saved);
          if (id == 'check') {
            feedback = tr('正在连接 QQ 邮箱…');
            await panel.update(form());
            await mail.check(draft);
          }
          await mail.save(draft);
          saved = draft;
          feedback = id == 'check' ? tr('QQ 邮箱授权成功，已保存。') : tr('已保存到本机钥匙串。');
        }
      } on KindleMailException catch (error) {
        feedback = error.message;
      } catch (_) {
        feedback = tr('操作未完成，请检查本机钥匙串权限后重试。');
      } finally {
        busy = false;
        await panel.update(form());
      }
    },
  );
  await panel.show();
}

class _WindowsKindleSettings extends StatefulWidget {
  const _WindowsKindleSettings({required this.mail, required this.saved});

  final KindleMail mail;
  final KindleMailSettings? saved;

  @override
  State<_WindowsKindleSettings> createState() => _WindowsKindleSettingsState();
}

enum _KindleSettingsAction { save, test, remove }

class _WindowsKindleSettingsState extends State<_WindowsKindleSettings> {
  late var _saved = widget.saved;
  late var _options = _saved?.options ?? const KindleOptions();
  late final _sender = TextEditingController(text: _saved?.sender);
  late final _recipient = TextEditingController(text: _saved?.recipient);
  final _authorizationCode = TextEditingController();
  late final _limit = TextEditingController(
    text: (_saved?.messageLimitMb ?? 25).toString(),
  );
  var _feedback = '';
  var _error = false;
  var _busy = false;

  Future<void> _openQqMail() async {
    try {
      final opened = await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<bool>('openQQMail');
      if (opened == true) return;
    } catch (_) {
      // Leave the address available for manual opening.
    }
    if (mounted) {
      setState(() {
        _feedback = tr('请在浏览器打开 https://mail.qq.com/');
        _error = false;
      });
    }
  }

  Future<void> _submit(_KindleSettingsAction action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = false;
      _feedback = action == _KindleSettingsAction.test ? tr('正在连接 QQ 邮箱…') : '';
    });
    try {
      if (action == _KindleSettingsAction.remove) {
        await widget.mail.remove();
        if (!mounted) return;
        _sender.clear();
        _recipient.clear();
        _authorizationCode.clear();
        _limit.text = '25';
        setState(() {
          _saved = null;
          _options = const KindleOptions();
          _feedback = tr('已清除本机发件设置。');
        });
        return;
      }
      final draft = KindleMailSettings.fromFields({
        'sender': _sender.text,
        'recipient': _recipient.text,
        'authorizationCode': _authorizationCode.text,
        'messageLimitMb': _limit.text,
        ..._options.toFields(),
      }, saved: _saved);
      if (action == _KindleSettingsAction.test) {
        await widget.mail.check(draft);
      }
      await widget.mail.save(draft);
      if (!mounted) return;
      _authorizationCode.clear();
      setState(() {
        _saved = draft;
        _feedback = action == _KindleSettingsAction.test
            ? tr('QQ 邮箱授权成功，已保存。')
            : tr('已加密保存到本机。');
      });
    } on KindleMailException catch (failure) {
      _showError(failure.message);
    } catch (_) {
      _showError(tr('操作未完成，请检查 Windows 用户凭据后重试。'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _error = true;
      _feedback = message;
    });
  }

  @override
  void dispose() {
    _sender.dispose();
    _recipient.dispose();
    _authorizationCode.dispose();
    _limit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: CNDialog(
      title: Text(tr('发送到 Kindle')),
      content: SizedBox(
        width: 500,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              tr(
                '在 QQ 邮箱网页版开启 IMAP/SMTP 服务并生成授权码。'
                '在 Amazon 的个人文档设置中认可此发件地址。',
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : _openQqMail,
                icon: const CNSystemSymbol(
                  'arrow.up.right.square',
                  fallback: CupertinoIcons.arrow_up_right_square,
                  size: 16,
                ),
                label: Text(tr('打开 QQ 邮箱网页版')),
              ),
            ),
            _field(_sender, tr('QQ 发件邮箱'), hint: 'example@qq.com'),
            _field(_recipient, tr('Kindle 收件邮箱'), hint: 'example@kindle.com'),
            _field(
              _authorizationCode,
              tr('QQ 邮箱 SMTP 授权码'),
              hint: _saved == null ? tr('粘贴 QQ 邮箱生成的授权码') : tr('留空沿用已保存的授权码'),
              secret: true,
            ),
            _field(_limit, tr('邮件大小上限（MB，含附件编码）'), numeric: true),
            _choice(
              tr('页面尺寸'),
              'size',
              _options.size,
              KindleSize.values,
              (size) => size.display,
              (size) => size.name,
            ),
            _choice(
              tr('横向双页'),
              'spread',
              _options.spread,
              KindleSpread.values,
              (spread) => spread.label,
              (spread) => spread.name,
            ),
            _choice(
              tr('封面'),
              'cover',
              _options.cover,
              KindleCover.values,
              (cover) => cover.label,
              (cover) => cover.name,
            ),
            _choice(
              tr('发送方式'),
              'delivery',
              _options.background,
              const [false, true],
              (background) => background ? tr('后台静默发送') : tr('发送前确认'),
              (background) => background ? 'background' : 'dialog',
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_feedback.isNotEmpty)
              Text(
                _feedback,
                style: TextStyle(
                  color: _error
                      ? Theme.of(context).colorScheme.error
                      : CNPalette.of(context).textSecondary,
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (_saved != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => _submit(_KindleSettingsAction.remove),
            child: Text(tr('清除发件设置')),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(tr('关闭')),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => _submit(_KindleSettingsAction.test),
          child: Text(tr('测试并保存')),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _submit(_KindleSettingsAction.save),
          child: Text(tr('保存设置')),
        ),
      ],
    ),
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    bool secret = false,
    bool numeric = false,
  }) => TextField(
    controller: controller,
    enabled: !_busy,
    obscureText: secret,
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: numeric ? TextInputType.number : TextInputType.emailAddress,
    decoration: InputDecoration(labelText: label, hintText: hint),
  );

  Widget _choice<T>(
    String label,
    String key,
    T value,
    List<T> values,
    String Function(T) display,
    String Function(T) encode,
  ) => CNDropdownButtonFormField<T>(
    key: ValueKey((key, value)),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final item in values)
        DropdownMenuItem(value: item, child: Text(display(item))),
    ],
    onChanged: _busy
        ? null
        : (item) {
            if (item == null) return;
            setState(() {
              _options = KindleOptions.fromFields({
                key: encode(item),
              }, defaults: _options);
            });
          },
  );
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
        trf('{path}/{fileName}.epub', {
          'path': workspace.path,
          'fileName': fileName.isEmpty ? tr('漫画') : fileName,
        }),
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
            wasSending
                ? tr('发送未能确认，请先检查 QQ 邮箱发件箱。')
                : tr('无法读取或转换这本漫画，请检查文件来源与可用空间。'),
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
    KindleSendStage.ready => tr('准备发送'),
    KindleSendStage.opening => canCancel ? tr('正在打开漫画') : tr('正在取消'),
    KindleSendStage.converting =>
      !canCancel
          ? tr('正在取消')
          : _optimizing
          ? trf('正在压缩以适配附件上限 {page} / {total}', {'page': page, 'total': total})
          : trf('正在转换 {page} / {total}', {'page': page, 'total': total}),
    KindleSendStage.sending => tr('正在通过 QQ 邮箱发送'),
    KindleSendStage.sent => tr('QQ 邮箱已接受邮件'),
    KindleSendStage.failed => tr('发送失败'),
    KindleSendStage.cancelled => tr('已取消转换'),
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
        title: Text(tr('发送到 Kindle')),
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
                  tr('页面尺寸'),
                  job.options.size,
                  KindleSize.values,
                  (v) => v.display,
                  (v) => _select(size: v),
                ),
                _choice(
                  tr('横向双页'),
                  job.options.spread,
                  KindleSpread.values,
                  (v) => v.label,
                  (v) => _select(spread: v),
                ),
                if (job.options.spread == KindleSpread.both)
                  Text(
                    tr('识别到画面跨过中缝时，会在拆页后附上完整图。'),
                    style: TextStyle(color: palette.textSecondary),
                  ),
                _choice(
                  tr('封面'),
                  job.options.cover,
                  KindleCover.values,
                  (v) => v.label,
                  (v) => _select(cover: v),
                ),
                Text(
                  trf('EPUB 上限 {toStringAsFixed} MB', {
                    'toStringAsFixed': (job.settings.attachmentBudget / 1000000)
                        .toStringAsFixed(1),
                  }),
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
                    trf(
                      '{toStringAsFixed} MB EPUB  ·  转换 {inSeconds} 秒  ·  发送 {inSeconds2} 秒',
                      {
                        'toStringAsFixed': (job.bytes / 1000000)
                            .toStringAsFixed(1),
                        'inSeconds': job.conversionTime.inSeconds,
                        'inSeconds2': job.sendTime.inSeconds,
                      },
                    ),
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
                  ? tr('在后台继续')
                  : ready
                  ? tr('取消')
                  : tr('关闭'),
            ),
          ),
          if (job.canCancel)
            TextButton(onPressed: job.cancel, child: Text(tr('取消转换'))),
          if (ready)
            FilledButton(onPressed: widget.onSend, child: Text(tr('转换并发送'))),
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
        child: CNDropdownButton<T>(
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
