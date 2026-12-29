part of 'sources_screen.dart';

final _phoneSourceIconButtonStyle = IconButton.styleFrom(
  minimumSize: const Size.square(44),
  padding: EdgeInsets.zero,
  shape: const CircleBorder(),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

extension _PhoneSources on _SourcesScreenState {
  Widget _phoneEmptyIcon(String symbol, IconData fallback, Color color) =>
      SizedBox.square(
        dimension: 62,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            child: CNSystemSymbol(
              symbol,
              fallback: fallback,
              color: color,
              size: 27,
            ),
          ),
        ),
      );

  Widget _phoneBrowser(
    List<BrowseSourceInfo> sources,
    List<SourceEntry> visible,
    List<SourceEntry> selectable,
    CNPalette palette,
    Widget? empty,
  ) {
    final active = sources
        .where((source) => source.id == model.selected)
        .firstOrNull;
    final hasBinding = model.browsingBinding != null;
    final showSourceList = active == null && sources.isNotEmpty;
    const insets = EdgeInsets.symmetric(horizontal: 20);
    final background = Color.lerp(palette.canvas, palette.sidebar, .55)!;
    return ColoredBox(
      color: background,
      child: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              controller: _sourceScroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: insets.copyWith(top: 8, bottom: 8),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _phoneBrowserHeader(
                          showDirectoryMenu:
                              hasBinding ||
                              model.discovery != null ||
                              widget.onOnlineCatalogs != null,
                        ),
                        if (active != null) ...[
                          const SizedBox(height: 16),
                          _phoneAccountPicker(sources, active, palette),
                        ],
                        if (showSourceList) ...[
                          const SizedBox(height: 12),
                          Material(
                            color: palette.surfaceElevated,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: BorderSide(
                                color: palette.separator,
                                width: .5,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                for (final (index, source)
                                    in sources.indexed) ...[
                                  if (index > 0)
                                    Divider(
                                      height: .5,
                                      thickness: .5,
                                      indent: 52,
                                      color: palette.separator,
                                    ),
                                  InkWell(
                                    onTap: () => _selectPhoneAccount(source),
                                    child: _phoneAccountLabel(
                                      source,
                                      palette,
                                      CNSystemSymbol(
                                        'chevron.right',
                                        fallback: CupertinoIcons.chevron_right,
                                        size: 12,
                                        color: palette.textTertiary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        if (hasBinding) ...[
                          const SizedBox(height: 7),
                          _phoneDirectoryToolbar(
                            palette,
                            canSelect: selectable.isNotEmpty,
                          ),
                          _directorySearch(),
                          if (model.quarkSearchQuery case final query?)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                trf('全盘搜索：{query}（首批结果）', {'query': query}),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                        ],
                        if (model.adding) ...[
                          const SizedBox(height: 10),
                          _importProgress(),
                        ],
                        if (model.error case final message?
                            when model.state != DirectoryState.error)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              message,
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (empty != null &&
                    (!showSourceList || model.state != DirectoryState.idle))
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: insets.copyWith(top: 20, bottom: 28),
                      child: empty,
                    ),
                  )
                else if (visible.isNotEmpty)
                  SliverPadding(
                    padding: insets.copyWith(top: 4, bottom: 12),
                    sliver: SliverList.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final startsGroup = index == 0;
                        final endsGroup = index == visible.length - 1;
                        final row = _fileRow(
                          visible[index],
                          index,
                          palette,
                          compact: true,
                        );
                        if (!startsGroup && !endsGroup) return row;
                        const edge = Radius.circular(16);
                        return ClipRRect(
                          borderRadius: BorderRadius.vertical(
                            top: startsGroup ? edge : Radius.zero,
                            bottom: endsGroup ? edge : Radius.zero,
                          ),
                          child: row,
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (_phoneSelecting && hasBinding)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              decoration: BoxDecoration(
                color: palette.surfaceElevated,
                border: Border(
                  top: BorderSide(color: palette.separator, width: .5),
                ),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: model.adding || selectable.isEmpty
                        ? null
                        : () => _selectAll(selectable),
                    child: Text(tr('全选当前结果')),
                  ),
                  FilledButton(
                    onPressed:
                        model.adding ||
                            _selected.isEmpty ||
                            model.state != DirectoryState.ready
                        ? null
                        : _addSelected,
                    child: Text(
                      trf('导入所选 {_selectedLength} 本', {
                        '_selectedLength': _selected.length,
                      }),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _phoneBrowserHeader({required bool showDirectoryMenu}) => Row(
    children: [
      if (widget.showHeading)
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              tr('网盘'),
              style: const TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w700,
                letterSpacing: -.6,
              ),
            ),
          ),
        )
      else
        const Spacer(),
      if (widget.onSettings != null || showDirectoryMenu)
        CNGlassCapsule(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.onSettings != null)
                IconButton(
                  tooltip: tr('管理网盘账号'),
                  style: _phoneSourceIconButtonStyle,
                  onPressed: model.adding ? null : widget.onSettings,
                  icon: const CNSystemSymbol(
                    'person.crop.circle',
                    fallback: CupertinoIcons.person_crop_circle,
                    size: 21,
                  ),
                ),
              if (showDirectoryMenu) _phoneDirectoryMenu(),
            ],
          ),
        ),
    ],
  );

  void _selectPhoneAccount(BrowseSourceInfo source) {
    if (model.adding) return;
    if (source.id == model.selected) {
      if (!model.available(source.id)) widget.onSettings?.call();
      return;
    }
    _navigate();
    unawaited(model.select(source));
  }

  Widget _phoneAccountPicker(
    List<BrowseSourceInfo> sources,
    BrowseSourceInfo active,
    CNPalette palette,
  ) => CNPopupMenuButton<BrowseSourceInfo>(
    enabled: !model.adding,
    tooltip: tr('切换网盘'),
    initialValue: active,
    itemBuilder: (_) => [
      for (final source in sources)
        PopupMenuItem(
          value: source,
          child: _phoneAccountLabel(
            source,
            palette,
            source.id == active.id
                ? CNSystemSymbol(
                    'checkmark',
                    fallback: CupertinoIcons.checkmark,
                    size: 15,
                    color: palette.accent,
                  )
                : null,
          ),
        ),
    ],
    onSelected: _selectPhoneAccount,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.separator, width: .5),
      ),
      child: _phoneAccountLabel(
        active,
        palette,
        CNSystemSymbol(
          'chevron.up.chevron.down',
          fallback: CupertinoIcons.chevron_up_chevron_down,
          size: 14,
          color: palette.textSecondary,
        ),
      ),
    ),
  );

  Widget _phoneAccountLabel(
    BrowseSourceInfo source,
    CNPalette palette,
    Widget? trailing,
  ) {
    final detail = !model.available(source.id) && source.status.isNotEmpty
        ? source.status
        : source.providerLabel;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          CloudProviderMark(providerId: source.providerId, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  source.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail != null && detail != source.name)
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing],
        ],
      ),
    );
  }

  Widget _phoneDirectoryToolbar(CNPalette palette, {required bool canSelect}) {
    final isNested = model.path.length > 1;
    void goTo(int index) {
      if (model.adding) return;
      _navigate();
      unawaited(model.goTo(index));
    }

    final title = Text(
      isNested ? model.path.last.name : tr('根目录'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    );
    return Row(
      children: [
        if (isNested)
          IconButton(
            tooltip: tr('上一级'),
            color: palette.accent,
            style: _phoneSourceIconButtonStyle,
            onPressed: model.adding ? null : () => goTo(model.path.length - 2),
            icon: const CNSystemSymbol(
              'chevron.left',
              fallback: CupertinoIcons.chevron_left,
              size: 17,
            ),
          ),
        Expanded(
          child: isNested
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: CNPopupMenuButton<int>(
                    tooltip: tr('目录路径'),
                    enabled: !model.adding,
                    onSelected: goTo,
                    itemBuilder: (_) => [
                      for (var i = 0; i < model.path.length - 1; i++)
                        PopupMenuItem(
                          value: i,
                          child: Text(i == 0 ? tr('根目录') : model.path[i].name),
                        ),
                    ],
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: title),
                          const SizedBox(width: 6),
                          CNSystemSymbol(
                            'chevron.down',
                            fallback: CupertinoIcons.chevron_down,
                            size: 11,
                            color: palette.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : title,
        ),
        if (canSelect || _phoneSelecting)
          TextButton(
            onPressed: model.adding ? null : _togglePhoneSelectionMode,
            child: Text(_phoneSelecting ? tr('完成') : tr('选择')),
          ),
      ],
    );
  }

  Widget _phoneDirectoryMenu() {
    final hasBinding = model.browsingBinding != null;
    final settings = FolderSettingsScope.maybeOf(context)?.store;
    final folder = model.currentFolder;
    return CNPopupMenuButton<VoidCallback>(
      tooltip: tr('更多网盘操作'),
      style: _phoneSourceIconButtonStyle,
      icon: const CNSystemSymbol(
        'ellipsis',
        fallback: CupertinoIcons.ellipsis,
        size: 20,
      ),
      enabled: !model.adding,
      itemBuilder: (_) => [
        if (hasBinding)
          PopupMenuItem(value: model.refresh, child: Text(tr('刷新目录'))),
        if (hasBinding &&
            model.path.length > 1 &&
            (model.state == DirectoryState.ready ||
                model.state == DirectoryState.empty))
          PopupMenuItem(
            value: () => _addFolder(model.path.last),
            child: Text(tr('导入当前文件夹')),
          ),
        if (hasBinding && settings != null && folder != null)
          PopupMenuItem(
            value: () async {
              if (await editFolderSettings(context, settings, folder) &&
                  mounted) {
                model.rememberExistingFolderSettings(settings);
              }
            },
            child: Text(tr('文件夹设置')),
          ),
        if (model.discovery != null) ...[
          if (hasBinding)
            PopupMenuItem(
              value: () => _openDiscovery(add: true),
              child: Text(tr('添加为漫画目录')),
            ),
          PopupMenuItem(value: _openDiscovery, child: Text(tr('管理漫画目录'))),
        ],
        if (widget.onOnlineCatalogs case final open?)
          PopupMenuItem(value: open, child: Text(tr('在线书库（OPDS）'))),
      ],
      onSelected: (action) {
        if (!model.adding) action();
      },
    );
  }

  Widget _phoneFileRow(
    SourceEntry entry,
    CNPalette palette, {
    required bool separated,
    required String detail,
    required bool directory,
    required bool saved,
    required bool selected,
    required bool enabled,
    required VoidCallback? action,
    required VoidCallback? read,
    required VoidCallback? manage,
    required VoidCallback? select,
  }) {
    final glyphColor = directory ? palette.accent : palette.textSecondary;
    return Material(
      color: selected ? palette.selected : palette.surfaceElevated,
      child: InkWell(
        onTap: _phoneSelecting && !directory ? select : action,
        onLongPress: _phoneSelecting ? null : select,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (separated)
              Divider(
                height: .5,
                thickness: .5,
                indent: 56,
                color: palette.separator,
              ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 6),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 34,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: glyphColor.withValues(
                            alpha: palette.dark ? .18 : .09,
                          ),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Center(
                          child: CNSystemSymbol(
                            directory ? 'folder.fill' : 'doc.richtext',
                            fallback: directory
                                ? CupertinoIcons.folder_fill
                                : CupertinoIcons.doc_richtext,
                            size: 18,
                            color: glyphColor,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (detail.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                detail,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (directory) ...[
                      if (!_phoneSelecting)
                        IconButton(
                          tooltip: tr('导入文件夹'),
                          style: _phoneSourceIconButtonStyle,
                          color: palette.accent,
                          onPressed: enabled
                              ? () => _addFolder(
                                  DirectoryCrumb(
                                    entry.name,
                                    entry.locator,
                                    providerPath: entry.path,
                                  ),
                                )
                              : null,
                          icon: const CNSystemSymbol(
                            'tray.and.arrow.down',
                            fallback: CupertinoIcons.tray_arrow_down,
                            size: 18,
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: CNSystemSymbol(
                          'chevron.right',
                          fallback: CupertinoIcons.chevron_right,
                          size: 11,
                          color: palette.textTertiary,
                        ),
                      ),
                    ] else if (_phoneSelecting && select != null)
                      IconButton(
                        tooltip: selected
                            ? trf('取消选择 {entryName}', {'entryName': entry.name})
                            : trf('选择 {entryName}', {'entryName': entry.name}),
                        style: _phoneSourceIconButtonStyle,
                        onPressed: select,
                        icon: CNSystemSymbol(
                          selected ? 'checkmark.circle.fill' : 'circle',
                          fallback: selected
                              ? CupertinoIcons.checkmark_circle_fill
                              : CupertinoIcons.circle,
                          size: 22,
                          color: selected
                              ? palette.accent
                              : palette.textTertiary,
                        ),
                      )
                    else ...[
                      if (read != null)
                        TextButton(
                          onPressed: read,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                          child: Text(tr('临时阅读')),
                        ),
                      if (manage != null)
                        TextButton(
                          onPressed: manage,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(52, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: Text(saved ? tr('查看') : tr('加入')),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
