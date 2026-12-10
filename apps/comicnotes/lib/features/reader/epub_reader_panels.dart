part of 'epub_reader_screen.dart';

extension _EpubReaderPanels on _EpubReaderScreenState {
  Widget _sidePanel({bool showHeading = true}) {
    final panel = _panel!;
    final title = panel.label;
    final palette = CNPalette.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeading) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: trf('关闭{title}', {'title': title}),
                    onPressed: () => _togglePanel(panel),
                    icon: const CNSystemSymbol(
                      'xmark',
                      fallback: CupertinoIcons.xmark,
                      size: 16,
                    ),
                  ),
                ],
              ),
            ),
          ],
          Divider(
            height: 1,
            thickness: .5,
            color: palette.separator.withValues(alpha: .55),
          ),
          Expanded(
            child: switch (panel) {
              _EpubPanel.contents => _contents(),
              _EpubPanel.bookmarks => _bookmarks(),
              _EpubPanel.notes => _textNotes(),
              _EpubPanel.settings => _appearance(),
            },
          ),
        ],
      ),
    );
  }

  Widget _contents() {
    final items = [
      if (_publication.navigation.isNotEmpty)
        for (final item in _publication.navigation)
          (
            title: item.title,
            href: item.href,
            index: item.spineIndex,
            depth: item.depth,
          )
      else
        for (final item in _publication.spine)
          if (item.linear)
            (
              title: item.title,
              href: _EpubReaderScreenState._href(item.path),
              index: item.index,
              depth: 0,
            ),
    ];
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return ListTile(
          contentPadding: EdgeInsets.only(
            left: 18 + item.depth.clamp(0, 4) * 14.0,
            right: 16,
          ),
          selected: _spineIndex == item.index,
          title: Text(item.title, maxLines: 3, overflow: TextOverflow.ellipsis),
          trailing: _spineIndex == item.index
              ? const Icon(CupertinoIcons.book_fill, size: 14)
              : null,
          onTap: !_ready || _busy ? null : () => _display(item.href),
        );
      },
    );
  }

  Widget _bookmarks() {
    final bookmarks = _store.bookmarksFor(_documentId, _fingerprint);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.tonalIcon(
            onPressed: !_ready || _busy || _location == null
                ? null
                : _addBookmark,
            icon: const Icon(CupertinoIcons.bookmark, size: 17),
            label: Text(tr('添加当前位置')),
          ),
        ),
        if (bookmarks.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Text(tr('还没有书签。书签会跟随文字位置，改变字号后仍可跳回。')),
          )
        else
          Expanded(
            child: ListView.builder(
              itemCount: bookmarks.length,
              itemBuilder: (context, index) {
                final bookmark = bookmarks[index];
                final chapter = bookmark.location.spineIndex;
                return ListTile(
                  title: Text(
                    bookmark.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    chapter >= 0 && chapter < _publication.spine.length
                        ? _publication.spine[chapter].title
                        : tr('已保存的位置'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: !_ready || _busy
                      ? null
                      : () => _display(bookmark.location.displayTarget),
                  trailing: PopupMenuButton<String>(
                    tooltip: tr('书签操作'),
                    icon: const Icon(CupertinoIcons.ellipsis, size: 18),
                    onSelected: (action) async {
                      if (action == 'rename') {
                        await _renameBookmark(bookmark);
                      } else {
                        try {
                          _store.removeBookmark(
                            _documentId,
                            _fingerprint,
                            bookmark.id,
                          );
                          if (mounted) _refresh();
                        } catch (_) {
                          _warnStorage();
                        }
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'rename', child: Text(tr('重命名'))),
                      PopupMenuItem(value: 'remove', child: Text(tr('删除书签'))),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Future<void> _renameBookmark(EpubReaderBookmark bookmark) async {
    var candidate = bookmark.title;
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(tr('重命名书签')),
          content: SizedBox(
            width: 320,
            child: TextFormField(
              initialValue: bookmark.title,
              autofocus: true,
              maxLength: 160,
              onChanged: (value) => candidate = value,
              onFieldSubmitted: (value) => Navigator.pop(context, value),
              decoration: InputDecoration(labelText: tr('书签名称')),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, candidate),
              child: Text(tr('保存')),
            ),
          ],
        ),
      );
      if (name == null || !mounted) return;
      _store.renameBookmark(_documentId, _fingerprint, bookmark.id, name);
      _refresh();
    } catch (_) {
      _warnStorage();
    }
  }

  Widget _appearance() {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      children: [
        _settingLabel(tr('阅读方式')),
        CNSegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'paginated', label: Text(tr('分页'))),
            ButtonSegment(value: 'scrolled', label: Text(tr('滚动'))),
          ],
          selected: {_settings.flow},
          onSelectionChanged: (value) =>
              _changeSettings(_settings.copyWith(flow: value.single)),
        ),
        const SizedBox(height: 24),
        _settingLabel(tr('字体')),
        CNDropdownButtonFormField<String>(
          key: ValueKey(_settings.fontFamily),
          initialValue: _settings.fontFamily,
          isExpanded: true,
          decoration: const InputDecoration(isDense: true),
          items: [
            DropdownMenuItem(value: 'system', child: Text(tr('系统默认'))),
            DropdownMenuItem(value: 'serif', child: Text(tr('衬线字体'))),
            DropdownMenuItem(value: 'sans', child: Text(tr('无衬线字体'))),
            DropdownMenuItem(value: 'publisher', child: Text(tr('书籍原字体'))),
          ],
          onChanged: (value) {
            if (value != null) {
              _changeSettings(_settings.copyWith(fontFamily: value));
            }
          },
        ),
        const SizedBox(height: 18),
        _settingSlider(
          label: tr('字号'),
          text: '${_settings.fontSize.round()}',
          value: _settings.fontSize,
          min: 12,
          max: 40,
          divisions: 28,
          change: (value) =>
              _changeSettings(_settings.copyWith(fontSize: value)),
        ),
        _settingSlider(
          label: tr('行距'),
          text: _settings.lineHeight.toStringAsFixed(1),
          value: _settings.lineHeight,
          min: 1.2,
          max: 2.4,
          divisions: 12,
          change: (value) =>
              _changeSettings(_settings.copyWith(lineHeight: value)),
        ),
        _settingSlider(
          label: tr('页边距'),
          text: '${_settings.margin.round()}',
          value: _settings.margin,
          min: 8,
          max: 64,
          divisions: 14,
          change: (value) => _changeSettings(_settings.copyWith(margin: value)),
        ),
        const SizedBox(height: 12),
        _settingLabel(tr('背景')),
        Row(
          spacing: touch ? 4 : 14,
          children: [
            for (final theme in [
              (value: 'light', title: tr('白色'), color: Colors.white),
              (value: 'paper', title: tr('纸色'), color: Color(0xFFF8F3E8)),
              (value: 'dark', title: tr('深色'), color: Color(0xFF1D2025)),
            ])
              Semantics(
                button: true,
                selected: _settings.theme == theme.value,
                label: tr(theme.title),
                child: Tooltip(
                  message: tr(theme.title),
                  excludeFromSemantics: true,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () =>
                        _changeSettings(_settings.copyWith(theme: theme.value)),
                    child: Padding(
                      padding: EdgeInsets.all(touch ? 5 : 0),
                      child: AnimatedContainer(
                        duration: CNMotion.fast,
                        width: 34,
                        height: 34,
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _settings.theme == theme.value
                                ? palette.accent
                                : palette.separator.withValues(alpha: .75),
                            width: _settings.theme == theme.value ? 2 : .8,
                          ),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: theme.color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: palette.separator.withValues(alpha: .35),
                              width: .5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        TextButton(
          onPressed: () => _changeSettings(const EpubReaderSettings()),
          child: Text(tr('恢复默认排版')),
        ),
        if (_studyAvailable) ...[
          const SizedBox(height: 12),
          Divider(
            height: 1,
            thickness: .5,
            color: palette.separator.withValues(alpha: .55),
          ),
          _studyControls(),
        ],
      ],
    );
  }

  Widget _settingLabel(String label) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(label, style: Theme.of(context).textTheme.labelLarge),
  );

  Widget _settingSlider({
    required String label,
    required String text,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> change,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label), Text(text)],
      ),
      Slider(
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        label: '$label $text',
        onChanged: change,
      ),
    ],
  );
}
