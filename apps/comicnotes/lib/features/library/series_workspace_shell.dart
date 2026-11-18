import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

enum SeriesWorkspacePage {
  reading('阅读首页', CupertinoIcons.book),
  resources('卷册与资源', CupertinoIcons.square_stack_3d_up),
  metadata('作品资料', CupertinoIcons.info_circle),
  activity('笔记与记录', CupertinoIcons.doc_text);

  const SeriesWorkspacePage(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef SeriesWorkspacePageBuilder =
    Widget Function(
      BuildContext context,
      SeriesWorkspacePage page,
      ValueChanged<SeriesWorkspacePage> onSelected,
    );

/// Navigation for one work. Only the selected page is mounted; scroll offsets
/// survive page changes without retaining hidden readers, covers or listeners.
///
/// Give the shell a series identity key when reusing it for another work, and
/// give each page's scrollable a [PageStorageKey].
class SeriesWorkspaceShell extends StatefulWidget {
  const SeriesWorkspaceShell({
    super.key,
    required this.pageBuilder,
    this.initialPage = SeriesWorkspacePage.reading,
  });

  final SeriesWorkspacePage initialPage;
  final SeriesWorkspacePageBuilder pageBuilder;

  @override
  State<SeriesWorkspaceShell> createState() => _SeriesWorkspaceShellState();
}

class _SeriesWorkspaceShellState extends State<SeriesWorkspaceShell> {
  static const _collapsedWidth = 54.0;
  final _pageStorage = PageStorageBucket();
  late SeriesWorkspacePage _selected = widget.initialPage;
  bool _collapsed = true;

  void _select(SeriesWorkspacePage page) {
    if (_selected == page) return;
    setState(() => _selected = page);
  }

  List<Widget> _tabs({required bool compact}) => [
    for (final page in SeriesWorkspacePage.values)
      CNSidebarItem(
        key: ValueKey('series-workspace-page-${page.name}'),
        label: page.label,
        icon: page.icon,
        compact: compact,
        selected: _selected == page,
        onTap: () => _select(page),
      ),
  ];

  Widget _sidebar(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    final contents = ListView(
      primary: false,
      padding: EdgeInsets.zero,
      children: [
        Align(
          alignment: _collapsed
              ? Alignment.center
              : AlignmentDirectional.centerEnd,
          child: IconButton(
            key: const ValueKey('series-workspace-sidebar-toggle'),
            tooltip: _collapsed ? '展开作品侧栏' : '收起作品侧栏',
            onPressed: () => setState(() => _collapsed = !_collapsed),
            style: IconButton.styleFrom(
              foregroundColor: palette.textSecondary,
              minimumSize: Size.square(touch ? 44 : 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(CupertinoIcons.sidebar_left, size: 17),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: CNSpace.xs),
          child: Divider(height: 1, color: palette.separator),
        ),
        ..._tabs(compact: _collapsed),
      ],
    );
    const key = ValueKey('series-workspace-sidebar');
    if (!_collapsed) return CNSidebar(key: key, child: contents);

    return SizedBox(
      key: key,
      width: _collapsedWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.sidebar,
            borderRadius: CNRadius.control,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: contents,
          ),
        ),
      ),
    );
  }

  Widget _narrowNavigation(BuildContext context) {
    final palette = CNPalette.of(context);
    return DecoratedBox(
      key: const ValueKey('series-workspace-tabs'),
      decoration: BoxDecoration(
        color: palette.sidebar,
        border: Border(bottom: BorderSide(color: palette.separator)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        primary: false,
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 2),
        child: Row(
          spacing: 6,
          children: [
            for (final tab in _tabs(compact: true))
              SizedBox(width: 48, child: tab),
          ],
        ),
      ),
    );
  }

  Widget _body() => KeyedSubtree(
    key: ValueKey(_selected),
    child: PageStorage(
      bucket: _pageStorage,
      child: KeyedSubtree(
        key: PageStorageKey('series-workspace-${_selected.name}'),
        child: Builder(
          builder: (context) => widget.pageBuilder(context, _selected, _select),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final minimumWidth = math.max(
        800.0,
        CNLayout.sidebarWidth + 420 * math.max(1.0, scale),
      );
      final wide = constraints.maxWidth >= minimumWidth;
      return wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FocusTraversalGroup(child: _sidebar(context)),
                Expanded(child: _body()),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FocusTraversalGroup(child: _narrowNavigation(context)),
                Expanded(child: _body()),
              ],
            );
    },
  );
}
