import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'document_edition_editor.dart';
import 'edition_tags.dart';
import 'volume_display_name.dart';

Future<bool> editDocumentEditions(
  BuildContext context,
  LibraryCatalog catalog, {
  required List<LibraryEntry> entries,
  required Set<DocumentId> currentGroup,
  String? scopeLabel,
}) async {
  final files = <DocumentId, LibraryEntry>{
    for (final entry in entries) entry.document.id: entry,
  };
  if (files.isEmpty) return false;
  final selected = await showDialog<Set<DocumentId>>(
    context: context,
    builder: (_) => _BatchEditionPicker(
      files: files.values.toList(),
      currentGroup: files.keys.toSet().intersection(currentGroup),
      scopeLabel: scopeLabel ?? tr('全系列'),
    ),
  );
  if (selected == null || selected.isEmpty || !context.mounted) return false;

  final choice = await chooseDocumentEdition(
    context,
    title: tr('批量设置版本'),
    message: trf('为选中的 {count} 个文件设置同一个版本。', {'count': selected.length}),
    requireChoice: true,
  );
  if (choice == null || !context.mounted) return false;

  void showMessage(String message) =>
      cnShowNotice(context, CNNotice(title: message), replaceCurrent: true);

  try {
    catalog.saveDocumentEditions(selected, choice.edition);
  } on ArgumentError catch (error) {
    showMessage(error.message.toString());
    return false;
  } catch (_) {
    showMessage(tr('版本未能设置，请重试。'));
    return false;
  }
  showMessage(trf('已更新 {count} 个文件的版本。', {'count': selected.length}));
  return true;
}

class _BatchEditionPicker extends StatefulWidget {
  const _BatchEditionPicker({
    required this.files,
    required this.currentGroup,
    required this.scopeLabel,
  });

  final List<LibraryEntry> files;
  final Set<DocumentId> currentGroup;
  final String scopeLabel;

  @override
  State<_BatchEditionPicker> createState() => _BatchEditionPickerState();
}

class _BatchEditionPickerState extends State<_BatchEditionPicker> {
  final _selected = <DocumentId>{};

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    final allSelected = _selected.length == files.length;
    final listHeight = math.min(
      files.length * 72.0,
      (MediaQuery.sizeOf(context).height * .48).clamp(72.0, 360.0),
    );
    return CNDialog(
      title: Text(tr('选择要设置版本的文件')),
      content: SizedBox(
        width: 490,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              trf('{scope} {total} 个文件，已选 {selected} 个', {
                'scope': widget.scopeLabel,
                'total': files.length,
                'selected': _selected.length,
              }),
            ),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    if (allSelected) {
                      _selected.clear();
                    } else {
                      _selected.addAll(files.map((entry) => entry.document.id));
                    }
                  }),
                  child: Text(allSelected ? tr('取消全选') : tr('全选')),
                ),
                if (widget.currentGroup.isNotEmpty &&
                    widget.currentGroup.length < files.length)
                  TextButton(
                    onPressed: _selected.containsAll(widget.currentGroup)
                        ? null
                        : () => setState(
                            () => _selected.addAll(widget.currentGroup),
                          ),
                    child: Text(tr('勾选当前组')),
                  ),
              ],
            ),
            const Divider(height: 1),
            SizedBox(
              height: listHeight,
              child: ListView.builder(
                primary: false,
                itemCount: files.length,
                itemBuilder: (context, index) {
                  final entry = files[index];
                  final id = entry.document.id;
                  final title = volumeDisplayName(entry);
                  final original =
                      entry.document.title ?? entry.publication.title;
                  return CNCheckboxListTile(
                    key: ValueKey('edition-pick-${id.value}'),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    value: _selected.contains(id),
                    onChanged: (value) => setState(() {
                      if (value == true) {
                        _selected.add(id);
                      } else {
                        _selected.remove(id);
                      }
                    }),
                    title: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        EditionTags.fromEntry(entry, compact: true),
                        Text(
                          [
                            entry.document.format.name.toUpperCase(),
                            if (original != title) original,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  );
                },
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
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, Set<DocumentId>.of(_selected)),
          child: Text(tr('下一步')),
        ),
      ],
    );
  }
}
