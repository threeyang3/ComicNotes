import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'light_novel_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Map<String, String> get _languages => <String, String>{
  '': tr('未指定'),
  'zh-Hans': tr('简体中文'),
  'zh-Hant': tr('繁體中文'),
  'ja': tr('日本語'),
  'en': 'English',
  'ko': '한국어',
  'zh-CN': tr('简体中文（中国大陆）'),
  'zh-TW': tr('繁體中文（台灣）'),
  'zh-HK': tr('繁體中文（香港）'),
};

String lightNovelEditionKindLabel(LightNovelEditionKind kind) => switch (kind) {
  LightNovelEditionKind.unspecified => tr('未指定译本'),
  LightNovelEditionKind.original => tr('原文版'),
  LightNovelEditionKind.officialTranslation => tr('正式译本'),
  LightNovelEditionKind.fanTranslation => tr('民间译本'),
};

String lightNovelEditionLabel(LightNovelEdition? edition) {
  if (edition == null) return tr('版本待补充');
  final parts = [
    if (edition.language.isNotEmpty)
      _languages[edition.language] ?? edition.language,
    if (edition.kind != LightNovelEditionKind.unspecified)
      lightNovelEditionKindLabel(edition.kind),
    if (edition.translator.isNotEmpty)
      trf('{translator} 译', {'translator': edition.translator}),
    if (edition.imprint.isNotEmpty)
      edition.imprint
    else if (edition.publisher.isNotEmpty)
      edition.publisher,
    if (edition.revision.isNotEmpty) edition.revision,
    if (edition.extras.isNotEmpty) edition.extras,
  ];
  return parts.isEmpty ? tr('版本待补充') : parts.join(' · ');
}

Future<void> editLightNovelEdition(
  BuildContext context,
  LightNovelStore store,
  LibraryEntry entry,
) => showDialog<void>(
  context: context,
  builder: (_) => _EditionDialog(store, entry),
);

class _EditionDialog extends StatefulWidget {
  const _EditionDialog(this.store, this.entry);
  final LightNovelStore store;
  final LibraryEntry entry;
  @override
  State<_EditionDialog> createState() => _EditionDialogState();
}

class _EditionDialogState extends State<_EditionDialog> {
  late final _saved = widget.store.editionFor(widget.entry.document.id);
  late var _kind = _saved?.kind ?? LightNovelEditionKind.unspecified;
  late final _language = TextEditingController(text: _saved?.language);
  late final _translator = TextEditingController(text: _saved?.translator);
  late final _publisher = TextEditingController(text: _saved?.publisher);
  late final _imprint = TextEditingController(text: _saved?.imprint);
  late final _revision = TextEditingController(text: _saved?.revision);
  late final _extras = TextEditingController(text: _saved?.extras);
  String? _error;

  @override
  void dispose() {
    for (final field in [
      _language,
      _translator,
      _publisher,
      _imprint,
      _revision,
      _extras,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _save() {
    try {
      widget.store.saveEdition(
        LightNovelEdition(
          seriesId: widget.entry.series.id,
          publicationId: widget.entry.publication.id,
          documentId: widget.entry.document.id,
          language: _language.text.trim(),
          kind: _kind,
          translator: _translator.text.trim(),
          publisher: _publisher.text.trim(),
          imprint: _imprint.text.trim(),
          revision: _revision.text.trim(),
          extras: _extras.text.trim(),
        ),
      );
      Navigator.pop(context);
    } catch (_) {
      setState(() => _error = tr('版本信息未能保存。请检查字段长度和本机存储权限。'));
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    int maxLength = 256,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      controller: controller,
      maxLength: maxLength,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final languages = _languages;
    return CNDialog(
      maxWidth: 460,
      title: Text(tr('轻小说版本信息')),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.entry.document.originalFilename ??
                  widget.entry.document.title ??
                  widget.entry.publication.title,
            ),
            const SizedBox(height: 12),
            Text(tr('版本信息归属于当前文件。同一卷的其他译本可分别填写。')),
            const SizedBox(height: 12),
            CNDropdownButtonFormField<String>(
              initialValue: _language.text,
              decoration: InputDecoration(labelText: tr('正文语言')),
              items: [
                for (final language in languages.entries)
                  DropdownMenuItem(
                    value: language.key,
                    child: Text(language.value),
                  ),
                if (!languages.containsKey(_language.text))
                  DropdownMenuItem(
                    value: _language.text,
                    child: Text(_language.text),
                  ),
              ],
              onChanged: (value) {
                if (value != null) _language.text = value;
              },
            ),
            const SizedBox(height: 12),
            CNDropdownButtonFormField<LightNovelEditionKind>(
              initialValue: _kind,
              decoration: InputDecoration(labelText: tr('译本类型')),
              items: [
                for (final kind in LightNovelEditionKind.values)
                  DropdownMenuItem(
                    value: kind,
                    child: Text(lightNovelEditionKindLabel(kind)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _kind = value);
              },
            ),
            _field(_translator, tr('译者／翻译组')),
            _field(_publisher, tr('出版社')),
            _field(_imprint, tr('文库／出版品牌'), hint: tr('如：MF文库J')),
            _field(_revision, tr('修订信息'), hint: tr('如：初版、2026年校订版')),
            _field(_extras, tr('电子特典'), hint: tr('如：附电子版短篇')),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('保存'))),
      ],
    );
  }
}
