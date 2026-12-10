import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

String get _title => tr('漫画文件的默认打开方式');
String get androidFileOpeningTitle => tr('在 Android 上打开漫画');
String get _help => tr('选择需要交给漫笺打开的格式。系统可能会要求确认；其他格式保持原来的打开方式。');
List<(String, String)> get _formats => [
  ('cbz', tr('CBZ 漫画')),
  ('epub', tr('EPUB（图片漫画与可重排文字）')),
  ('mobi', tr('MOBI 6 图片漫画')),
  ('pdf', 'PDF'),
];
const _channel = MethodChannel('comicnotes/file-access');

Future<String> _setDefault(String extension) async {
  try {
    await _channel.invokeMethod<void>('setDefault', extension);
    return trf('已将 .{extension} 文件的默认打开方式设为漫笺。', {'extension': extension});
  } on PlatformException catch (error) {
    return error.message ?? tr('系统未更改默认打开方式。');
  } on MissingPluginException {
    return tr('在 Finder 中选择“显示简介 → 打开方式”，选择漫笺并点“全部更改”。');
  }
}

Future<void> showFileAssociations(
  BuildContext context, {
  bool parentSettings = false,
  bool phone = false,
}) async {
  if (parentSettings && CNNativeForms.available) {
    String? busy, message;
    List<Map<String, Object?>> items() => [
      {'label': _help},
      for (final (extension, label) in _formats)
        {
          'type': 'button',
          'id': extension,
          'label': busy == extension
              ? trf('正在设置 {label}…', {'label': label})
              : trf('将漫笺设为 {label} 的默认应用', {'label': label}),
          'enabled': busy == null,
        },
      if (message != null) {'label': message},
    ];
    late final CNNativePanel panel;
    panel = CNNativePanel(
      title: _title,
      items: items(),
      parentSettings: true,
      onAction: (id, _) async {
        if (busy != null || !_formats.any((format) => format.$1 == id)) return;
        busy = id;
        message = null;
        await panel.update(items());
        message = await _setDefault(id);
        busy = null;
        await panel.update(items());
      },
    );
    await panel.show();
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (context) => switch (Theme.of(context).platform) {
      TargetPlatform.android when CNTheme.usesTouchLayout(context) =>
        _MobileOpenFiles(
          title: androidFileOpeningTitle,
          instructions: tr(
            '在文件管理器中选择 CBZ、PDF、EPUB 或 MOBI，使用「打开方式 → 漫笺」。'
            '如果文件管理器将 CBZ 识别为普通 ZIP，请回到漫笺，选择「导入漫画 → 导入本地文件…」。',
          ),
        ),
      TargetPlatform.iOS => _MobileOpenFiles(
        title: phone ? tr('在 iPhone 上打开漫画') : tr('在 iPad 上打开漫画'),
        instructions: phone
            ? tr(
                '在「文件」中长按 CBZ、PDF、EPUB 或 MOBI，选择「共享 → 漫笺」。'
                '也可以从书库的「＋」菜单导入文件或文件夹。'
                '导入时可选择复制到漫笺，或在文件提供器允许时保留原文件引用。',
              )
            : tr(
                '在「文件」中长按 CBZ、PDF、EPUB 或 MOBI，选择「共享 → 漫笺」。'
                '也可以在漫笺的「＋」菜单导入文件或文件夹。'
                '导入时可选择复制到漫笺，或在文件提供器允许时保留原文件引用。',
              ),
      ),
      TargetPlatform.windows => const _WindowsOpenFiles(),
      _ => const _FileAssociations(),
    },
  );
}

class _WindowsOpenFiles extends StatefulWidget {
  const _WindowsOpenFiles();

  @override
  State<_WindowsOpenFiles> createState() => _WindowsOpenFilesState();
}

class _WindowsOpenFilesState extends State<_WindowsOpenFiles> {
  String? _result;

  Future<void> _registerNoteLinks() async {
    const platform = OptionalMethodChannel('comicnotes/platform');
    var registered = false;
    try {
      registered =
          await platform.invokeMethod<bool>('registerNoteLinks') == true;
    } on PlatformException {
      registered = false;
    }
    if (!mounted) return;
    setState(() => _result = registered ? tr('已启用笔记回源链接。') : tr('无法启用笔记回源链接。'));
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(_title),
    content: SizedBox(
      width: 460,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Text(
            tr(
              '在文件资源管理器中右键单击 CBZ、PDF、EPUB 或 MOBI 文件，选择“打开方式 → 选择其他应用”。'
              '选择漫笺或浏览到当前 manjian.exe，然后选择“始终”。',
            ),
          ),
          Text(tr('启用笔记回源链接后，可以从导出的 Markdown、HTML 或 Eagle 打开漫笺中的原页。')),
          TextButton(
            onPressed: _registerNoteLinks,
            child: Text(tr('启用笔记回源链接')),
          ),
          if (_result case final result?) Text(result),
        ],
      ),
    ),
    actions: [
      CNDialogAction.primary(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('完成')),
      ),
    ],
  );
}

class _MobileOpenFiles extends StatelessWidget {
  const _MobileOpenFiles({required this.title, required this.instructions});

  final String title, instructions;

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(title),
    content: SizedBox(width: 460, child: Text(instructions)),
    actions: [
      CNDialogAction.primary(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('完成')),
      ),
    ],
  );
}

class _FileAssociations extends StatefulWidget {
  const _FileAssociations();
  @override
  State<_FileAssociations> createState() => _FileAssociationsState();
}

class _FileAssociationsState extends State<_FileAssociations> {
  String? _busy, _message;
  Future<void> _set(String extension) async {
    setState(() {
      _busy = extension;
      _message = null;
    });
    final message = await _setDefault(extension);
    if (mounted) {
      setState(() {
        _message = message;
        _busy = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(_title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_help),
        for (final (extension, label) in _formats)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            trailing: TextButton(
              onPressed: _busy == null ? () => _set(extension) : null,
              child: Text(_busy == extension ? tr('正在设置…') : tr('设为默认')),
            ),
          ),
        if (_message != null) Text(_message!),
      ],
    ),
    actions: [
      CNDialogAction.primary(
        autofocus: true,
        onPressed: _busy == null ? () => Navigator.pop(context) : null,
        child: Text(tr('完成')),
      ),
    ],
  );
}
