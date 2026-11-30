import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart' show ShelfGlyph;
import 'edition_tags.dart';
import 'library_context_menu.dart';
import 'library_macos_chrome.dart';
import 'volume_display_name.dart';

enum LibraryShelfAction { rename, changeIcon, moveUp, moveDown, delete }

List<PopupMenuEntry<LibraryShelfAction>> libraryShelfActionItems(
  BuildContext context,
  List<Shelf> shelves,
  Shelf shelf,
) => [
  libraryContextMenuItem(
    value: LibraryShelfAction.rename,
    icon: CupertinoIcons.pencil,
    label: '重命名书架',
  ),
  libraryContextMenuItem(
    value: LibraryShelfAction.changeIcon,
    icon: CupertinoIcons.paintbrush,
    label: '更换书架图标…',
  ),
  libraryContextMenuItem(
    value: LibraryShelfAction.moveUp,
    enabled: shelves.first.id != shelf.id,
    icon: CupertinoIcons.arrow_up,
    label: '上移',
  ),
  libraryContextMenuItem(
    value: LibraryShelfAction.moveDown,
    enabled: shelves.last.id != shelf.id,
    icon: CupertinoIcons.arrow_down,
    label: '下移',
  ),
  const PopupMenuDivider(),
  libraryContextMenuItem(
    value: LibraryShelfAction.delete,
    icon: CupertinoIcons.trash,
    label: '删除书架',
    foregroundColor: Theme.of(context).colorScheme.error,
  ),
];

extension ShelfGlyphIcon on ShelfGlyph {
  String get symbol => switch (this) {
    ShelfGlyph.list => 'list.bullet',
    ShelfGlyph.book => 'book',
    ShelfGlyph.bookmark => 'bookmark',
    ShelfGlyph.star => 'star',
    ShelfGlyph.heart => 'heart',
    ShelfGlyph.leaf => 'leaf',
    ShelfGlyph.moon => 'moon',
    ShelfGlyph.bolt => 'bolt',
    ShelfGlyph.flag => 'flag',
    ShelfGlyph.folder => 'folder',
    ShelfGlyph.sparkles => 'sparkles',
    ShelfGlyph.archive => 'tray',
  };

  IconData get icon => switch (this) {
    ShelfGlyph.list => CupertinoIcons.list_bullet,
    ShelfGlyph.book => CupertinoIcons.book,
    ShelfGlyph.bookmark => CupertinoIcons.bookmark,
    ShelfGlyph.star => CupertinoIcons.star,
    ShelfGlyph.heart => CupertinoIcons.heart,
    ShelfGlyph.leaf => Icons.eco_outlined,
    ShelfGlyph.moon => CupertinoIcons.moon,
    ShelfGlyph.bolt => CupertinoIcons.bolt,
    ShelfGlyph.flag => CupertinoIcons.flag,
    ShelfGlyph.folder => CupertinoIcons.folder,
    ShelfGlyph.sparkles => CupertinoIcons.sparkles,
    ShelfGlyph.archive => CupertinoIcons.tray,
  };
}

Future<ShelfGlyph?> chooseLibraryShelfIcon(
  BuildContext context,
  Shelf shelf,
  ShelfGlyph current,
) {
  var selected = current;
  return showDialog<ShelfGlyph>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => CNDialog(
        title: const Text('更换书架图标'),
        maxWidth: 380,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              shelf.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: CNPalette.of(context).textSecondary),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final glyph in ShelfGlyph.values)
                  ChoiceChip(
                    key: ValueKey('shelf-icon-${glyph.name}'),
                    avatar: CNSystemSymbol(
                      glyph.symbol,
                      fallback: glyph.icon,
                      size: 17,
                    ),
                    label: Text(glyph.label),
                    selected: glyph == selected,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => selected = glyph),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, selected),
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}

Future<void> renameLibraryShelf(
  BuildContext context,
  LibraryCatalog catalog,
  Shelf shelf,
) async {
  String? title;
  if (CNNativeForms.available) {
    final values = await CNNativeForms.show(
      title: '重命名书架',
      inlineTitle: true,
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
    this.selectionFixed = false,
    this.onBackfillEditions,
  });
  final LibraryCatalog catalog;
  final List<LibraryEntry> entries;
  final bool singleBooks;
  final Shelf? currentShelf;
  final bool selectionFixed;
  final Future<bool> Function(Iterable<LibraryEntry>)? onBackfillEditions;
  @override
  State<ShelfBatchScreen> createState() => _ShelfBatchScreenState();
}

class _ShelfBatchScreenState extends State<ShelfBatchScreen> {
  late final _selected = widget.selectionFixed
      ? _groups.keys.toSet()
      : <String>{};
  ShelfId? _target;
  bool _busy = false;
  bool _fillingEditions = false;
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
        widget.catalog.updateShelfMembership(
          shelfId,
          series: _selected.map((key) => _groups[key]!.first.series.id),
          included: !remove,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        cnShowNotice(
          context,
          const CNNotice(title: '书架操作失败，请重试。', kind: CNNoticeKind.error),
          replaceCurrent: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fillEditions() async {
    final fill = widget.onBackfillEditions;
    if (fill == null || _busy || _selected.isEmpty) return;
    setState(() {
      _busy = true;
      _fillingEditions = true;
    });
    try {
      final updated = await fill(_selected.expand((key) => _groups[key]!));
      if (mounted && updated) Navigator.pop(context, true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _fillingEditions = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final shelves = widget.catalog.shelves;
    final rows = _groups.entries.toList();
    final title = widget.selectionFixed ? '管理所选漫画' : '批量管理漫画';
    return Scaffold(
      appBar: CNCompactWindowToolbar.usesCompactLayout(context)
          ? LibraryCompactWindowToolbar(
              onBack: () => Navigator.maybePop(context),
              title: Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              actions: const [],
            )
          : AppBar(title: Text(title)),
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
                if (!widget.selectionFixed)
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
                  child: CNDropdownButtonFormField<ShelfId>(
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
                if (widget.onBackfillEditions != null)
                  TextButton(
                    onPressed: _busy || _selected.isEmpty
                        ? null
                        : _fillEditions,
                    child: Text(_fillingEditions ? '正在识别目录版别…' : '从目录补齐版别'),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              widget.singleBooks
                  ? '按文件选择，不会带入同系列的其他卷或版本。'
                  : '按系列选择，加入或移出均作用于整个系列，不受当前筛选条件限制。加入后也会收录后续新卷。',
            ),
          ),
          if (shelves.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text('请先在侧栏新建书架。'),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index], entry = row.value.first;
                final title = Text(
                  widget.singleBooks
                      ? singleBookDisplayName(entry)
                      : entry.series.title,
                );
                final tags = widget.singleBooks
                    ? editionLabelsForEntry(entry)
                    : const <String>[];
                final subtitle = tags.isNotEmpty
                    ? EditionTags.labels(tags)
                    : Text(
                        widget.singleBooks
                            ? entry.document.title ?? entry.document.format.name
                            : '当前列表显示 ${row.value.length} 个文件 · 操作整个系列',
                      );
                return widget.selectionFixed
                    ? ListTile(title: title, subtitle: subtitle)
                    : CNCheckboxListTile(
                        title: title,
                        subtitle: subtitle,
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
