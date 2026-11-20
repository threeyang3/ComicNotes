import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _title = '漫画文件的默认打开方式';
const _help = '选择需要交给漫笺打开的格式。系统可能会要求确认；其他格式保持原来的打开方式。';
const _formats = [
  ('cbz', 'CBZ 漫画'),
  ('epub', 'EPUB（漫笺用于图片漫画）'),
  ('mobi', 'MOBI 6 图片漫画'),
  ('pdf', 'PDF'),
];
const _channel = MethodChannel('comicnotes/file-access');

Future<String> _setDefault(String extension) async {
  try {
    await _channel.invokeMethod<void>('setDefault', extension);
    return '已将 .$extension 文件的默认打开方式设为漫笺。';
  } on PlatformException catch (error) {
    return error.message ?? '系统未更改默认打开方式。';
  } on MissingPluginException {
    return '在 Finder 中选择“显示简介 → 打开方式”，选择漫笺并点“全部更改”。';
  }
}

Future<void> showFileAssociations(
  BuildContext context, {
  bool parentSettings = false,
}) async {
  if (parentSettings && CNNativeForms.available) {
    String? busy, message;
    List<Map<String, Object?>> items() => [
      {'label': _help},
      for (final (extension, label) in _formats)
        {
          'type': 'button',
          'id': extension,
          'label': busy == extension ? '正在设置 $label…' : '将漫笺设为 $label 的默认应用',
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
    builder: (context) => Theme.of(context).platform == TargetPlatform.iOS
        ? const _IPadOpenFiles()
        : const _FileAssociations(),
  );
}

class _IPadOpenFiles extends StatelessWidget {
  const _IPadOpenFiles();

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('在 iPad 上打开漫画'),
    content: const SizedBox(
      width: 460,
      child: Text(
        '在「文件」中长按 CBZ、PDF、图片 EPUB 或 MOBI，选择「共享 → 漫笺」。'
        '也可以在漫笺的「＋」菜单导入文件或文件夹。'
        '导入时可选择复制到漫笺，或在文件提供器允许时直接读取原文件。',
      ),
    ),
    actions: [
      CNDialogAction.primary(
        onPressed: () => Navigator.pop(context),
        child: const Text('完成'),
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
    title: const Text(_title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(_help),
        for (final (extension, label) in _formats)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            trailing: TextButton(
              onPressed: _busy == null ? () => _set(extension) : null,
              child: Text(_busy == extension ? '正在设置…' : '设为默认'),
            ),
          ),
        if (_message != null) Text(_message!),
      ],
    ),
    actions: [
      CNDialogAction.primary(
        autofocus: true,
        onPressed: _busy == null ? () => Navigator.pop(context) : null,
        child: const Text('完成'),
      ),
    ],
  );
}
