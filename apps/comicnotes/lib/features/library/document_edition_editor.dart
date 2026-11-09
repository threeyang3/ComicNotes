import 'package:flutter/material.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'import_title.dart';

String? fileEdition(LibraryEntry entry) => entry.editionIsManual
    ? entry.edition
    : entry.edition ??
          ImportTitle.parse(
            entry.document.title ?? entry.publication.title,
          ).edition;

Future<({String? edition})?> chooseDocumentEdition(
  BuildContext context, {
  required String title,
  required String message,
  String? current,
  bool requireChoice = false,
}) async {
  const presets = [
    '未指定',
    '台版',
    '日版',
    '港版',
    '彩版',
    '黑白版',
    '简体版',
    '繁体版',
    '连载版',
    '民间版',
    '自定义',
  ];
  var preset = requireChoice
      ? ''
      : current == null
      ? '未指定'
      : presets.contains(current)
      ? current
      : '自定义';
  var custom = current ?? '';
  if (CNNativeForms.available) {
    final values = await CNNativeForms.show(
      title: title,
      message: message,
      fields: [
        {
          'id': 'preset',
          'label': '版本',
          'value': preset,
          'required': requireChoice,
          'options': [
            if (requireChoice) {'value': '', 'label': '请选择版本'},
            for (final p in presets) {'value': p, 'label': p},
          ],
        },
        {'id': 'custom', 'label': '自定义 / 组合（例：台版 · 彩版）', 'value': custom},
      ],
    );
    if (values == null || !context.mounted) return null;
    preset = values['preset'] as String;
    custom = values['custom'] as String;
  } else {
    final form = GlobalKey<FormState>();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (requireChoice) ...[
                  Text(message),
                  const SizedBox(height: 16),
                ],
                CNDropdownButtonFormField<String>(
                  initialValue: preset,
                  decoration: const InputDecoration(labelText: '版本'),
                  items: [
                    if (requireChoice)
                      const DropdownMenuItem(value: '', child: Text('请选择版本')),
                    for (final p in presets)
                      DropdownMenuItem(value: p, child: Text(p)),
                  ],
                  validator: (value) => value == '' ? '请选择版本' : null,
                  onChanged: (value) => preset = value ?? '',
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
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != true || !context.mounted) return null;
  }
  if (preset.isEmpty) return null;
  if (requireChoice && preset == '自定义') {
    try {
      if (normalizeDocumentEdition(custom) == null) {
        throw ArgumentError('请输入自定义版本');
      }
    } on ArgumentError catch (error) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message.toString())));
      return null;
    }
  }
  return (
    edition: preset == '未指定'
        ? null
        : preset == '自定义'
        ? custom
        : preset,
  );
}

Future<bool> editDocumentEdition(
  BuildContext context,
  LibraryCatalog catalog,
  LibraryEntry entry,
) async {
  final choice = await chooseDocumentEdition(
    context,
    title: '设置文件版本',
    message: entry.document.title ?? entry.publication.title,
    current: fileEdition(entry),
  );
  if (choice == null || !context.mounted) return false;
  try {
    catalog.saveDocumentEdition(entry.document.id, choice.edition);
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
