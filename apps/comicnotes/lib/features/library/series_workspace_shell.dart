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
/// give each page's scrollable a [PageStorageKey]. The optional cover should use
/// an existing thumbnail or a cache-only loader; this shell does not load art.
class SeriesWorkspaceShell extends StatefulWidget {
  const SeriesWorkspaceShell({
    super.key,
    required this.title,
    required this.pageBuilder,
    this.subtitle,
    this.cover,
    this.onBack,
    this.onManageBackground,
    this.initialPage = SeriesWorkspacePage.reading,
  });

  final String title;
  final String? subtitle;
  final Widget? cover;
  final VoidCallback? onBack;
  final VoidCallback? onManageBackground;
  final SeriesWorkspacePage initialPage;
  final SeriesWorkspacePageBuilder pageBuilder;

  @override
  State<SeriesWorkspaceShell> createState() => _SeriesWorkspaceShellState();
}

class _SeriesWorkspaceShellState extends State<SeriesWorkspaceShell> {
  static const _collapsedWidth = 54.0;
  final _pageStorage = PageStorageBucket();
  late SeriesWorkspacePage _selected = widget.initialPage;
  bool _collapsed = false;

  void _select(SeriesWorkspacePage page) {
    if (_selected == page) return;
    setState(() => _selected = page);
  }

  bool _touch(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.iOS;

  Widget _iconButton(
    BuildContext context, {
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
    Key? key,
  }) => IconButton(
    key: key,
    tooltip: label,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      foregroundColor: CNPalette.of(context).textSecondary,
      minimumSize: Size.square(_touch(context) ? 44 : 32),
      padding: const EdgeInsets.all(6),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
    ),
    icon: Icon(icon, size: _touch(context) ? 20 : 17),
  );

  Widget _toggle(BuildContext context) => _iconButton(
    context,
    key: const ValueKey('series-workspace-sidebar-toggle'),
    label: _collapsed ? '展开作品侧栏' : '收起作品侧栏',
    icon: CupertinoIcons.sidebar_left,
    onPressed: () => setState(() => _collapsed = !_collapsed),
  );

  Widget _identity(BuildContext context) {
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CNSpace.xxs,
        CNSpace.md,
        CNSpace.xxs,
        0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.cover case final cover?) ...[
            SizedBox(
              width: 40,
              height: 60,
              child: ClipRRect(borderRadius: CNRadius.card, child: cover),
            ),
            const SizedBox(width: CNSpace.xs),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: widget.title,
                  child: Text(
                    widget.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.subtitle case final subtitle?) ...[
                  const SizedBox(height: CNSpace.xxs),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: CNTypography.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navigation({required bool compact}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final page in SeriesWorkspacePage.values)
        CNSidebarItem(
          key: ValueKey('series-workspace-page-${page.name}'),
          label: page.label,
          icon: page.icon,
          compact: compact,
          selected: _selected == page,
          onTap: () => _select(page),
        ),
    ],
  );

  Widget _sidebar(BuildContext context) {
    final onBack = widget.onBack;
    final manageBackground = widget.onManageBackground;
    final contents = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_collapsed) ...[
          _toggle(context),
          if (onBack != null)
            _iconButton(
              context,
              label: '返回书库',
              icon: CupertinoIcons.chevron_back,
              onPressed: onBack,
            ),
        ] else
          Row(
            children: [
              if (onBack != null)
                _iconButton(
                  context,
                  label: '返回书库',
                  icon: CupertinoIcons.chevron_back,
                  onPressed: onBack,
                ),
              const Spacer(),
              _toggle(context),
            ],
          ),
        Expanded(
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_collapsed) _identity(context),
                if (_collapsed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: CNSpace.xs),
                    child: Divider(
                      height: 1,
                      color: CNPalette.of(context).separator,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      CNSpace.xs,
                      CNSpace.lg,
                      CNSpace.xs,
                      CNSpace.xxs,
                    ),
                    child: Text(
                      '作品',
                      style: CNTypography.caption.copyWith(
                        color: CNPalette.of(context).textTertiary,
                      ),
                    ),
                  ),
                _navigation(compact: _collapsed),
              ],
            ),
          ),
        ),
        if (manageBackground != null) ...[
          const SizedBox(height: CNSpace.xs),
          CNSidebarItem(
            label: '作品背景',
            icon: CupertinoIcons.photo_on_rectangle,
            compact: _collapsed,
            selected: false,
            onTap: manageBackground,
          ),
        ],
      ],
    );
    if (!_collapsed) {
      return CNSidebar(
        key: const ValueKey('series-workspace-sidebar'),
        child: contents,
      );
    }
    // CNSidebar's full-width padding is too wide for a 54px icon rail. Keep
    // its palette and controls, with enough width for a 44px touch target.
    return SizedBox(
      key: const ValueKey('series-workspace-sidebar'),
      width: _collapsedWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: CNPalette.of(context).sidebar,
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              CNSpace.xs,
              CNSpace.xs,
              CNSpace.xs,
              0,
            ),
            child: Row(
              children: [
                if (widget.onBack case final onBack?)
                  _iconButton(
                    context,
                    label: '返回书库',
                    icon: CupertinoIcons.chevron_back,
                    onPressed: onBack,
                  ),
                Expanded(
                  child: Tooltip(
                    message: widget.title,
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
                if (widget.onManageBackground case final manage?)
                  _iconButton(
                    context,
                    label: '作品背景',
                    icon: CupertinoIcons.photo_on_rectangle,
                    onPressed: manage,
                  ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            primary: false,
            padding: const EdgeInsets.all(CNSpace.xs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: CNSpace.xxs,
              children: [
                for (final page in SeriesWorkspacePage.values)
                  Semantics(
                    selected: _selected == page,
                    child: TextButton.icon(
                      key: ValueKey('series-workspace-page-${page.name}'),
                      onPressed: () => _select(page),
                      style: TextButton.styleFrom(
                        foregroundColor: _selected == page
                            ? palette.textPrimary
                            : palette.textSecondary,
                        backgroundColor: _selected == page
                            ? palette.selected
                            : Colors.transparent,
                        minimumSize: Size(0, _touch(context) ? 44 : 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: CNSpace.sm,
                          vertical: CNSpace.xs,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: const RoundedRectangleBorder(
                          borderRadius: CNRadius.item,
                        ),
                      ),
                      icon: Icon(page.icon, size: 17),
                      label: Text(page.label, softWrap: false),
                    ),
                  ),
              ],
            ),
          ),
        ],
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
