import 'package:flutter/material.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'import_title.dart';

String? fileEdition(LibraryEntry entry) => entry.editionIsManual
    ? entry.edition
    : entry.edition ??
          ImportTitle.parse(
            entry.document.title ?? entry.publication.title,
          ).edition;

Future<bool> editDocumentEdition(
  BuildContext context,
  LibraryCatalog catalog,
  LibraryEntry entry,
) async {
  const presets = ['未指定', '台版', '日版', '港版', '彩版', '黑白版', '简体版', '繁体版', '自定义'];
  final current = fileEdition(entry);
  var preset = current == null
      ? '未指定'
      : presets.contains(current)
      ? current
      : '自定义';
  var custom = current ?? '';
  if (CNNativeForms.available) {
    final values = await CNNativeForms.show(
      title: '设置文件版本',
      message: entry.document.title ?? entry.publication.title,
      fields: [
        {
          'id': 'preset',
          'label': '版本',
          'value': preset,
          'options': [
            for (final p in presets) {'value': p, 'label': p},
          ],
        },
        {'id': 'custom', 'label': '自定义 / 组合（例：台版 · 彩版）', 'value': custom},
      ],
    );
    if (values == null || !context.mounted) return false;
    preset = values['preset'] as String;
    custom = values['custom'] as String;
  } else {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('设置文件版本'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: preset,
                decoration: const InputDecoration(labelText: '版本'),
                items: [
                  for (final p in presets)
                    DropdownMenuItem(value: p, child: Text(p)),
                ],
                onChanged: (v) => preset = v ?? '未指定',
              ),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: custom,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: '自定义 / 组合（例：台版 · 彩版）',
                ),
                onChanged: (v) => custom = v,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != true || !context.mounted) return false;
  }
  try {
    catalog.saveDocumentEdition(
      entry.document.id,
      preset == '未指定'
          ? null
          : preset == '自定义'
          ? custom
          : preset,
    );
    return true;
  } on ArgumentError catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message.toString())));
    }
    return false;
  }
}
