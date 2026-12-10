import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'publication_names.dart';
import 'publication_section.dart';
import 'volume_display_name.dart';

Future<bool> editPublicationTitle(
  BuildContext context,
  LibraryCatalog catalog,
  LibraryEntry entry, {
  String? scopeNotice,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _PublicationNameEditor(
        catalog: catalog,
        entry: entry,
        scopeNotice: scopeNotice,
      ),
    ) ??
    false;

class _PublicationNameEditor extends StatefulWidget {
  const _PublicationNameEditor({
    required this.catalog,
    required this.entry,
    this.scopeNotice,
  });

  final LibraryCatalog catalog;
  final LibraryEntry entry;
  final String? scopeNotice;

  @override
  State<_PublicationNameEditor> createState() => _PublicationNameEditorState();
}

class _PublicationNameEditorState extends State<_PublicationNameEditor> {
  final _form = GlobalKey<FormState>();
  late final _initialTitle = volumeDisplayName(
    widget.entry,
    includeVolumeTitle: true,
  );
  late final _title = TextEditingController(text: _initialTitle);
  late final _fullTitle = TextEditingController(
    text: widget.entry.publication.fullTitle ?? '',
  );
  late final _filename = originalVolumeFilename(widget.entry);
  late final _generated = volumeNameFromFilename(widget.entry);
  late final _initialSection = PublicationSection.forType(
    widget.entry.publication.type,
  );
  late PublicationSection _section = _initialSection;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _fullTitle.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final publication = widget.entry.publication;
    final title = _title.text.trim();
    final fullTitle = _fullTitle.text.trim();
    final titleChanged = title != _initialTitle;
    final fullTitleChanged = fullTitle != (publication.fullTitle ?? '');
    final typeChanged = _section != _initialSection;
    try {
      widget.catalog.savePublicationTitles(
        {
          if (titleChanged)
            publication.id: (title: title, expectedTitle: publication.title),
        },
        fullTitles: {
          if (fullTitleChanged)
            publication.id: (
              title: fullTitle,
              expectedTitle: publication.fullTitle,
            ),
        },
        types: {
          if (typeChanged)
            publication.id: (
              type: _section.publicationType,
              expectedType: publication.type,
            ),
        },
        useAsDisplayTitles: true,
      );
      Navigator.pop(context, titleChanged || fullTitleChanged || typeChanged);
    } on StateError catch (error) {
      setState(() => _error = error.message);
    } catch (_) {
      setState(() => _error = tr('卷册资料未能保存，请重试。'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final secondary = Theme.of(context).textTheme.bodySmall;
    return CNDialog(
      title: Text(tr('修改卷名')),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.scopeNotice case final notice?) ...[
                Text(notice),
                const SizedBox(height: 12),
              ],
              Text(tr('内容类型'), style: secondary),
              const SizedBox(height: 6),
              CNSegmentedButton<PublicationSection>(
                segments: [
                  for (final section in PublicationSection.values)
                    ButtonSegment(value: section, label: Text(section.label)),
                ],
                selected: {_section},
                onSelectionChanged: (selected) => setState(() {
                  _section = selected.single;
                  _error = null;
                }),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('publication-title-field'),
                controller: _title,
                autofocus: true,
                decoration: InputDecoration(labelText: tr('显示名称')),
                validator: (value) =>
                    value?.trim().isNotEmpty == true ? null : tr('请输入卷名'),
                onFieldSubmitted: (_) => _save(),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('publication-full-title-field'),
                controller: _fullTitle,
                decoration: InputDecoration(
                  labelText: tr('全名'),
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  hintText: defaultPublicationFullName(widget.entry),
                  helperText: _filename == null ? null : tr('留空时使用原始文件名'),
                ),
                onFieldSubmitted: (_) => _save(),
              ),
              const SizedBox(height: 12),
              if (_filename case final filename?)
                Text(
                  trf('原始文件名 · {filename}', {'filename': filename}),
                  style: secondary,
                )
              else
                Text(tr('没有记录原始文件名'), style: secondary),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _generated == null
                      ? null
                      : () {
                          _title.text = _generated.publication;
                          setState(() => _error = null);
                        },
                  icon: const Icon(CupertinoIcons.wand_stars, size: 16),
                  label: Text(tr('按文件名生成')),
                ),
              ),
              if (_filename != null && _generated == null)
                Text(tr('文件名中的卷号与书库记录不一致，请手动核对。'), style: secondary),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('取消')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('保存'))),
      ],
    );
  }
}
