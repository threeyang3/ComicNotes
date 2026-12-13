import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'cbr_conversion.dart';

/// File tools do not create library records or replace a registered source.
Future<void> showLocalCopyDialog(BuildContext context, {required bool cbr}) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LocalCopyDialog(cbr: cbr),
    );

class _LocalCopyDialog extends StatefulWidget {
  const _LocalCopyDialog({required this.cbr});
  final bool cbr;
  @override
  State<_LocalCopyDialog> createState() => _LocalCopyState();
}

class _LocalCopyState extends State<_LocalCopyDialog> {
  final _fields = <String, TextEditingController>{
    for (final key in ['title', 'author', 'publisher', 'description'])
      key: TextEditingController(),
  };
  Map<String, String> _before = const {};
  bool _busy = false;
  String? _path, _output, _error;

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _changes => {
    for (final item in _fields.entries)
      if (item.value.text.trim() != (_before[item.key] ?? ''))
        item.key: item.value.text.trim(),
  };

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on ComicDocumentException catch (e) {
      _error = e.message;
    } on FileSystemException {
      _error = tr('请检查文件读写权限、剩余空间和输出目录中是否已有同名文件。');
    } on FormatException catch (e) {
      _error = e.message;
    } on StateError catch (e) {
      _error = e.message;
    } catch (_) {
      _error = tr('无法安全生成新副本，请检查文件格式。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select() => _run(() async {
    final file = await openFile(
      acceptedTypeGroups: [
        if (widget.cbr)
          const XTypeGroup(label: 'CBR', extensions: ['cbr'])
        else
          const XTypeGroup(label: 'Kindle', extensions: ['mobi', 'azw3']),
      ],
    );
    if (file == null || !mounted) return;
    _path = null;
    _output = null;
    if (!widget.cbr) {
      _before = await readKindleMetadata(file.path);
      if (!mounted) return;
      for (final item in _fields.entries) {
        item.value.text = _before[item.key] ?? '';
      }
    }
    _path = file.path;
  });

  String get _name {
    final path = _path!;
    final stem = String.fromCharCodes(
      p.basenameWithoutExtension(path).runes.take(54),
    );
    return widget.cbr ? '$stem.cbz' : '$stem-edited${p.extension(path)}';
  }

  Future<void> _save() => _run(() async {
    final folder = await getDirectoryPath(confirmButtonText: tr('选择输出文件夹'));
    if (folder == null || !mounted) return;
    final destination = p.join(folder, _name);
    if (await FileSystemEntity.type(destination, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError(tr('已有同名文件，请选择其他输出文件夹。'));
    }
    if (widget.cbr) {
      await convertCbrToCbz(_path!, destination);
    } else {
      await writeKindleMetadataCopy(
        _path!,
        destination,
        _changes,
        expectedDigest: _before['sha256']!,
      );
    }
    _output = destination;
  });

  @override
  Widget build(BuildContext context) {
    final changes = _changes;
    final cleared = !widget.cbr && changes.values.any((text) => text.isEmpty);
    final labels = {
      'title': tr('书名'),
      'author': tr('作者'),
      'publisher': tr('出版社'),
      'description': tr('简介'),
    };
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        title: Text(widget.cbr ? tr('CBR 转为 CBZ') : tr('编辑 Kindle 书目')),
        content: SizedBox(
          width: 490,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.cbr
                    ? tr('仅转换本地未加密的 CBR。保留原件，完成后可将新 CBZ 导入书库。')
                    : tr('选择未加密的 MOBI 或 AZW3，修改后另存为同格式副本。混合版本和无法校验的文件会停止写入。'),
              ),
              const SizedBox(height: 12),
              if (_output == null)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _select,
                  icon: const Icon(CupertinoIcons.folder, size: 17),
                  label: Text(_path == null ? tr('选择文件…') : tr('重新选择…')),
                ),
              if (_path != null && _output == null) ...[
                const SizedBox(height: 10),
                Text(
                  p.basename(_path!),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (!widget.cbr)
                  for (final entry in _fields.entries)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: TextField(
                        enabled: !_busy,
                        controller: entry.value,
                        decoration: InputDecoration(
                          labelText: labels[entry.key],
                        ),
                        minLines: entry.key == 'description' ? 3 : 1,
                        maxLines: entry.key == 'description' ? 6 : 1,
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                const SizedBox(height: 12),
                Text(trf('副本文件名为 {name}', {'name': _name})),
              ],
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (cleared || _error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error ?? tr('Kindle 书目暂不支持清空已有字段。'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_output != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(
                    trf('已核验并保存到 {path}', {'path': _output!}),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(_output == null ? tr('取消') : tr('完成')),
          ),
          if (_output == null && _path != null)
            FilledButton(
              onPressed: _busy || cleared || (!widget.cbr && changes.isEmpty)
                  ? null
                  : _save,
              child: Text(tr('选择输出文件夹并保存…')),
            ),
        ],
      ),
    );
  }
}
