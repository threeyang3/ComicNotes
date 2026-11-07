import 'dart:async';

import '../discovery/discovery_screen.dart';
import '../library/document_edition_editor.dart' show fileEdition;
import '../library/import_title.dart';
import '../library/volume_display_name.dart';
import 'package:comicnotes_application/comicnotes_application.dart'
    show remoteDocumentFormat;
import 'package:flutter/material.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'sources_controller.dart';
import 'source_errors.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({
    super.key,
    required this.controller,
    this.onSettings,
    required this.onShow,
    this.onOpenSeries,
  });
  final SourcesController controller;
  final VoidCallback? onSettings;
  final ValueChanged<LibraryEntry> onShow;
  final ValueChanged<String>? onOpenSeries;
  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  SourcesController get model => widget.controller;
  int _navigation = 0;
  String _query = '';
  final _search = TextEditingController();
  final _selected = <SourceLocator>{};
  void _navigate() {
    ++_navigation;
    _selected.clear();
    _query = '';
    _search.clear();
  }

  List<SourceEntry> get _visible => model.entries
      .where(
        (entry) =>
            (entry.kind == SourceEntryKind.directory || _selectable(entry)) &&
            (model.quarkSearchQuery == _query.trim() ||
                entry.name.toLowerCase().contains(_query.toLowerCase())),
      )
      .toList();
  bool _selectable(SourceEntry entry) =>
      entry.kind == SourceEntryKind.file &&
      remoteDocumentFormat(entry.name) != null;

  Future<_AddDraft?> _showRemoteDraft(_AddRemoteDialog dialog) async {
    if (!CNNativeForms.available) {
      return showDialog<_AddDraft>(context: context, builder: (_) => dialog);
    }
    final matches = dialog.catalog.seriesSummaries
        .where((s) => s.series.title.trim() == dialog.suggestedSeries.trim())
        .toList();
    final selected = matches.length == 1 ? matches.single.series.id.value : '';
    final title = dialog.initialVolumeTitle;
    final seriesTitle = matches.length == 1
        ? matches.single.series.title
        : dialog.suggestedSeries;
    final values = await CNNativeForms.show(
      title: dialog.count == null ? '加入资料库' : '导入 ${dialog.count} 本漫画',
      message: [
        ?dialog.folderMessage,
        '加入书库后后台准备页数和封面，打开时优先加载。',
        '初始预览（按所选系列统一命名）',
        for (final (file, hint) in dialog.books.take(3))
          '${_previewTitle(seriesTitle, hint)}\n${_previewDetails(file, hint)}',
        if (dialog.books.length > 3) '另有 ${dialog.books.length - 3} 本',
      ].join('\n\n'),
      submit: '加入书库',
      fields: [
        {
          'id': 'series',
          'label': '目标系列',
          'value': selected,
          'options': [
            {'value': '', 'label': '新建系列'},
            for (final s in dialog.catalog.seriesSummaries)
              {'value': s.series.id.value, 'label': s.series.title},
          ],
        },
        {
          'id': 'newSeries',
          'label': '新系列名称（仅新建时填写）',
          'value': dialog.suggestedSeries,
          'requiredWhen': 'series',
        },
        if (dialog.count == null)
          {'id': 'title', 'label': '卷册标题', 'value': title, 'required': true},
      ],
    );
    if (values == null) return null;
    final series = values['series'] as String;
    return _AddDraft(
      values['title'] as String? ?? title,
      series.isEmpty ? null : SeriesId(series),
      values['newSeries'] as String,
    );
  }

  Future<void> _addSelected() async {
    final files = model.entries
        .where((e) => _selected.contains(e.locator))
        .toList();
    if (files.isEmpty) return;
    final books = [for (final file in files) (file, model.importTitle(file))];
    final series = books.map((book) => book.$2.series).toSet();
    await _confirmBatch(
      books,
      series.length == 1
          ? series.single
          : model.path.length > 1
          ? ImportTitle.parse(model.path.last.name).series
          : books.first.$2.series,
    );
  }

  Future<void> _addFolder(DirectoryCrumb folder) async {
    final navigation = _navigation;
    final binding = model.browsingBinding;
    final books = await model.collectFolder(folder);
    if (!mounted ||
        navigation != _navigation ||
        !identical(binding, model.browsingBinding) ||
        books == null) {
      return;
    }
    if (books.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('此文件夹及其子文件夹没有可导入的漫画。')));
      return;
    }
    final series = books.map((book) => book.$2.series).toSet();
    await _confirmBatch(
      books,
      series.length == 1
          ? series.single
          : ImportTitle.parse(folder.name).series,
      folderName: folder.name,
    );
  }

  Future<void> _confirmBatch(
    List<(SourceEntry, ImportTitle)> books,
    String suggestedSeries, {
    String? folderName,
  }) async {
    final navigation = _navigation;
    final binding = model.browsingBinding;
    final draft = await _showRemoteDraft(
      _AddRemoteDialog(
        books: books,
        catalog: model.catalog,
        suggestedSeries: suggestedSeries,
        count: books.length,
        folderName: folderName,
      ),
    );
    if (draft == null ||
        !mounted ||
        navigation != _navigation ||
        !identical(binding, model.browsingBinding)) {
      return;
    }
    final files = [for (final (file, _) in books) file];
    final results = await model.addBatch(
      files,
      seriesId: draft.series,
      newSeriesTitle: draft.newSeries,
      hints: {for (final (file, hint) in books) file.locator: hint},
    );
    if (!mounted ||
        navigation != _navigation ||
        !identical(binding, model.browsingBinding)) {
      return;
    }
    setState(() {
      for (final item in results) {
        if (item.result != null) _selected.remove(item.file.locator);
      }
    });
    final added = results.where((r) => r.result?.created == true).length;
    final existing = results.where((r) => r.result?.created == false).length;
    final failed = results.where((r) => r.error != null).length;
    if (CNNativeForms.available) {
      await CNNativePanel(
        title: '导入结果',
        items: [
          {
            'type': 'heading',
            'label':
                '新增 $added 本，已在资料库 $existing 本，失败 $failed 本，未处理 ${files.length - results.length} 本。',
          },
          for (final item in results) {'label': _batchResultLabel(item)},
        ],
        onAction: (_, _) async {},
      ).show();
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('导入结果'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '新增 $added 本，已在资料库 $existing 本，失败 $failed 本，未处理 ${files.length - results.length} 本。',
                ),
                const SizedBox(height: 12),
                for (final item in results)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(_batchResultLabel(item)),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    ++_navigation;
    _search.dispose();
    model.leave();
    super.dispose();
  }

  Future<void> _add(SourceEntry entry) async {
    final navigation = _navigation;
    final selection = model.selected;
    final hint = model.importTitle(entry);
    final draft = await _showRemoteDraft(
      _AddRemoteDialog(
        books: [(entry, hint)],
        catalog: model.catalog,
        suggestedSeries: hint.series,
      ),
    );
    if (draft == null ||
        !mounted ||
        navigation != _navigation ||
        selection != model.selected) {
      return;
    }
    final result = await model.add(
      entry,
      title: draft.title,
      seriesId: draft.series,
      newSeriesTitle: draft.newSeries,
    );
    if (!mounted ||
        navigation != _navigation ||
        selection != model.selected ||
        result == null) {
      return;
    }
    widget.onShow(result.entry);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: model,
    builder: (context, _) {
      final visible = _visible;
      final palette = CNPalette.of(context);
      final selectable = visible.where(_selectable).toList();
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '网盘来源',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.5,
                    ),
                  ),
                ),
                if (model.discovery != null)
                  CNGlass(
                    background: false,
                    child: PopupMenuButton<String>(
                      tooltip: '漫画目录',
                      icon: const Icon(
                        CupertinoIcons.folder_badge_plus,
                        size: 20,
                      ),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'add',
                          enabled:
                              model.selected != null && model.path.isNotEmpty,
                          child: const Text('添加为漫画目录'),
                        ),
                        const PopupMenuItem(
                          value: 'manage',
                          child: Text('管理漫画目录'),
                        ),
                      ],
                      onSelected: (action) {
                        if (!context.mounted) return;
                        final discovery = model.discovery!;
                        String? root;
                        if (action == 'add' &&
                            model.selected != null &&
                            model.path.isNotEmpty) {
                          root = discovery
                              .add(
                                model.selected!.value,
                                model.path.last.locator.value,
                                model.path.last.name,
                              )
                              .id;
                        }
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DiscoveryScreen(
                              controller: discovery,
                              initialRoot: root,
                              onOpenSeries: widget.onOpenSeries,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                IconButton(
                  tooltip: '刷新目录',
                  onPressed: model.selected == null || model.adding
                      ? null
                      : () {
                          _navigate();
                          model.refresh();
                        },
                  icon: const Icon(CupertinoIcons.arrow_clockwise, size: 19),
                ),
              ],
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final accounts = Wrap(
                  spacing: 6,
                  children: [
                    for (final source in model.sources)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          backgroundColor: source.id == model.selected
                              ? palette.hover
                              : null,
                          foregroundColor: palette.textPrimary,
                          textStyle: const TextStyle(fontSize: 13),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        icon: Icon(
                          CupertinoIcons.cloud,
                          size: 18,
                          color: palette.accent,
                        ),
                        label: Text(
                          [
                            source.name,
                            if (source.providerLabel case final provider?
                                when provider != source.name)
                              provider,
                            model.available(source.id) ? '可浏览' : source.status,
                          ].join(' · '),
                        ),
                        onPressed: model.adding
                            ? null
                            : () {
                                _navigate();
                                model.select(source);
                              },
                      ),
                  ],
                );
                final search = SizedBox(
                  height: 34,
                  child: TextField(
                    controller: _search,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: model.canSearchQuark ? '筛选目录，回车搜索全盘' : '搜索当前目录',
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: palette.textTertiary,
                      ),
                      prefixIcon: Icon(
                        CupertinoIcons.search,
                        size: 16,
                        color: palette.textSecondary,
                      ),
                      prefixIconConstraints: const BoxConstraints(minWidth: 34),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除搜索',
                              padding: EdgeInsets.zero,
                              icon: const Icon(
                                CupertinoIcons.xmark_circle_fill,
                                size: 15,
                              ),
                              onPressed: () {
                                setState(() {
                                  _query = '';
                                  _search.clear();
                                  _selected.clear();
                                });
                                if (model.quarkSearchQuery != null) {
                                  unawaited(model.searchQuark(''));
                                }
                              },
                            ),
                      filled: true,
                      fillColor: palette.hover,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: palette.accent, width: 1),
                      ),
                    ),
                    onChanged: (value) => setState(() => _query = value),
                    onSubmitted: model.canSearchQuark && !model.adding
                        ? (value) {
                            setState(_selected.clear);
                            unawaited(model.searchQuark(value));
                          }
                        : null,
                  ),
                );
                if (model.selected == null) return accounts;
                if (constraints.maxWidth < 540) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [accounts, const SizedBox(height: 8), search],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: accounts),
                    const SizedBox(width: 16),
                    SizedBox(width: 230, child: search),
                  ],
                );
              },
            ),
            if (model.sources.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  model.restoring ? '正在恢复来源，请稍候…' : '在设置中连接网盘账号后即可浏览漫画。',
                ),
              ),
            const SizedBox(height: 12),
            if (model.quarkSearchQuery case final query?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('夸克网盘搜索「$query」 · 显示首批结果'),
              ),
            if (model.path.isNotEmpty)
              SizedBox(
                height: 36,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '上一级',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 30,
                        height: 30,
                      ),
                      onPressed: model.adding || model.path.length < 2
                          ? null
                          : () {
                              _navigate();
                              model.goTo(model.path.length - 2);
                            },
                      icon: const Icon(CupertinoIcons.chevron_left, size: 15),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        reverse: true,
                        child: Row(
                          children: [
                            for (var i = 0; i < model.path.length; i++) ...[
                              if (i > 0)
                                Icon(
                                  CupertinoIcons.chevron_right,
                                  size: 10,
                                  color: palette.textTertiary,
                                ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: i == model.path.length - 1
                                      ? palette.textPrimary
                                      : palette.textSecondary,
                                  textStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: i == model.path.length - 1
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  minimumSize: const Size(0, 30),
                                ),
                                onPressed: model.adding
                                    ? null
                                    : () {
                                        _navigate();
                                        model.goTo(i);
                                      },
                                child: Text(model.path[i].name),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            if (model.selected != null)
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: palette.separator)),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 26),
                    Expanded(
                      child: Text(
                        '名称',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 76,
                      child: Text(
                        '大小',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    SizedBox(
                      width: 126,
                      child: Text(
                        '状态',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (model.adding)
              Column(
                children: [
                  const LinearProgressIndicator(minHeight: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          model.scanningFolder
                              ? '正在查找文件夹中的漫画…'
                              : model.batchTotal == 0
                              ? '正在加入书库…'
                              : '正在导入 ${model.batchCompleted + 1} / ${model.batchTotal} · ${model.importingName ?? ''}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: model.cancelAdd,
                        child: const Text('取消添加'),
                      ),
                    ],
                  ),
                ],
              ),
            if (model.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(model.error!, style: const TextStyle(fontSize: 13)),
              ),
            Expanded(
              child: switch (model.state) {
                DirectoryState.loading => const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                DirectoryState.empty => const CNEmptyState(
                  title: '空目录',
                  description: '此目录中没有文件。',
                ),
                DirectoryState.idle => CNEmptyState(
                  title: model.sources.isEmpty ? '尚无网盘来源' : '选择一个来源',
                  description: '浏览并添加网盘中的漫画。',
                  primaryAction:
                      model.sources.isEmpty &&
                          !model.restoring &&
                          widget.onSettings != null
                      ? FilledButton(
                          onPressed: widget.onSettings,
                          child: const Text('打开数据与账号设置'),
                        )
                      : null,
                ),
                DirectoryState.error => Center(
                  child: TextButton(
                    onPressed: model.selected == null
                        ? widget.onSettings
                        : model.refresh,
                    child: Text(model.selected == null ? '打开数据与账号设置' : '重试'),
                  ),
                ),
                DirectoryState.ready =>
                  visible.isEmpty
                      ? CNEmptyState(
                          title: _query.isEmpty ? '此目录没有漫画' : '没有匹配的文件',
                          description: _query.isEmpty
                              ? '可以返回上一级浏览其他文件夹。'
                              : '试试其他名称，搜索仅限当前目录。',
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: visible.length,
                          itemBuilder: (context, index) =>
                              _fileRow(visible[index], index, palette),
                        ),
              },
            ),
            Container(
              constraints: const BoxConstraints(minHeight: 42),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: palette.separator)),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      _selected.isEmpty
                          ? '${visible.length} 个项目'
                          : '已选择 ${_selected.length} 本',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (model.path.length > 1)
                        TextButton(
                          onPressed:
                              model.adding ||
                                  (model.state != DirectoryState.ready &&
                                      model.state != DirectoryState.empty)
                              ? null
                              : () => _addFolder(model.path.last),
                          child: const Text(
                            '导入当前文件夹',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      if (selectable.isNotEmpty)
                        TextButton(
                          onPressed: model.adding
                              ? null
                              : () => setState(
                                  () => _selected.addAll(
                                    selectable.map((e) => e.locator),
                                  ),
                                ),
                          child: const Text(
                            '选择可导入漫画',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      if (_selected.isNotEmpty) ...[
                        TextButton(
                          onPressed: model.adding
                              ? null
                              : () => setState(_selected.clear),
                          child: const Text(
                            '清除选择',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        FilledButton(
                          onPressed: model.adding ? null : _addSelected,
                          child: Text(
                            '导入所选 ${_selected.length} 本',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                      Tooltip(
                        message:
                            'CBZ、图片 EPUB 按需读取；MOBI 打开需完整校验，PDF 首开需缓存整本。均可下载离线副本。',
                        child: Icon(
                          CupertinoIcons.info_circle,
                          size: 16,
                          color: palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _fileRow(SourceEntry entry, int index, CNPalette palette) {
    final directory = entry.kind == SourceEntryKind.directory;
    final modified = entry.modifiedAt?.toLocal();
    final date = modified == null || !model.canSearchQuark
        ? null
        : MaterialLocalizations.of(context).formatShortDate(modified);
    final supported = _selectable(entry);
    LibraryEntry? existing;
    String? issue;
    try {
      existing = model.existing(entry);
    } catch (error) {
      issue = sourceMessage(error);
    }
    final saved = existing;
    final enabled = issue == null && !model.adding;
    final VoidCallback? action = !enabled
        ? null
        : directory
        ? () {
            _navigate();
            model.enter(entry);
          }
        : saved != null
        ? () => widget.onShow(saved)
        : supported
        ? () => _add(entry)
        : null;
    final selected = _selected.contains(entry.locator);
    return Material(
      color: selected
          ? palette.selected
          : index.isOdd
          ? palette.hover.withValues(alpha: .35)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: action,
        hoverColor: palette.hover,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                if (supported)
                  SizedBox(
                    width: 28,
                    child: Checkbox(
                      value: selected,
                      visualDensity: VisualDensity.compact,
                      onChanged: model.adding
                          ? null
                          : (checked) => setState(() {
                              if (checked == true) {
                                _selected.add(entry.locator);
                              } else {
                                _selected.remove(entry.locator);
                              }
                            }),
                    ),
                  )
                else
                  const SizedBox(width: 28),
                Icon(
                  directory
                      ? CupertinoIcons.folder_fill
                      : supported
                      ? CupertinoIcons.doc_richtext
                      : CupertinoIcons.doc,
                  size: 22,
                  color: directory ? palette.accent : palette.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Tooltip(
                    message: issue ?? entry.path ?? entry.name,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.textPrimary,
                          ),
                        ),
                        if (date != null)
                          Text(
                            '修改于 $date',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.textTertiary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 76,
                  child: Text(
                    directory ? '—' : _fileSize(entry.size),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12, color: palette.textTertiary),
                  ),
                ),
                const SizedBox(width: 24),
                SizedBox(
                  width: 126,
                  child: directory
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                textStyle: const TextStyle(fontSize: 12),
                              ),
                              onPressed: enabled
                                  ? () => _addFolder(
                                      DirectoryCrumb(entry.name, entry.locator),
                                    )
                                  : null,
                              child: const Text('导入文件夹'),
                            ),
                            Icon(
                              CupertinoIcons.chevron_right,
                              size: 12,
                              color: palette.textTertiary,
                            ),
                          ],
                        )
                      : issue != null
                      ? Text(
                          '匹配冲突',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary,
                          ),
                        )
                      : supported || saved != null
                      ? TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            textStyle: const TextStyle(fontSize: 12),
                          ),
                          onPressed: action,
                          child: Text(
                            saved != null ? '已入库 · 在资料库显示' : '加入资料库',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        )
                      : Text(
                          '暂不支持',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textTertiary,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _fileSize(int? bytes) {
    if (bytes == null) return '—';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

String _batchResultLabel(BatchImportItem item) {
  final result = item.result;
  if (result == null) return '${item.file.name}\n${item.error}';
  return [
    volumeDisplayName(result.entry, includeSeries: true),
    [
      ?fileEdition(result.entry),
      result.entry.document.format.name.toUpperCase(),
    ].join(' · '),
    '原文件：${item.file.name}',
    result.created ? '已加入书库' : '已在资料库，保留原有系列与进度',
  ].join('\n');
}

String _previewTitle(String series, ImportTitle hint, {String? editedTitle}) {
  final title = editedTitle?.trim() ?? hint.publication;
  final number = editedTitle == null
      ? hint.number
      : ImportTitle.parse(title).number;
  return ImportTitle.displayName(series, title, number);
}

String _previewDetails(
  SourceEntry file,
  ImportTitle hint, {
  String? editedTitle,
}) {
  final format = remoteDocumentFormat(file.name);
  final number = editedTitle == null
      ? hint.number
      : ImportTitle.parse(editedTitle).number;
  return [
    [
      ?hint.edition,
      if (format != null) format.name.toUpperCase(),
      if (number == null) '卷号待确认',
    ].join(' · '),
    '原文件：${file.name}',
  ].join('\n');
}

class _AddDraft {
  _AddDraft(this.title, this.series, this.newSeries);
  final String title;
  final SeriesId? series;
  final String? newSeries;
}

class _AddRemoteDialog extends StatefulWidget {
  const _AddRemoteDialog({
    required this.books,
    required this.catalog,
    required this.suggestedSeries,
    this.count,
    this.folderName,
  });
  final List<(SourceEntry, ImportTitle)> books;
  final LibraryCatalog catalog;
  final String suggestedSeries;
  final int? count;
  final String? folderName;
  String? get folderMessage =>
      folderName == null ? null : '来自「$folderName」，包含子文件夹中的漫画。';
  String get initialVolumeTitle {
    final hint = books.first.$2;
    final edition = hint.edition;
    return edition == null
        ? hint.publication
        : hint.publication.replaceFirst('$edition · ', '');
  }

  @override
  State<_AddRemoteDialog> createState() => _AddRemoteDialogState();
}

class _AddRemoteDialogState extends State<_AddRemoteDialog> {
  late final _title = TextEditingController(text: widget.initialVolumeTitle);
  late final _series = TextEditingController(text: widget.suggestedSeries);
  final _form = GlobalKey<FormState>();
  SeriesId? _selected;
  @override
  void initState() {
    super.initState();
    final matches = widget.catalog.seriesSummaries
        .where((s) => s.series.title.trim() == widget.suggestedSeries.trim())
        .toList();
    if (matches.length == 1) _selected = matches.single.series.id;
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(
        context,
        _AddDraft(_title.text.trim(), _selected, _series.text.trim()),
      );
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _series.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedSeries = widget.catalog.seriesSummaries
        .where((s) => s.series.id == _selected)
        .firstOrNull
        ?.series
        .title;
    final previewSeries = selectedSeries ?? _series.text.trim();
    final editedTitle = widget.count == null ? _title.text : null;
    return CNDialog(
      title: Text(widget.count == null ? '加入资料库' : '导入 ${widget.count} 本漫画'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.folderMessage case final message?) ...[
                  Text(message),
                  const SizedBox(height: 8),
                ],
                const Text('加入书库后后台准备页数和封面，打开时优先加载。在线阅读需要联网。'),
                const SizedBox(height: 20),
                DropdownButtonFormField<SeriesId>(
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '目标系列'),
                  initialValue: _selected,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('新建系列')),
                    for (final summary in widget.catalog.seriesSummaries)
                      DropdownMenuItem(
                        value: summary.series.id,
                        child: Text(
                          summary.series.title,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => setState(() => _selected = id),
                ),
                if (_selected == null) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _series,
                    decoration: const InputDecoration(labelText: '新系列标题'),
                    onChanged: (_) => setState(() {}),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? '请填写标题' : null,
                  ),
                ],
                if (widget.count == null) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _title,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: '卷册标题'),
                    onChanged: (_) => setState(() {}),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? '请填写标题' : null,
                    onFieldSubmitted: (_) => _submit(),
                  ),
                ],
                const SizedBox(height: 16),
                for (final (file, hint) in widget.books.take(3))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _previewTitle(
                        previewSeries,
                        hint,
                        editedTitle: editedTitle,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      _previewDetails(file, hint, editedTitle: editedTitle),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (widget.books.length > 3)
                  Text('另有 ${widget.books.length - 3} 本'),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('加入书库')),
      ],
    );
  }
}
