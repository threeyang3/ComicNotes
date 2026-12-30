import 'package:flutter/material.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';

import 'edition_tags.dart';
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
}) => showDialog<({String? edition})>(
  context: context,
  builder: (_) => _EditionEditor(
    title: title,
    message: message,
    current: current,
    requireChoice: requireChoice,
  ),
);

const _publicationPresets = [
  '陆版', // l10n-ignore
  '台版', // l10n-ignore
  '日版', // l10n-ignore
  '港版', // l10n-ignore
  '简体版', // l10n-ignore
  '繁体版', // l10n-ignore
  '民间', // l10n-ignore
  '连载版', // l10n-ignore
  '东立', // l10n-ignore
  '尖端', // l10n-ignore
];
const _filePresets = ['彩版', '黑白', '单页', '双页', '4K']; // l10n-ignore
const _presetValues = {'黑白': '黑白版', '民间': '民间版'}; // l10n-ignore

class _EditionEditor extends StatefulWidget {
  const _EditionEditor({
    required this.title,
    required this.message,
    required this.current,
    required this.requireChoice,
  });

  final String title, message;
  final String? current;
  final bool requireChoice;

  @override
  State<_EditionEditor> createState() => _EditionEditorState();
}

class _EditionEditorState extends State<_EditionEditor> {
  final _originalPresets = <String, List<String>>{};
  final _selected = <String>{};
  late final String _originalCustom;
  late final TextEditingController _custom;
  bool _clearRequested = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final presets = {..._publicationPresets, ..._filePresets};
    final custom = <String>[];
    for (final original in splitEditionValue(widget.current)) {
      final label = buildEditionLabels(original).single;
      if (presets.contains(label)) {
        _originalPresets.putIfAbsent(label, () => []).add(original);
      } else {
        custom.add(original);
      }
    }
    _selected.addAll(_originalPresets.keys);
    _originalCustom = custom.join(' · ');
    _custom = TextEditingController(text: _originalCustom);
  }

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  void _toggle(String label) => setState(() {
    if (!_selected.remove(label)) _selected.add(label);
    _clearRequested = false;
    _error = null;
  });

  void _clear() => setState(() {
    _selected.clear();
    _custom.clear();
    _clearRequested = true;
    _error = null;
  });

  void _customChanged(String _) {
    if (_clearRequested || _error != null) {
      setState(() {
        _clearRequested = false;
        _error = null;
      });
    }
  }

  void _save() {
    final custom = _custom.text.trim();
    final unchanged =
        widget.current != null &&
        !_clearRequested &&
        custom == _originalCustom &&
        _selected.length == _originalPresets.length &&
        _selected.containsAll(_originalPresets.keys);
    final fields = [
      for (final label in _selected)
        ..._originalPresets[label] ?? [_presetValues[label] ?? label],
      for (final field in splitEditionValue(custom))
        if (!_selected.contains(buildEditionLabels(field).single)) field,
    ];
    try {
      final edition = normalizeDocumentEdition(
        unchanged ? widget.current : fields.join(' · '),
      );
      if (edition == null && widget.requireChoice && !_clearRequested) {
        setState(() => _error = tr('请选择或输入版本标签，或选择未指定。'));
        return;
      }
      Navigator.pop(context, (edition: edition));
    } on ArgumentError catch (error) {
      setState(() => _error = error.message.toString());
    }
  }

  Widget _presets(String title, List<String> labels, TextStyle headingStyle) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: headingStyle),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final label in labels)
                EditionTag(
                  key: ValueKey('edition-preset-$label'),
                  label: label,
                  selected: _selected.contains(label),
                  onPressed: () => _toggle(label),
                ),
            ],
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final headingStyle = TextStyle(
      color: palette.textPrimary,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    return CNDialog(
      title: Text(widget.title),
      maxWidth: 460,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(
                  widget.message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.textSecondary),
                ),
              ),
            _presets(tr('版本与出版方'), _publicationPresets, headingStyle),
            const SizedBox(height: 14),
            _presets(tr('文件特征'), _filePresets, headingStyle),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('edition-custom-tags'),
              controller: _custom,
              decoration: InputDecoration(
                labelText: tr('自定义标签'),
                hintText: tr('例：特装版 · 修订版'),
                helperText:
                    _selected.contains('民间') // l10n-ignore
                    ? tr('可填写翻译组名称，多个标签用间隔号或逗号分隔。')
                    : tr('多个标签可用间隔号或逗号分隔。'),
                helperMaxLines: 3,
                errorText: _error,
              ),
              onChanged: _customChanged,
            ),
            const SizedBox(height: 8),
            EditionTag(
              key: const ValueKey('edition-clear'),
              label: tr('未指定'),
              selected: _clearRequested,
              onPressed: _clear,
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

Future<bool> editDocumentEdition(
  BuildContext context,
  LibraryCatalog catalog,
  LibraryEntry entry,
) async {
  final stored = fileEdition(entry);
  final visible = editionLabelsForEntry(entry).toSet();
  final storedLabels = buildEditionLabels(stored).toSet();
  final extraLabels = visible.difference(storedLabels);
  final hidesLabels = !visible.containsAll(storedLabels);
  final initial = hidesLabels
      ? visible.join(' · ')
      : extraLabels.isEmpty
      ? stored
      : [?stored, ...extraLabels].join(' · ');
  final choice = await chooseDocumentEdition(
    context,
    title: tr('设置文件版本'),
    message: entry.document.title ?? entry.publication.title,
    current: initial,
  );
  if (choice == null || !context.mounted) return false;
  try {
    if (choice.edition != null &&
        (extraLabels.isNotEmpty || hidesLabels) &&
        choice.edition == normalizeDocumentEdition(initial)) {
      return false;
    }
    catalog.saveDocumentEdition(entry.document.id, choice.edition);
    return true;
  } on ArgumentError catch (e) {
    if (context.mounted) {
      cnShowNotice(
        context,
        CNNotice(title: e.message.toString(), kind: CNNoticeKind.error),
        replaceCurrent: true,
      );
    }
    return false;
  }
}
