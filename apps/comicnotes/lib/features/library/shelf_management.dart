import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

Future<void> renameLibraryShelf(
  BuildContext context,
  LibraryCatalog catalog,
  Shelf shelf,
) async {
  String? title;
  if (CNNativeForms.available) {
    final values = await CNNativeForms.show(
      title: '重命名书架',
      fields: [
        {
          'id': 'title',
          'label': '书架名称',
          'value': shelf.title,
          'required': true,
        },
      ],
    );
    title = values?['title'] as String?;
  } else {
    var value = shelf.title;
    final form = GlobalKey<FormState>();
    title = await showDialog<String>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('重命名书架'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: shelf.title,
            autofocus: true,
            decoration: const InputDecoration(labelText: '书架名称'),
            onChanged: (v) => value = v,
            validator: (v) => v == null || v.trim().isEmpty ? '请输入书架名称' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, value);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
  if (title != null && title.trim().isNotEmpty) {
    catalog.renameShelf(shelf, title);
  }
}

class ShelfBatchScreen extends StatefulWidget {
  const ShelfBatchScreen({
    super.key,
    required this.catalog,
    required this.entries,
    required this.singleBooks,
    this.currentShelf,
  });
  final LibraryCatalog catalog;
  final List<LibraryEntry> entries;
  final bool singleBooks;
  final Shelf? currentShelf;
  @override
  State<ShelfBatchScreen> createState() => _ShelfBatchScreenState();
}

class _ShelfBatchScreenState extends State<ShelfBatchScreen> {
  final _selected = <String>{};
  ShelfId? _target;
  bool _busy = false;
  late final Map<String, List<LibraryEntry>> _groups = _groupEntries();

  Map<String, List<LibraryEntry>> _groupEntries() {
    final groups = <String, List<LibraryEntry>>{};
    for (final entry in widget.entries) {
      final key = widget.singleBooks
          ? entry.document.id.value
          : entry.series.id.value;
      groups.putIfAbsent(key, () => []).add(entry);
    }
    return groups;
  }

  Future<void> _apply(bool remove) async {
    final shelfId = remove ? widget.currentShelf?.id : _target;
    if (shelfId == null || _selected.isEmpty || _busy) return;
    final ids = _selected
        .expand((key) => _groups[key]!)
        .map((e) => e.document.id)
        .toSet();
    setState(() => _busy = true);
    try {
      if (remove &&
          !await cnConfirm(
            context,
            title: '从书架移出所选漫画？',
            message: widget.singleBooks
                ? '只移出所选文件，保留书库、进度和笔记。整系列中移出的单本将记为例外，后续新卷仍会自动加入。'
                : '移出所选系列及其在此书架的单本收藏，保留书库、进度和笔记。',
            confirm: '移出',
          )) {
        return;
      }
      if (!mounted) return;
      if (widget.singleBooks) {
        if (remove) {
          widget.catalog.removeBooksFromShelf(shelfId, ids);
        } else {
          widget.catalog.addBooksToShelf(shelfId, ids);
        }
      } else {
        for (final key in _selected) {
          final seriesId = _groups[key]!.first.series.id;
          widget.catalog.setSeriesOnShelf(shelfId, seriesId, !remove);
          for (final e in widget.catalog.entries.where(
            (e) => e.series.id == seriesId,
          )) {
            widget.catalog.setShelfExclusion(shelfId, e.document.id, false);
            if (remove) {
              widget.catalog.setDocumentOnShelf(shelfId, e.document.id, false);
            }
          }
        }
      }
      if (mounted) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shelves = widget.catalog.shelves;
    final rows = _groups.entries.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('批量管理漫画')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '已选 ${_selected.length} ${widget.singleBooks ? '本' : '个系列'}',
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          if (_selected.length == _groups.length) {
                            _selected.clear();
                          } else {
                            _selected.addAll(_groups.keys);
                          }
                        }),
                  child: Text(
                    _selected.length == _groups.length && _groups.isNotEmpty
                        ? '取消全选'
                        : '全选',
                  ),
                ),
                SizedBox(
                  width: 190,
                  child: DropdownButtonFormField<ShelfId>(
                    decoration: const InputDecoration(labelText: '目标书架'),
                    items: [
                      for (final shelf in shelves)
                        DropdownMenuItem(
                          value: shelf.id,
                          child: Text(
                            shelf.title,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _target = value),
                  ),
                ),
                FilledButton(
                  onPressed: _busy || _selected.isEmpty || _target == null
                      ? null
                      : () => _apply(false),
                  child: const Text('加入书架'),
                ),
                if (widget.currentShelf != null)
                  TextButton(
                    onPressed: _busy || _selected.isEmpty
                        ? null
                        : () => _apply(true),
                    child: const Text('移出当前书架'),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              shelves.isEmpty
                  ? '请先在侧栏新建书架。'
                  : widget.singleBooks
                  ? '按文件选择，不会带入同系列的其他卷或版本。'
                  : '按系列选择，加入时会收录整个系列及后续新卷。',
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index], entry = row.value.first;
                return CheckboxListTile(
                  title: Text(
                    widget.singleBooks
                        ? '${entry.series.title} · ${entry.publication.title}'
                        : entry.series.title,
                  ),
                  subtitle: Text(
                    widget.singleBooks
                        ? entry.edition ??
                              entry.document.title ??
                              entry.document.format.name
                        : '${row.value.length} 个文件',
                  ),
                  value: _selected.contains(row.key),
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                          if (value == true) {
                            _selected.add(row.key);
                          } else {
                            _selected.remove(row.key);
                          }
                        }),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
