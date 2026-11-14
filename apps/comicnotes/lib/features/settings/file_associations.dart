import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> showFileAssociations(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _FileAssociations(),
);

class _FileAssociations extends StatefulWidget {
  const _FileAssociations();
  @override
  State<_FileAssociations> createState() => _FileAssociationsState();
}

class _FileAssociationsState extends State<_FileAssociations> {
  static const _channel = MethodChannel('comicnotes/file-access');
  String? _busy, _message;
  Future<void> _set(String extension) async {
    setState(() {
      _busy = extension;
      _message = null;
    });
    try {
      await _channel.invokeMethod<void>('setDefault', extension);
      if (mounted) setState(() => _message = '已将 .$extension 文件的默认打开方式设为漫笺。');
    } on PlatformException catch (error) {
      if (mounted) setState(() => _message = error.message ?? '系统未更改默认打开方式。');
    } on MissingPluginException {
      if (mounted) {
        setState(
          () => _message = '在 Finder 中选中漫画，打开“显示简介 → 打开方式”，选择漫笺并点“全部更改”。',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('漫画文件的默认打开方式'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('选择需要交给漫笺打开的格式。系统可能会要求确认；其他格式保持原来的打开方式。'),
        for (final (extension, label) in [
          ('cbz', 'CBZ 漫画'),
          ('epub', 'EPUB（漫笺用于图片漫画）'),
          ('mobi', 'MOBI 6 图片漫画'),
          ('pdf', 'PDF'),
        ])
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
