import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

/// Draft a native outline for the new file. Page indices here are OPF spine
/// indices, never virtual pages, CFI offsets or reading progress.
Future<List<ComicChapter>?> editTextEpubOutline(
  BuildContext context,
  EpubPublication publication,
  List<ComicChapter> chapters,
) => showDialog<List<ComicChapter>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _Outline(publication, chapters),
);

String _section(EpubSpineItem item) {
  final number = trf('第 {index} 节', {'index': item.index + 1});
  return '$number · ${item.path}';
}

String _label(ComicChapter row) =>
    [if (row.number?.isNotEmpty == true) row.number, row.title].join(' · ');

ComicChapter _reparent(ComicChapter row, String? parent) => ComicChapter(
  id: row.id ?? generateUuidV4(),
  parentId: parent,
  title: row.title,
  number: row.number,
  pageIndex: row.pageIndex,
  fragment: row.fragment,
);

class _Outline extends StatefulWidget {
  const _Outline(this.book, this.chapters);
  final EpubPublication book;
  final List<ComicChapter> chapters;
  @override
  State<_Outline> createState() => _OutlineState();
}

class _OutlineState extends State<_Outline> {
  late final _spine = {for (final item in widget.book.spine) item.index: item};
  List<ComicChapter> _rows = [];
  final _depth = <String, int>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _arrange([for (final c in widget.chapters) _reparent(c, c.parentId)]);
  }

  // Group siblings in display order. Unreachable nodes imply a cycle or an
  // absent parent. The depth bound matches the EPUB navigation writer.
  void _arrange(List<ComicChapter> rows) {
    final children = <String?, List<ComicChapter>>{};
    final ids = <String>{};
    for (final c in rows) {
      if (!ids.add(c.id!) ||
          c.id!.trim().isEmpty ||
          !_spine.containsKey(c.pageIndex) ||
          c.title.trim().isEmpty) {
        _error = tr('章节身份、标题或起始位置无效。');
        return;
      }
      (children[c.parentId] ??= []).add(c);
    }
    final ordered = <ComicChapter>[];
    final depth = <String, int>{};
    void visit(String? parent, int level) {
      if (level >= 64) return;
      for (final child in children[parent] ?? const <ComicChapter>[]) {
        ordered.add(child);
        depth[child.id!] = level;
        visit(child.id, level + 1);
      }
    }

    visit(null, 0);
    if (ordered.length != rows.length) {
      _error = tr('EPUB 目录的章节标识重复、父章节缺失、存在循环或层级超过 64 层。');
      return;
    }
    _rows = ordered;
    _depth
      ..clear()
      ..addAll(depth);
    _error = null;
  }

  Future<void> _edit([ComicChapter? old]) async {
    // Preorder makes the selected subtree contiguous. Neither the node nor
    // any descendant may become its parent.
    final index = old == null ? -1 : _rows.indexOf(old);
    var end = index + 1;
    if (old != null) {
      while (end < _rows.length && _depth[_rows[end].id]! > _depth[old.id]!) {
        end++;
      }
    }
    final next = await showDialog<ComicChapter>(
      context: context,
      builder: (_) => _Edit(
        old,
        widget.book.spine,
        old == null ? _rows : [..._rows.take(index), ..._rows.skip(end)],
      ),
    );
    if (next == null || !mounted) return;
    final rows = [..._rows];
    if (index < 0) {
      rows.add(next);
    } else {
      rows[index] = next;
    }
    setState(() => _arrange(rows));
  }

  void _delete(ComicChapter row) => setState(
    () => _arrange([
      for (final other in _rows)
        if (other != row)
          other.parentId == row.id ? _reparent(other, row.parentId) : other,
    ]),
  );

  void _move(int index, int target) => setState(() {
    final rows = [..._rows];
    rows[index] = _rows[target];
    rows[target] = _rows[index];
    _arrange(rows);
  });

  @override
  Widget build(BuildContext context) {
    final previous = <int, int>{}, next = <int, int>{}, last = <String?, int>{};
    for (final (index, row) in _rows.indexed) {
      if (last[row.parentId] case final prior?) {
        previous[index] = prior;
        next[prior] = index;
      }
      last[row.parentId] = index;
    }
    return CNDialog(
      title: Text(tr('文字 EPUB 目录')),
      maxWidth: 660,
      scrollable: false,
      content: SizedBox(
        width: 600,
        height: 396,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('点击章节修改标题和正文位置。仅写入新副本，不改变书库和阅读进度。')),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: _rows.length,
                itemBuilder: (_, i) {
                  final row = _rows[i];
                  final target = [
                    _section(_spine[row.pageIndex]!),
                    ?row.fragment,
                  ].join('#');
                  Widget move(String label, IconData icon, int? to) =>
                      IconButton(
                        tooltip: label,
                        icon: Icon(icon, size: 16),
                        onPressed: to == null ? null : () => _move(i, to),
                      );
                  return Row(
                    key: ValueKey(row.id),
                    children: [
                      SizedBox(width: _depth[row.id]!.clamp(0, 5) * 12.0),
                      Expanded(
                        child: ListTile(
                          onTap: () => _edit(row),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _label(row),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            target,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      move(tr('上移'), CupertinoIcons.chevron_up, previous[i]),
                      move(tr('下移'), CupertinoIcons.chevron_down, next[i]),
                      IconButton(
                        tooltip: tr('删除'),
                        onPressed: () => _delete(row),
                        icon: const Icon(CupertinoIcons.trash, size: 16),
                      ),
                    ],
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
        TextButton(
          onPressed: _spine.isEmpty || _rows.length >= 4096
              ? null
              : () => _edit(),
          child: Text(tr('添加章节')),
        ),
        FilledButton(
          onPressed: _rows.isEmpty || _error != null
              ? null
              : () => Navigator.pop(
                  context,
                  List<ComicChapter>.unmodifiable(_rows),
                ),
          child: Text(tr('使用此目录')),
        ),
      ],
    );
  }
}

class _Edit extends StatefulWidget {
  const _Edit(this.row, this.spine, this.parents);
  final ComicChapter? row;
  final List<EpubSpineItem> spine;
  final List<ComicChapter> parents;
  @override
  State<_Edit> createState() => _EditState();
}

class _EditState extends State<_Edit> {
  late int _index = widget.row?.pageIndex ?? widget.spine.first.index;
  late String? _parent = widget.row?.parentId;
  late String _title = widget.row?.title ?? '',
      _number = widget.row?.number ?? '';
  late final _fragment = TextEditingController(text: widget.row?.fragment);
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _fragment.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final fragment = _fragment.text.trim();
    Navigator.pop(
      context,
      ComicChapter(
        id: widget.row?.id ?? generateUuidV4(),
        parentId: _parent,
        title: _title.trim(),
        number: _number.trim().isEmpty ? null : _number.trim(),
        pageIndex: _index,
        fragment: fragment.isEmpty ? null : fragment,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(widget.row == null ? tr('添加章节') : tr('编辑章节')),
    content: SizedBox(
      width: 470,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: _title,
              maxLength: 4096,
              decoration: InputDecoration(
                labelText: tr('章节标题'),
                counterText: '',
              ),
              validator: (value) =>
                  value == null ||
                      value.trim().isEmpty ||
                      value.contains('\u0000')
                  ? tr('请输入章节标题')
                  : null,
              onChanged: (v) => _title = v,
            ),
            TextFormField(
              initialValue: _number,
              maxLength: 64,
              decoration: InputDecoration(
                labelText: tr('编号（可留空）'),
                counterText: '',
              ),
              onChanged: (v) => _number = v,
            ),
            CNDropdownButtonFormField<String>(
              key: const ValueKey('epub-parent'),
              initialValue: _parent ?? '',
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('父章节')),
              items: [
                DropdownMenuItem(value: '', child: Text(tr('无（顶层章节）'))),
                for (final c in widget.parents)
                  DropdownMenuItem(
                    value: c.id,
                    child: Text(
                      _label(c),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => _parent = value == '' ? null : value,
            ),
            CNDropdownButtonFormField<int>(
              key: const ValueKey('epub-spine'),
              initialValue: _index,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('正文位置')),
              items: [
                for (final section in widget.spine)
                  DropdownMenuItem(
                    value: section.index,
                    child: Text(
                      _section(section),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null && value != _index) {
                  _index = value;
                  _fragment.clear();
                }
              },
            ),
            TextFormField(
              controller: _fragment,
              maxLength: 512,
              decoration: InputDecoration(
                labelText: tr('EPUB 页内元素 ID（可留空）'),
                helperText: tr('填写当前 XHTML 页中已有的 ID，导出时会核对位置。'),
                counterText: '',
              ),
              validator: (v) =>
                  RegExp(r'[\s\x00-\x1f]').hasMatch(v?.trim() ?? '')
                  ? tr('请输入不含空格的元素 ID。')
                  : null,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('确定'))),
    ],
  );
}
