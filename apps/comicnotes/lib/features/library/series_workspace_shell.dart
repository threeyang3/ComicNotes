import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

enum SeriesWorkspacePage {
  reading('阅读首页', '阅读', 'book', CupertinoIcons.book),
  resources('卷册与资源', '资源', 'books.vertical', CupertinoIcons.square_stack_3d_up),
  metadata('作品资料', '资料', 'info.circle', CupertinoIcons.info_circle),
  activity('笔记与记录', '笔记', 'note.text', CupertinoIcons.doc_text);

  const SeriesWorkspacePage(
    this._label,
    this._shortLabel,
    this.symbol,
    this.icon,
  );
  final String _label, _shortLabel, symbol;
  String get label => tr(_label);
  String get shortLabel => tr(_shortLabel);
  final IconData icon;
}

abstract final class SeriesWorkspaceLayout {
  static const maxContentWidth = 1200.0;

  static double horizontalInset(double width) =>
      width < 650 ? CNSpace.md : CNSpace.xl;

  static EdgeInsets pagePadding(double width) {
    final inset = horizontalInset(width);
    return EdgeInsets.fromLTRB(inset, CNSpace.xl, inset, CNSpace.xxl);
  }
}

class SeriesWorkspaceHeading extends StatelessWidget {
  const SeriesWorkspaceHeading({
    super.key,
    required this.title,
    this.action,
    this.trailing,
  });

  final String title;
  final Widget? action;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: CNTypography.titleLarge.copyWith(
          color: CNPalette.of(context).textPrimary,
        ),
      ),
    );
    final content = action == null
        ? heading
        : Wrap(
            spacing: CNSpace.lg,
            runSpacing: CNSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [heading, action!],
          );
    if (trailing == null) return content;
    return Row(
      spacing: CNSpace.xs,
      children: [
        Expanded(child: content),
        trailing!,
      ],
    );
  }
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
    this.backButton,
    this.phoneTitle,
    this.phoneTrailing,
    this.phoneWideTrailing = false,
  });

  final SeriesWorkspacePage initialPage;
  final SeriesWorkspacePageBuilder pageBuilder;
  final Widget? backButton;
  final String? phoneTitle;
  final Widget? phoneTrailing;
  final bool phoneWideTrailing;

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
        symbol: page.symbol,
        compact: compact,
        selected: _selected == page,
        onTap: () => _select(page),
      ),
  ];

  Widget _sidebar(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final separator = MediaQuery.highContrastOf(context)
        ? palette.textSecondary
        : palette.separator;
    final toggle = IconButton(
      key: const ValueKey('series-workspace-sidebar-toggle'),
      tooltip: _collapsed ? tr('展开作品侧栏') : tr('收起作品侧栏'),
      onPressed: () => setState(() => _collapsed = !_collapsed),
      style: IconButton.styleFrom(
        foregroundColor: palette.textSecondary,
        minimumSize: Size.square(touch ? 44 : 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: const CNSystemSymbol(
        'sidebar.left',
        fallback: CupertinoIcons.sidebar_left,
        size: 20,
      ),
    );
    final horizontalInset = _collapsed ? CNSpace.xxs : CNSpace.sm;
    final contents = ListView(
      primary: false,
      padding: EdgeInsets.symmetric(
        horizontal: horizontalInset,
        vertical: CNSpace.sm,
      ),
      children: [
        if (!_collapsed && widget.backButton != null)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [widget.backButton!, toggle],
          )
        else ...[
          if (widget.backButton case final back?) Center(child: back),
          Align(
            alignment: _collapsed
                ? Alignment.center
                : AlignmentDirectional.centerEnd,
            child: toggle,
          ),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(vertical: CNSpace.xs),
          child: Divider(height: 1, thickness: 1, color: separator),
        ),
        ..._tabs(compact: _collapsed),
      ],
    );
    return SizedBox(
      key: const ValueKey('series-workspace-sidebar'),
      width: _collapsed ? _collapsedWidth : CNLayout.sidebarWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: CNWindowGlassScope.color(
            context,
            Color.lerp(palette.canvas, palette.sidebar, .55)!,
            opacity: .24,
          ),
          border: BorderDirectional(end: BorderSide(color: separator)),
        ),
        child: contents,
      ),
    );
  }

  Widget _narrowNavigation(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final back = widget.backButton;
    final tabs = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      primary: false,
      padding: EdgeInsetsDirectional.fromSTEB(
        back == null ? CNSpace.md : CNSpace.xxs,
        CNSpace.xxs,
        CNSpace.md,
        CNSpace.xxs,
      ),
      child: CNSegmentedButton<SeriesWorkspacePage>(
        selected: {_selected},
        showSelectedIcon: false,
        onSelectionChanged: (pages) => _select(pages.single),
        segments: [
          for (final page in SeriesWorkspacePage.values)
            ButtonSegment(
              value: page,
              label: ConstrainedBox(
                key: ValueKey('series-workspace-page-${page.name}'),
                // The shared segmented control adds 16×10 pt around labels.
                constraints: BoxConstraints(
                  minWidth: touch ? 28 : 0,
                  minHeight: touch ? 34 : 24,
                ),
                child: Align(
                  alignment: Alignment.center,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Tooltip(
                    message: page.label,
                    excludeFromSemantics: true,
                    child: Semantics(
                      label: page.label,
                      excludeSemantics: true,
                      child: Text(page.shortLabel, maxLines: 1),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return DecoratedBox(
      key: const ValueKey('series-workspace-tabs'),
      decoration: BoxDecoration(
        color: CNWindowGlassScope.color(context, palette.sidebar, opacity: .24),
        border: Border(bottom: BorderSide(color: palette.separator)),
      ),
      child: back == null
          ? tabs
          : Padding(
              padding: const EdgeInsetsDirectional.only(start: CNSpace.xxs),
              child: Row(
                children: [
                  back,
                  Expanded(child: tabs),
                ],
              ),
            ),
    );
  }

  Widget _phoneNavigation(BuildContext context, String title) {
    final palette = CNPalette.of(context);
    final back = CNGlassCapsule(
      child: IconButton(
        tooltip: tr('返回'),
        onPressed: () => Navigator.maybePop(context),
        style: IconButton.styleFrom(
          fixedSize: const Size.square(44),
          visualDensity: VisualDensity.standard,
          padding: EdgeInsets.zero,
        ),
        icon: const CNSystemSymbol(
          'chevron.left',
          fallback: CupertinoIcons.chevron_left,
          size: 20,
        ),
      ),
    );
    final titleText = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: CNTypography.title.copyWith(color: palette.textPrimary),
    );
    return Material(
      color: palette.canvas,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: math.max(
                48,
                MediaQuery.textScalerOf(context).scale(18) + 10,
              ),
              child: widget.phoneWideTrailing
                  ? Row(
                      spacing: CNSpace.xs,
                      children: [
                        back,
                        Expanded(child: titleText),
                        ?widget.phoneTrailing,
                      ],
                    )
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [back, ?widget.phoneTrailing],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 52),
                          child: titleText,
                        ),
                      ],
                    ),
            ),
            CupertinoSlidingSegmentedControl<SeriesWorkspacePage>(
              groupValue: _selected,
              backgroundColor: palette.sidebar,
              thumbColor: palette.surfaceElevated,
              onValueChanged: (page) {
                if (page != null) _select(page);
              },
              children: {
                for (final page in SeriesWorkspacePage.values)
                  page: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Align(
                      alignment: Alignment.center,
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        page.shortLabel,
                        key: ValueKey('series-workspace-page-${page.name}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CNTypography.body.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
              },
            ),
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
      final phoneTitle = widget.phoneTitle;
      final wide = phoneTitle == null && constraints.maxWidth >= minimumWidth;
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
                FocusTraversalGroup(
                  child: phoneTitle == null
                      ? _narrowNavigation(context)
                      : _phoneNavigation(context, phoneTitle),
                ),
                Expanded(child: _body()),
              ],
            );
    },
  );
}
