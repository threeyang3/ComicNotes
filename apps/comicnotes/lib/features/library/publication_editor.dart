import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

Future<bool> editPublicationTitle(
  BuildContext context,
  LibraryCatalog catalog,
  LibraryEntry entry, {
  String? scopeNotice,
}) async {
  String? chosen;
  if (CNNativeForms.available) {
    final result = await CNNativeForms.show(
      title: '修改卷名',
      message: scopeNotice ?? '',
      fields: [
        {
          'id': 'title',
          'label': '卷名',
          'value': entry.publication.title,
          'required': true,
        },
      ],
    );
    chosen = result?['title'] as String?;
  } else {
    final form = GlobalKey<FormState>();
    var value = entry.publication.title;
    chosen = await showDialog<String>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('修改卷名'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (scopeNotice != null) ...[
                  Text(scopeNotice),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: const ValueKey('publication-title-field'),
                  initialValue: value,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '卷名'),
                  validator: (text) =>
                      text == null || text.trim().isEmpty ? '请输入卷名' : null,
                  onChanged: (text) => value = text,
                  onFieldSubmitted: (_) {
                    if (form.currentState!.validate()) {
                      Navigator.pop(context, value.trim());
                    }
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, value.trim());
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
  if (chosen == null || !context.mounted) return false;
  final title = chosen.trim();
  if (title == entry.publication.title) return false;
  try {
    catalog.savePublicationTitle(entry.publication.id, title);
    return true;
  } on ArgumentError catch (error) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error.message.toString())));
  } on StateError catch (error) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error.message)));
  }
  return false;
}
