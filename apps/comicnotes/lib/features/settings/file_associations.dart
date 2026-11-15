import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> showFileAssociations(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => Theme.of(context).platform == TargetPlatform.iOS
      ? const _IPadOpenFiles()
      : const _FileAssociations(),
);

class _IPadOpenFiles extends StatelessWidget {
  const _IPadOpenFiles();

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('在 iPad 上打开漫画'),
    content: const SizedBox(
      width: 460,
      child: Text(
        '在“文件”中长按 CBZ、图片 EPUB 或 MOBI，选择“共享 → 漫笺预览”；'
        '也可以使用漫笺顶栏的“＋”导入文件或文件夹。'
        '导入后，原件和应用内的可读副本各自保留。',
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
