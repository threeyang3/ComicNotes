import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'publication_names.dart';
import 'volume_display_name.dart';

/// Keeps the caller's visible order; editions of one volume share one title.
Future<bool> editPublicationTitles(
  BuildContext context,
  LibraryCatalog catalog, {
  required List<LibraryEntry> entries,
  String? scopeNotice,
}) async {
  final publications = <PublicationId, LibraryEntry>{};
  for (final entry in entries) {
    publications.putIfAbsent(entry.publication.id, () => entry);
  }
  if (publications.isEmpty) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => _BatchTitleEditor(
          catalog: catalog,
          entries: publications.values.toList(),
          scopeNotice: scopeNotice,
        ),
      ) ??
      false;
}

class _BatchTitleEditor extends StatefulWidget {
  const _BatchTitleEditor({
    required this.catalog,
    required this.entries,
    this.scopeNotice,
  });

  final LibraryCatalog catalog;
  final List<LibraryEntry> entries;
  final String? scopeNotice;

  @override
  State<_BatchTitleEditor> createState() => _BatchTitleEditorState();
}

class _BatchTitleEditorState extends State<_BatchTitleEditor> {
  static const _ruleDecoration = InputDecoration(
    isDense: true,
    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
  );
  static const _ruleValueStyle = TextStyle(fontSize: 13);

  late final _initialTitles = [
    for (final entry in widget.entries)
      volumeDisplayName(entry, includeVolumeTitle: true),
  ];
  late final _titles = [
    for (final title in _initialTitles) TextEditingController(text: title),
  ];
  late final _fullTitles = [
    for (final entry in widget.entries)
      TextEditingController(text: entry.publication.fullTitle ?? ''),
  ];
  late final _filenames = widget.entries.map(originalVolumeFilename).toList();
  late final _filenameHints = widget.entries
      .map(volumeNameFromFilename)
      .toList();
  final _prefix = TextEditingController(text: tr('第 '));
  late final _start = TextEditingController(
    text: '${widget.entries.first.publication.number ?? 1}',
  );
  final _suffix = TextEditingController(text: tr(' 卷'));
  var _digits = 1;
  String? _error;
  String? _ruleError;
  String? _filenameResult;

  @override
  void dispose() {
    for (final controller in [
      ..._titles,
      ..._fullTitles,
      _prefix,
      _start,
      _suffix,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _generateSequence() {
    final start = int.tryParse(_start.text.trim());
    if (start == null || start < 0 || start > 999999) {
      setState(() => _ruleError = tr('请输入 0–999999 之间的起始序号'));
      return;
    }
    for (var index = 0; index < _titles.length; index++) {
      final number = (start + index).toString().padLeft(_digits, '0');
      _titles[index].text = '${_prefix.text}$number${_suffix.text}';
    }
    setState(() {
      _ruleError = null;
      _error = null;
      _filenameResult = null;
    });
  }

  void _generateFromFilenames({bool useSequenceFormat = false}) {
    var skipped = 0;
    for (var index = 0; index < _titles.length; index++) {
      final hint = _filenameHints[index];
      if (hint == null || (useSequenceFormat && hint.number == null)) {
        skipped++;
        continue;
      }
      final number = hint.number?.toString().padLeft(_digits, '0');
      _titles[index].text = useSequenceFormat
          ? '${_prefix.text}$number${_suffix.text}'
          : hint.publication;
    }
    setState(() {
      _ruleError = null;
      _error = null;
      _filenameResult = skipped == 0
          ? null
          : useSequenceFormat
          ? trf('{skipped} 卷的文件名缺失、卷号无法识别或与书库不符，保留当前草稿。', {'skipped': skipped})
          : trf('{skipped} 卷的文件名缺失或卷号与书库不符，保留当前草稿。', {'skipped': skipped});
    });
  }

  void _save() {
    final changes = <PublicationId, PublicationTitleChange>{};
    final fullTitles = <PublicationId, PublicationFullTitleChange>{};
    for (var index = 0; index < widget.entries.length; index++) {
      final title = _titles[index].text.trim();
      if (title.isEmpty) {
        setState(() => _error = trf('第 {index} 个卷名不能为空', {'index': index + 1}));
        return;
      }
      final publication = widget.entries[index].publication;
      if (title != _initialTitles[index]) {
        changes[publication.id] = (
          title: title,
          expectedTitle: publication.title,
        );
      }
      final fullTitle = _fullTitles[index].text.trim();
      if (fullTitle != (publication.fullTitle ?? '')) {
        fullTitles[publication.id] = (
          title: fullTitle,
          expectedTitle: publication.fullTitle,
        );
      }
    }
    if (changes.isEmpty && fullTitles.isEmpty) {
      Navigator.pop(context, false);
      return;
    }
    try {
      widget.catalog.savePublicationTitles(
        changes,
        fullTitles: fullTitles,
        useAsDisplayTitles: true,
      );
      Navigator.pop(context, true);
    } on StateError catch (error) {
      setState(() => _error = error.message);
    } on ArgumentError catch (error) {
      setState(() => _error = error.message.toString());
    } catch (_) {
      setState(() => _error = tr('卷名未能保存，请重试。'));
    }
  }

  Widget _labeledRule(String label, Widget field) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium!.copyWith(
            color: CNPalette.of(context).textSecondary,
          ),
        ),
      ),
      const SizedBox(height: CNSpace.xxs),
      MergeSemantics(
        child: Semantics(label: label, child: field),
      ),
    ],
  );

  Widget _rules() => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(bottom: 12),
    minTileHeight: 38,
    shape: const Border(),
    collapsedShape: const Border(),
    title: Text(tr('按序号生成')),
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _labeledRule(
              tr('前缀'),
              TextField(
                key: const ValueKey('batch-title-prefix'),
                controller: _prefix,
                style: _ruleValueStyle,
                decoration: _ruleDecoration,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _labeledRule(
              tr('后缀'),
              TextField(
                key: const ValueKey('batch-title-suffix'),
                controller: _suffix,
                style: _ruleValueStyle,
                decoration: _ruleDecoration,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _labeledRule(
              tr('起始序号'),
              TextField(
                key: const ValueKey('batch-title-start'),
                controller: _start,
                keyboardType: TextInputType.number,
                style: _ruleValueStyle,
                decoration: _ruleDecoration.copyWith(errorText: _ruleError),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _labeledRule(
              tr('序号格式'),
              CNDropdownButtonFormField<int>(
                value: _digits,
                isExpanded: true,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.merge(_ruleValueStyle),
                decoration: _ruleDecoration,
                items: [
                  for (var digits = 1; digits <= 4; digits++)
                    DropdownMenuItem(
                      value: digits,
                      child: Text('1'.padLeft(digits, '0')),
                    ),
                ],
                onChanged: (value) => setState(() => _digits = value ?? 1),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => _generateFromFilenames(useSequenceFormat: true),
            child: Text(tr('套用到文件名卷号')),
          ),
          TextButton.icon(
            onPressed: _generateSequence,
            icon: const Icon(CupertinoIcons.wand_stars, size: 16),
            label: Text(tr('生成预览')),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final multipleSeries =
        widget.entries.map((entry) => entry.series.id).toSet().length > 1;
    final listHeight = math.min(
      widget.entries.length * 134.0,
      (MediaQuery.sizeOf(context).height * .47).clamp(120.0, 385.0),
    );
    return CNDialog(
      maxWidth: 650,
      title: Row(
        children: [
          Expanded(
            child: Text(
              trf('批量修改卷名 · {count} 卷', {'count': widget.entries.length}),
            ),
          ),
          Tooltip(
            message: tr('显示名称用于书库。全名留空时使用原始文件名。生成后可逐项修改。'),
            child: Icon(
              CupertinoIcons.info,
              size: 17,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 590,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.scopeNotice case final notice?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(notice),
              ),
            _rules(),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                TextButton.icon(
                  onPressed: _generateFromFilenames,
                  icon: const Icon(CupertinoIcons.wand_stars, size: 16),
                  label: Text(tr('按文件名生成')),
                ),
                IconButton(
                  tooltip: tr('恢复原卷名'),
                  onPressed: () {
                    for (var index = 0; index < _titles.length; index++) {
                      _titles[index].text = _initialTitles[index];
                      _fullTitles[index].text =
                          widget.entries[index].publication.fullTitle ?? '';
                    }
                    setState(() {
                      _error = null;
                      _filenameResult = null;
                    });
                  },
                  icon: const Icon(
                    CupertinoIcons.arrow_counterclockwise,
                    size: 16,
                  ),
                ),
              ],
            ),
            if (_filenameResult case final result?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  result,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            SizedBox(
              height: listHeight,
              child: ListView.builder(
                primary: false,
                itemCount: widget.entries.length,
                itemBuilder: (context, index) {
                  final entry = widget.entries[index];
                  final filename = _filenames[index];
                  final source = [
                    if (multipleSeries) entry.series.title,
                    filename ??
                        trf('无原始文件名 · {title}', {
                          'title': entry.publication.title,
                        }),
                  ].join(' · ');
                  final title = TextField(
                    key: ValueKey('batch-title-${entry.publication.id.value}'),
                    controller: _titles[index],
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: tr('显示名称'),
                      errorText:
                          _error != null && _titles[index].text.trim().isEmpty
                          ? tr('请输入卷名')
                          : null,
                    ),
                  );
                  final fullTitle = TextField(
                    key: ValueKey(
                      'batch-full-title-${entry.publication.id.value}',
                    ),
                    controller: _fullTitles[index],
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: tr('全名'),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      hintText: filename ?? defaultPublicationFullName(entry),
                    ),
                  );
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Tooltip(
                          message: source,
                          child: Text(
                            source,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        LayoutBuilder(
                          builder: (context, constraints) =>
                              constraints.maxWidth >= 420
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: title),
                                    const SizedBox(width: 12),
                                    Expanded(child: fullTitle),
                                  ],
                                )
                              : Column(
                                  children: [
                                    title,
                                    const SizedBox(height: 8),
                                    fullTitle,
                                  ],
                                ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('取消')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('保存卷名'))),
      ],
    );
  }
}
