import 'dart:async';

import '../accounts/cloud_provider_mark.dart';
import '../discovery/discovery_screen.dart';
import '../documents/document_capabilities.dart';
import '../library/document_edition_editor.dart' show fileEdition;
import '../library/import_title.dart';
import '../library/library_window_toolbar.dart'
    show LibraryPageHeading, LibraryPageTools, LibraryPageToolsBuilder;
import '../library/volume_display_name.dart';
import '../folders/folder_settings_scope.dart';
import '../folders/folder_settings_editor.dart';
import '../privacy/privacy_space_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart'
    show SourceBinding, remoteDocumentFormat;
import 'package:flutter/material.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'sources_controller.dart';
import 'source_errors.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'sources_phone.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({
    super.key,
    required this.controller,
    this.onSettings,
    this.onOnlineCatalogs,
    this.onReadTemporary,
    required this.onShow,
    this.onOpenSeries,
    this.pageTools,
    this.showHeading = true,
    this.capabilities = DocumentCapabilities.all,
    this.phone = false,
    this.privacy,
  });
  final SourcesController controller;
  final VoidCallback? onSettings;
  final VoidCallback? onOnlineCatalogs;
  final Future<void> Function(
    SourceBinding binding,
    SourceEntry file,
    bool Function() isCurrent,
  )?
  onReadTemporary;
  final ValueChanged<LibraryEntry> onShow;
  final ValueChanged<String>? onOpenSeries;
  final LibraryPageToolsBuilder? pageTools;
  final bool showHeading;
  final DocumentCapabilities capabilities;
  final bool phone;
  final PrivacySpaceController? privacy;
  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  SourcesController get model => widget.controller;
  int _navigation = 0;
  String _query = '';
  final _search = TextEditingController();
  final _sourceScroll = ScrollController();
  final _selected = <SourceLocator>{};
  bool _phoneSelecting = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    model.folderPreferences = FolderSettingsScope.maybeOf(context)?.store;
  }

  void _navigate() {
    ++_navigation;
    _selected.clear();
    _phoneSelecting = false;
    _query = '';
    _search.clear();
    if (widget.phone) {
      FocusManager.instance.primaryFocus?.unfocus();
      if (_sourceScroll.hasClients) _sourceScroll.jumpTo(0);
    }
  }

  List<SourceEntry> get _visible => model.entries
      .where(
        (entry) =>
            (entry.kind == SourceEntryKind.directory ||
                remoteDocumentFormat(entry.name) != null) &&
            _isPublicSourceEntry(entry) &&
            (model.quarkSearchQuery == _query.trim() ||
                entry.name.toLowerCase().contains(_query.toLowerCase())),
      )
      .toList();

  bool _isPublicSourceEntry(SourceEntry entry) {
    final privacy = widget.privacy;
    if (privacy == null || entry.kind != SourceEntryKind.file) return true;
    if (privacy.unavailable) return false;
    if (privacy.hiddenSeriesIds.isEmpty) return true;
    try {
      final match = model.existing(entry);
      return match == null || !privacy.isPrivate(match.series.id);
    } catch (_) {
      return false;
    }
  }

  bool _selectable(SourceEntry entry) {
    final format = remoteDocumentFormat(entry.name);
    return entry.kind == SourceEntryKind.file &&
        format != null &&
        _isPublicSourceEntry(entry) &&
        widget.capabilities.supports(format);
  }

  Future<_AddDraft?> _showRemoteDraft(_AddRemoteDialog dialog) async {
    if (widget.phone) {
      return showModalBottomSheet<_AddDraft>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: CNPalette.of(context).surfaceElevated,
        builder: (_) => dialog,
      );
    }
    if (!CNNativeForms.available || widget.privacy?.configured == true) {
      return showDialog<_AddDraft>(context: context, builder: (_) => dialog);
    }
    final matches = dialog.publicSeries
        .where((s) => s.series.title.trim() == dialog.suggestedSeries.trim())
        .toList();
    final selected = matches.length == 1 ? matches.single.series.id.value : '';
    final title = dialog.initialVolumeTitle;
    final seriesTitle = matches.length == 1
        ? matches.single.series.title
        : dialog.suggestedSeries;
    final values = await CNNativeForms.show(
      title: dialog.count == null
          ? tr('加入资料库')
          : trf('导入 {count} 本漫画', {'count': dialog.count}),
      message: [
        ?dialog.folderMessage,
        tr('加入书库后后台准备页数和封面，打开时优先加载。'),
        tr('初始预览（按所选系列统一命名）'),
        for (final (file, hint) in dialog.books.take(3))
          '${_previewTitle(seriesTitle, hint)}\n${_previewDetails(file, hint)}',
        if (dialog.books.length > 3)
          trf('另有 {booksLength} 本', {'booksLength': dialog.books.length - 3}),
      ].join('\n\n'),
      submit: tr('加入书库'),
      fields: [
        {
          'id': 'series',
          'label': '目标系列',
          'value': selected,
          'options': [
            {'value': '', 'label': tr('新建系列')},
            for (final s in dialog.publicSeries)
              {'value': s.series.id.value, 'label': s.series.title},
          ],
        },
        {
          'id': 'newSeries',
          'label': tr('新系列名称（仅新建时填写）'),
          'value': dialog.suggestedSeries,
          'requiredWhen': 'series',
        },
        if (dialog.count == null)
          {
            'id': 'title',
            'label': tr('卷册标题'),
            'value': title,
            'required': true,
          },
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
        .where((e) => _selected.contains(e.locator) && _selectable(e))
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
    final collected = await model.collectFolder(folder);
    if (!mounted ||
        navigation != _navigation ||
        !identical(binding, model.browsingBinding) ||
        collected == null) {
      return;
    }
    final books = collected.where((book) => _selectable(book.$1)).toList();
    if (books.isEmpty) {
      cnShowNotice(
        context,
        CNNotice(title: tr('此文件夹及其子文件夹没有可导入的漫画。'), kind: CNNoticeKind.info),
        replaceCurrent: true,
      );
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
        phone: widget.phone,
        privacy: widget.privacy,
      ),
    );
    if (draft == null ||
        !mounted ||
        navigation != _navigation ||
        books.any((book) => !_isPublicSourceEntry(book.$1)) ||
        (draft.series != null &&
            widget.privacy?.isPrivate(draft.series!) == true) ||
        !identical(binding, model.browsingBinding)) {
      return;
    }
    final files = [for (final (file, _) in books) file];
    final results = await model.addBatch(
      files,
      preferences: FolderSettingsScope.maybeOf(context)?.store,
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
      if (_selected.isEmpty) _phoneSelecting = false;
    });
    final added = results.where((r) => r.result?.created == true).length;
    final existing = results.where((r) => r.result?.created == false).length;
    final failed = results.where((r) => r.error != null).length;
    if (CNNativeForms.available) {
      await CNNativePanel(
        title: tr('导入结果'),
        items: [
          {
            'type': 'heading',
            'label': trf(
              '新增 {added} 本，已在资料库 {existing} 本，失败 {failed} 本，未处理 {resultsLength} 本。',
              {
                'added': added,
                'existing': existing,
                'failed': failed,
                'resultsLength': files.length - results.length,
              },
            ),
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
        title: Text(tr('导入结果')),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trf(
                    '新增 {added} 本，已在资料库 {existing} 本，失败 {failed} 本，未处理 {resultsLength} 本。',
                    {
                      'added': added,
                      'existing': existing,
                      'failed': failed,
                      'resultsLength': files.length - results.length,
                    },
                  ),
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
            child: Text(tr('完成')),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    ++_navigation;
    _search.dispose();
    _sourceScroll.dispose();
    model.leave();
    super.dispose();
  }

  Future<void> _add(SourceEntry entry) async {
    if (!_selectable(entry)) return;
    final navigation = _navigation;
    final binding = model.browsingBinding;
    final hint = model.importTitle(entry);
    final draft = await _showRemoteDraft(
      _AddRemoteDialog(
        books: [(entry, hint)],
        catalog: model.catalog,
        suggestedSeries: hint.series,
        phone: widget.phone,
        privacy: widget.privacy,
      ),
    );
    if (draft == null ||
        !mounted ||
        navigation != _navigation ||
        (draft.series != null &&
            widget.privacy?.isPrivate(draft.series!) == true) ||
        !identical(binding, model.browsingBinding)) {
      return;
    }
    if (!_isPublicSourceEntry(entry)) return;
    final result = await model.add(
      entry,
      preferences: FolderSettingsScope.maybeOf(context)?.store,
      title: draft.title,
      seriesId: draft.series,
      newSeriesTitle: draft.newSeries,
    );
    if (!mounted ||
        navigation != _navigation ||
        !identical(binding, model.browsingBinding) ||
        result == null) {
      return;
    }
    if (widget.privacy?.isPrivate(result.entry.series.id) != true) {
      widget.onShow(result.entry);
    }
  }

  static const _pageInsets = EdgeInsets.fromLTRB(24, 20, 24, 12);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _buildBrowser(compact: constraints.deflate(_pageInsets).maxWidth < 520),
  );

  Widget _buildBrowser({required bool compact}) => AnimatedBuilder(
    animation: Listenable.merge([model, widget.privacy]),
    builder: (context, _) {
      final directoryReady = model.state == DirectoryState.ready;
      if (_selected.isNotEmpty &&
          (directoryReady || model.state == DirectoryState.empty)) {
        _selected.retainAll(
          model.entries.where(_selectable).map((e) => e.locator),
        );
      }
      final visible = _visible;
      final palette = CNPalette.of(context);
      final selectable = visible.where(_selectable).toList();
      final sources = model.sources;
      final hasDirectoryBinding = model.browsingBinding != null;
      final empty = _directoryEmptyState(
        visible,
        palette,
        hasSources: sources.isNotEmpty,
      );
      if (widget.phone) {
        return _phoneBrowser(sources, visible, selectable, palette, empty);
      }
      const heading = Text(
        '网盘来源',
        style: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w700,
          letterSpacing: -.5,
        ),
      );
      final touchStyle = widget.pageTools == null
          ? null
          : LibraryPageTools.buttonStyle(context);
      final actions = [
        if (widget.onOnlineCatalogs != null)
          IconButton(
            tooltip: tr('在线书库（OPDS）'),
            style: touchStyle,
            onPressed: widget.onOnlineCatalogs,
            icon: const Icon(CupertinoIcons.globe, size: 20),
          ),
        if (model.discovery != null)
          CNPopupMenuButton<String>(
            tooltip: tr('漫画目录'),
            style: touchStyle,
            icon: const Icon(CupertinoIcons.folder_badge_plus, size: 20),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'add',
                enabled: hasDirectoryBinding && model.path.isNotEmpty,
                child: Text(tr('添加为漫画目录')),
              ),
              PopupMenuItem(value: 'manage', child: Text(tr('管理漫画目录'))),
            ],
            onSelected: (action) => _openDiscovery(add: action == 'add'),
          ),
        if (sources.isNotEmpty && widget.onSettings != null)
          IconButton(
            tooltip: tr('管理网盘账号'),
            style: touchStyle,
            onPressed: model.adding ? null : widget.onSettings,
            icon: const Icon(CupertinoIcons.person_crop_circle, size: 19),
          ),
        IconButton(
          tooltip: tr('刷新目录'),
          style: touchStyle,
          onPressed: !hasDirectoryBinding || model.adding
              ? null
              : () {
                  _navigate();
                  model.refresh();
                },
          icon: const Icon(CupertinoIcons.arrow_clockwise, size: 19),
        ),
      ];
      return Padding(
        padding: _pageInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.pageTools case final buildTools?)
              LibraryPageHeading(
                heading: heading,
                buildTools: buildTools,
                actions: actions,
              )
            else
              Row(
                children: [
                  if (widget.showHeading)
                    const Expanded(child: heading)
                  else
                    const Spacer(),
                  CNMacControlGroup(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: actions,
                    ),
                  ),
                ],
              ),
            if (sources.isNotEmpty) ...[
              const SizedBox(height: 14),
              _sourcePicker(sources, palette),
            ],
            if (model.selected != null) ...[
              const SizedBox(height: 12),
              _directoryToolbar(palette, compact: compact),
              if (model.quarkSearchQuery case final query?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    trf('全盘搜索：{query}（首批结果）', {'query': query}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              if (hasDirectoryBinding) ...[
                const SizedBox(height: 12),
                _tableHeader(palette, compact: compact),
              ],
            ],
            if (model.adding) _importProgress(),
            if (model.error case final message?
                when model.state != DirectoryState.error)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(message, style: const TextStyle(fontSize: 13)),
              ),
            Expanded(
              child:
                  empty ??
                  ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: visible.length,
                    itemBuilder: (context, index) => _fileRow(
                      visible[index],
                      index,
                      palette,
                      compact: compact,
                    ),
                  ),
            ),
            if (hasDirectoryBinding)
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
                            ? trf('{visibleLength} 个项目', {
                                'visibleLength': visible.length,
                              })
                            : trf('已选择 {_selectedLength} 本', {
                                '_selectedLength': _selected.length,
                              }),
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
                            child: Text(
                              tr('导入当前文件夹'),
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        if (selectable.isNotEmpty)
                          TextButton(
                            onPressed: model.adding
                                ? null
                                : () => _selectAll(selectable),
                            child: Text(
                              tr('选择可导入漫画'),
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        if (_selected.isNotEmpty) ...[
                          TextButton(
                            onPressed: model.adding
                                ? null
                                : () => setState(_selected.clear),
                            child: Text(
                              tr('清除选择'),
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                          FilledButton(
                            onPressed: model.adding || !directoryReady
                                ? null
                                : _addSelected,
                            child: Text(
                              trf('导入所选 {_selectedLength} 本', {
                                '_selectedLength': _selected.length,
                              }),
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                        Tooltip(
                          message: widget.capabilities.sourceDescription,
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

  Widget? _directoryEmptyState(
    List<SourceEntry> visible,
    CNPalette palette, {
    required bool hasSources,
  }) {
    final hasDirectoryBinding = model.browsingBinding != null;
    final manageAccountOnError =
        !hasDirectoryBinding ||
        (model.directoryNeedsAuthorization && widget.onSettings != null);
    return switch (model.state) {
      DirectoryState.loading => const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      DirectoryState.empty => CNEmptyState(
        title: tr('空目录'),
        icon: widget.phone
            ? _phoneEmptyIcon('folder', CupertinoIcons.folder, palette.accent)
            : const Icon(CupertinoIcons.folder, size: 32),
      ),
      DirectoryState.idle => CNEmptyState(
        title: model.restoring
            ? tr('正在恢复来源，请稍候…')
            : !hasSources
            ? tr('尚无网盘来源')
            : tr('选择一个来源'),
        description: !model.restoring && !hasSources
            ? tr('连接网盘账号后即可浏览漫画。')
            : null,
        icon: widget.phone
            ? _phoneEmptyIcon('icloud', CupertinoIcons.cloud, palette.accent)
            : Icon(CupertinoIcons.cloud, size: 32, color: palette.textTertiary),
        primaryAction:
            !hasSources && !model.restoring && widget.onSettings != null
            ? FilledButton.icon(
                onPressed: widget.onSettings,
                icon: widget.phone
                    ? const CNSystemSymbol(
                        'plus',
                        fallback: CupertinoIcons.plus,
                        size: 15,
                      )
                    : const Icon(CupertinoIcons.plus, size: 16),
                label: Text(tr('连接网盘账号')),
              )
            : null,
      ),
      DirectoryState.error => CNEmptyState(
        title: tr('无法打开网盘来源'),
        description: model.error?.isNotEmpty == true ? model.error : null,
        icon: widget.phone
            ? _phoneEmptyIcon(
                'exclamationmark.circle',
                CupertinoIcons.exclamationmark_circle,
                palette.textSecondary,
              )
            : Icon(
                CupertinoIcons.exclamationmark_circle,
                size: 32,
                color: palette.textTertiary,
              ),
        primaryAction: hasDirectoryBinding || widget.onSettings != null
            ? TextButton(
                onPressed: manageAccountOnError
                    ? widget.onSettings
                    : model.refresh,
                child: Text(manageAccountOnError ? '管理网盘账号' : '重试'),
              )
            : null,
      ),
      DirectoryState.ready when visible.isEmpty => CNEmptyState(
        title: _query.isEmpty ? tr('此目录没有漫画') : tr('没有匹配的文件'),
        description: _query.isEmpty ? tr('可以返回上一级浏览其他文件夹。') : tr('试试其他名称。'),
      ),
      DirectoryState.ready => null,
    };
  }

  void _openDiscovery({bool add = false}) {
    if (!mounted || model.discovery == null) return;
    final discovery = model.discovery!;
    String? root;
    if (add) {
      final binding = model.browsingBinding;
      if (binding == null || model.path.isEmpty) return;
      final folder = model.path.last;
      root = discovery
          .add(binding.source.id.value, folder.locator.value, folder.name)
          .id;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DiscoveryScreen(
          controller: discovery,
          initialRoot: root,
          onOpenSeries: widget.onOpenSeries,
          onManageAccounts: widget.onSettings,
          privacy: widget.privacy,
        ),
      ),
    );
  }

  Widget _importProgress() => Column(
    children: [
      const LinearProgressIndicator(minHeight: 2),
      Row(
        children: [
          Expanded(
            child: Text(
              model.scanningFolder
                  ? tr('正在查找文件夹中的漫画…')
                  : model.batchTotal == 0
                  ? tr('正在加入书库…')
                  : trf(
                      '正在导入 {batchCompleted} / {batchTotal} · {importingName}',
                      {
                        'batchCompleted': model.batchCompleted + 1,
                        'batchTotal': model.batchTotal,
                        'importingName': model.importingName ?? '',
                      },
                    ),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          TextButton(onPressed: model.cancelAdd, child: Text(tr('取消添加'))),
        ],
      ),
    ],
  );

  void _selectAll(Iterable<SourceEntry> entries) =>
      setState(() => _selected.addAll(entries.map((entry) => entry.locator)));

  void _togglePhoneSelectionMode() => setState(() {
    _phoneSelecting = !_phoneSelecting;
    _selected.clear();
  });

  Widget _sourcePicker(List<BrowseSourceInfo> sources, CNPalette palette) =>
      Scrollbar(
        controller: _sourceScroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _sourceScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              for (var i = 0; i < sources.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _sourceButton(sources[i], palette),
              ],
            ],
          ),
        ),
      );

  Widget _sourceButton(BrowseSourceInfo source, CNPalette palette) {
    final selected = source.id == model.selected;
    final available = model.available(source.id);
    final provider = source.providerLabel;
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: available || source.status.isEmpty
            ? source.name
            : '${source.name}：${source.status}',
        child: TextButton(
          onPressed: model.adding
              ? null
              : selected && !available
              ? widget.onSettings
              : () {
                  _navigate();
                  model.select(source);
                },
          style: TextButton.styleFrom(
            foregroundColor: palette.textPrimary,
            backgroundColor: selected ? palette.selected : null,
            minimumSize: const Size(0, 46),
            maximumSize: const Size(212, double.infinity),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
            side: BorderSide(color: palette.separator),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CloudProviderMark(providerId: source.providerId, size: 24),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    if (provider != null && provider != source.name)
                      Text(
                        provider,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              if (!available) ...[
                const SizedBox(width: 8),
                Icon(
                  CupertinoIcons.exclamationmark_circle,
                  size: 14,
                  color: palette.textSecondary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _directoryToolbar(CNPalette palette, {required bool compact}) {
    final canNavigate = model.browsingBinding != null && !model.adding;
    final settings = FolderSettingsScope.maybeOf(context)?.store;
    final folder = model.currentFolder;
    final path = Row(
      children: [
        IconButton(
          tooltip: tr('上一级'),
          visualDensity: VisualDensity.compact,
          onPressed: !canNavigate || model.path.length < 2
              ? null
              : () {
                  _navigate();
                  model.goTo(model.path.length - 2);
                },
          icon: const Icon(CupertinoIcons.chevron_left, size: 16),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Row(
                  children: [
                    for (var i = 0; i < model.path.length; i++) ...[
                      if (i > 0)
                        Icon(
                          CupertinoIcons.chevron_right,
                          size: 10,
                          color: palette.textTertiary,
                        ),
                      if (i == model.path.length - 1)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            i == 0 ? tr('根目录') : model.path[i].name,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                        )
                      else
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: palette.textSecondary,
                            textStyle: CNTheme.withSystemFont(
                              const TextStyle(fontSize: 12),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: !canNavigate
                              ? null
                              : () {
                                  _navigate();
                                  model.goTo(i);
                                },
                          child: Text(i == 0 ? tr('根目录') : model.path[i].name),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (settings != null && folder != null)
          IconButton(
            tooltip: tr('文件夹设置'),
            onPressed: canNavigate
                ? () async {
                    if (await editFolderSettings(context, settings, folder) &&
                        mounted) {
                      model.rememberExistingFolderSettings(settings);
                    }
                  }
                : null,
            icon: const Icon(CupertinoIcons.slider_horizontal_3, size: 18),
          ),
      ],
    );
    final search = _directorySearch();
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [path, const SizedBox(height: 6), search],
      );
    }
    return Row(
      children: [
        Expanded(child: path),
        const SizedBox(width: 12),
        SizedBox(width: 222, child: search),
      ],
    );
  }

  Widget _directorySearch() => TextField(
    controller: _search,
    enabled: model.browsingBinding != null && (!widget.phone || !model.adding),
    textInputAction: widget.phone && model.canSearchQuark
        ? TextInputAction.search
        : null,
    style: TextStyle(fontSize: widget.phone ? 15 : 13),
    decoration: cnSearchDecoration(
      context,
      compact: !widget.phone,
      hint: model.canSearchQuark
          ? (widget.phone ? tr('筛选目录，轻点搜索查全盘') : tr('筛选目录，回车搜全盘'))
          : tr('搜索当前目录'),
      onClear: _query.isEmpty
          ? null
          : () {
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
    onChanged: (value) => setState(() => _query = value),
    onSubmitted: model.canSearchQuark && !model.adding
        ? (value) {
            setState(_selected.clear);
            unawaited(model.searchQuark(value));
          }
        : null,
  );

  Widget _tableHeader(CNPalette palette, {required bool compact}) {
    final style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: palette.textSecondary,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.separator)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: _SourceColumns(
          compact: compact,
          name: Text('名称', style: style),
          size: Text(tr('大小'), textAlign: TextAlign.right, style: style),
          status: Text(tr('状态'), style: style),
          actions: Text(tr('操作'), textAlign: TextAlign.center, style: style),
        ),
      ),
    );
  }

  Widget _fileRow(
    SourceEntry entry,
    int index,
    CNPalette palette, {
    required bool compact,
  }) {
    final directory = entry.kind == SourceEntryKind.directory;
    final modified = entry.modifiedAt?.toLocal();
    final date = modified == null || !model.canSearchQuark
        ? null
        : MaterialLocalizations.of(context).formatShortDate(modified);
    final supported = _selectable(entry);
    final format = remoteDocumentFormat(entry.name);
    final unavailable = directory || format == null
        ? null
        : widget.capabilities.unavailableReason(format);
    LibraryEntry? existing;
    String? issue;
    try {
      existing = model.existing(entry);
    } catch (error) {
      issue = sourceMessage(error);
    }
    final saved = existing;
    final enabled = issue == null && !model.adding && (directory || supported);
    final readTemporary = widget.onReadTemporary;
    final binding = model.browsingBinding;
    final navigation = _navigation;
    final VoidCallback? read =
        supported &&
            enabled &&
            saved == null &&
            binding != null &&
            binding.source.capabilities.randomAccess &&
            readTemporary != null
        ? () => unawaited(
            readTemporary(
              binding,
              entry,
              () =>
                  mounted &&
                  navigation == _navigation &&
                  identical(binding, model.browsingBinding) &&
                  _isPublicSourceEntry(entry),
            ),
          )
        : null;
    final VoidCallback? action = !enabled
        ? null
        : directory
        ? () {
            _navigate();
            model.enter(entry);
          }
        : saved != null
        ? () {
            if (widget.privacy?.isPrivate(saved.series.id) != true) {
              widget.onShow(saved);
            }
          }
        : supported
        ? () => _add(entry)
        : null;
    final selected = _selected.contains(entry.locator);
    final bytes = entry.size;
    final size = directory || bytes == null ? null : _fileSize(bytes);
    final status = directory
        ? null
        : unavailable != null
        ? tr('暂不支持')
        : issue != null
        ? tr('匹配冲突')
        : saved != null
        ? tr('已入库')
        : null;
    if (widget.phone) {
      final detail = [
        if (format != null && !directory) format.name.toUpperCase(),
        ?size,
        ?(unavailable ?? issue ?? status),
        ?date,
      ].join('  ·  ');
      final canSelect = supported && enabled;
      void select() => setState(() {
        _phoneSelecting = true;
        if (!_selected.remove(entry.locator)) _selected.add(entry.locator);
      });
      return _phoneFileRow(
        entry,
        palette,
        separated: index > 0,
        detail: detail,
        directory: directory,
        saved: saved != null,
        selected: selected,
        enabled: enabled,
        action: read ?? action,
        read: read,
        manage: action,
        select: canSelect ? select : null,
      );
    }
    final metadata = [
      if (compact) ...[?size, ?status],
      ?date,
    ].join('  ');
    final secondary = TextStyle(fontSize: 11, color: palette.textSecondary);
    final actionStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      textStyle: CNTheme.withSystemFont(const TextStyle(fontSize: 12)),
      foregroundColor: palette.accent,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const Size(0, 32),
    );
    return Material(
      color: selected
          ? palette.selected
          : index.isOdd
          ? palette.hover.withValues(alpha: .35)
          : Colors.transparent,
      borderRadius: CNRadius.card,
      child: InkWell(
        borderRadius: CNRadius.card,
        onTap: read ?? action,
        hoverColor: palette.hover,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: _SourceColumns(
              compact: compact,
              leading: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: supported
                        ? Checkbox(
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
                          )
                        : null,
                  ),
                  Icon(
                    directory
                        ? CupertinoIcons.folder_fill
                        : CupertinoIcons.doc_richtext,
                    size: 20,
                    color: directory ? palette.accent : palette.textSecondary,
                  ),
                ],
              ),
              name: Tooltip(
                message: unavailable ?? issue ?? entry.path ?? entry.name,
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
                    if (unavailable != null)
                      Text(unavailable, style: secondary),
                    if (metadata.isNotEmpty)
                      Text(
                        metadata,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: secondary,
                      ),
                  ],
                ),
              ),
              size: size == null
                  ? null
                  : Text(size, style: secondary, textAlign: TextAlign.right),
              status: status == null ? null : Text(status, style: secondary),
              actions: directory
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton(
                          style: actionStyle,
                          onPressed: enabled
                              ? () => _addFolder(
                                  DirectoryCrumb(entry.name, entry.locator),
                                )
                              : null,
                          child: Text(tr('导入文件夹')),
                        ),
                        Icon(
                          CupertinoIcons.chevron_right,
                          size: 12,
                          color: palette.textTertiary,
                        ),
                      ],
                    )
                  : issue == null
                  ? Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        if (read != null)
                          TextButton(
                            style: actionStyle,
                            onPressed: read,
                            child: Text(tr('临时阅读')),
                          ),
                        TextButton(
                          style: actionStyle,
                          onPressed: action,
                          child: Text(
                            saved != null ? tr('在书库显示') : tr('加入资料库'),
                          ),
                        ),
                      ],
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  String _fileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

/// Keeps the file names and trailing columns aligned with the table headings.
class _SourceColumns extends StatelessWidget {
  const _SourceColumns({
    required this.compact,
    required this.name,
    this.leading,
    this.size,
    this.status,
    this.actions,
  });

  final bool compact;
  final Widget name;
  final Widget? leading, size, status, actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Row(
      children: [
        SizedBox(width: 58, child: leading),
        Expanded(child: name),
        const SizedBox(width: 12),
        if (!compact) ...[
          SizedBox(width: 72, child: size),
          const SizedBox(width: 16),
          SizedBox(width: 64, child: status),
        ],
        SizedBox(width: 138, child: actions),
      ],
    ),
  );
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
    trf('原文件：{fileName}', {'fileName': item.file.name}),
    result.created ? tr('已加入书库') : tr('已在资料库，保留原有系列与进度'),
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
      if (number == null) tr('卷号待确认'),
    ].join(' · '),
    trf('原文件：{fileName}', {'fileName': file.name}),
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
    this.phone = false,
    this.privacy,
  });
  final List<(SourceEntry, ImportTitle)> books;
  final LibraryCatalog catalog;
  final String suggestedSeries;
  final int? count;
  final String? folderName;
  final bool phone;
  final PrivacySpaceController? privacy;
  Iterable<SeriesSummary> get publicSeries => catalog.seriesSummaries.where(
    (summary) => privacy?.isPrivate(summary.series.id) != true,
  );
  String? get folderMessage => folderName == null
      ? null
      : trf('来自「{folderName}」，包含子文件夹中的漫画。', {'folderName': folderName});
  String get initialVolumeTitle => books.first.$2.withEdition(null).publication;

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
    widget.privacy?.addListener(_privacyChanged);
    final matches = widget.publicSeries
        .where((s) => s.series.title.trim() == widget.suggestedSeries.trim())
        .toList();
    if (matches.length == 1) _selected = matches.single.series.id;
  }

  void _privacyChanged() {
    setState(() {
      if (_selected case final id? when widget.privacy?.isPrivate(id) == true) {
        _selected = null;
      }
    });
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
    widget.privacy?.removeListener(_privacyChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedSeries = widget.publicSeries
        .where((s) => s.series.id == _selected)
        .firstOrNull
        ?.series
        .title;
    final previewSeries = selectedSeries ?? _series.text.trim();
    final editedTitle = widget.count == null ? _title.text : null;
    final title = widget.count == null
        ? tr('加入资料库')
        : trf('导入 {count} 本漫画', {'count': widget.count});
    final form = Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.folderMessage case final message?) ...[
            Text(message),
            const SizedBox(height: 8),
          ],
          Text(tr('加入书库后后台准备页数和封面，打开时优先加载。在线阅读需要联网。')),
          const SizedBox(height: 20),
          CNDropdownButtonFormField<SeriesId>(
            key: ValueKey(_selected),
            isExpanded: true,
            decoration: const InputDecoration(labelText: '目标系列'),
            initialValue: _selected,
            items: [
              DropdownMenuItem(value: null, child: Text(tr('新建系列'))),
              for (final summary in widget.publicSeries)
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
              decoration: InputDecoration(labelText: tr('新系列标题')),
              onChanged: (_) => setState(() {}),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? tr('请填写标题') : null,
            ),
          ],
          if (widget.count == null) ...[
            const SizedBox(height: 16),
            TextFormField(
              controller: _title,
              autofocus: !widget.phone,
              decoration: InputDecoration(labelText: tr('卷册标题')),
              onChanged: (_) => setState(() {}),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? tr('请填写标题') : null,
              onFieldSubmitted: (_) => _submit(),
            ),
          ],
          const SizedBox(height: 16),
          for (final (file, hint) in widget.books.take(3))
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                _previewTitle(previewSeries, hint, editedTitle: editedTitle),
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
            Text(
              trf('另有 {booksLength} 本', {
                'booksLength': widget.books.length - 3,
              }),
            ),
        ],
      ),
    );
    final submit = FilledButton(onPressed: _submit, child: Text(tr('加入书库')));
    if (widget.phone) {
      final palette = CNPalette.of(context);
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final pinActions = constraints.maxHeight >= 200;
              final body = Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: form,
              );
              final content = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        CNGlassCapsule(
                          child: IconButton(
                            tooltip: tr('取消'),
                            onPressed: () => Navigator.pop(context),
                            style: _phoneSourceIconButtonStyle,
                            icon: const CNSystemSymbol(
                              'xmark',
                              fallback: CupertinoIcons.xmark,
                              size: 16,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (pinActions)
                    Flexible(child: SingleChildScrollView(child: body))
                  else
                    body,
                  Divider(height: .5, thickness: .5, color: palette.separator),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    child: SizedBox(height: 48, child: submit),
                  ),
                ],
              );
              return pinActions
                  ? content
                  : SingleChildScrollView(child: content);
            },
          ),
        ),
      );
    }
    return CNDialog(
      title: Text(title),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: form)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        submit,
      ],
    );
  }
}
