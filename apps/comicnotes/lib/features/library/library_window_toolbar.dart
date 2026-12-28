import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../editorial/local_copy_dialog.dart';
import 'adaptive_library_navigation.dart';
import 'library_macos_chrome.dart';
import 'windows_library_window_chrome.dart';

/// Inserts the iPad shell actions into a page's own functional toolbar.
typedef LibraryPageToolsBuilder = Widget Function(List<Widget> actions);

typedef LibraryWindowCount = ({String label, String? semanticsLabel});

List<String> get libraryCoverSizeLabels => [
  tr('小封面'),
  tr('中封面'),
  tr('大封面'),
  tr('特大封面'),
];

class LibraryPageHeading extends StatefulWidget {
  const LibraryPageHeading({
    super.key,
    required this.heading,
    required this.buildTools,
    this.actions = const [],
  });

  final Widget heading;
  final LibraryPageToolsBuilder buildTools;
  final List<Widget> actions;

  @override
  State<LibraryPageHeading> createState() => _LibraryPageHeadingState();
}

class _LibraryPageHeadingState extends State<LibraryPageHeading> {
  final _toolsKey = GlobalKey(debugLabel: 'library-heading-tools');

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const headingSpace = 124.0;
      final toolbar = widget.buildTools(widget.actions);
      final toolWidth = switch (toolbar) {
        LibraryPageTools() => toolbar._idealWidth,
        PhoneLibraryTools() => toolbar._idealWidth,
        _ => 0.0,
      };
      // Keep open popup menus attached when the toolbar moves to a new row.
      final tools = KeyedSubtree(key: _toolsKey, child: toolbar);
      if (constraints.maxWidth >= headingSpace + toolWidth) {
        return Row(
          spacing: 16,
          crossAxisAlignment: toolbar is PhoneLibraryTools
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.end,
          children: [
            Expanded(child: widget.heading),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth - headingSpace,
              ),
              child: tools,
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          widget.heading,
          Align(alignment: AlignmentDirectional.centerEnd, child: tools),
        ],
      );
    },
  );
}

/// Phone destinations live in the tab bar. Page controls stay by their title.
class PhoneLibraryTools extends StatelessWidget {
  const PhoneLibraryTools({
    super.key,
    this.onSearch,
    this.onShelves,
    this.onStatistics,
    this.onImport,
    this.onOpenLocal,
    this.onImportFolder,
    this.onRescanLocalFolder,
    this.onAdd,
    this.onSources,
    this.onCloudLibrary,
    this.onOnlineCatalogs,
    this.onWebComics,
    this.onCloseSearch,
    this.search,
    required this.actions,
    this.importTooltip,
  });

  final VoidCallback? onSearch, onShelves, onStatistics, onCloseSearch;
  final VoidCallback? onImport, onOpenLocal, onImportFolder, onSources;
  final VoidCallback? onRescanLocalFolder;
  final VoidCallback? onCloudLibrary, onOnlineCatalogs, onWebComics;
  final VoidCallback? onAdd;
  final Widget? search;
  final List<Widget> actions;
  final String? importTooltip;

  double get _idealWidth =>
      8 +
      44.0 *
          (actions.length +
              (onCloudLibrary == null ? 0 : 1) +
              [onSearch, onShelves, onStatistics, onImport].nonNulls.length);

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final style = LibraryPageTools.buttonStyle(
      context,
    ).copyWith(foregroundColor: WidgetStatePropertyAll(palette.textPrimary));
    final pageActions = [
      if (onCloudLibrary case final open?)
        _CloudLibraryButton(onPressed: open, touch: true),
      ...actions,
    ];
    if (search case final field?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 4,
            children: [
              Expanded(child: field),
              TextButton(onPressed: onCloseSearch, child: Text(tr('取消'))),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Wrap(children: pageActions),
          ),
        ],
      );
    }
    return CNGlassCapsule(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ...pageActions,
            if (onStatistics != null)
              IconButton(
                tooltip: tr('阅读统计'),
                style: style,
                onPressed: onStatistics,
                icon: const CNSystemSymbol(
                  'chart.bar.xaxis',
                  fallback: CupertinoIcons.chart_bar,
                  size: 23,
                ),
              ),
            if (onShelves != null)
              IconButton(
                tooltip: tr('书库分类'),
                style: style,
                onPressed: onShelves,
                icon: const CNSystemSymbol(
                  'square.grid.2x2',
                  fallback: CupertinoIcons.square_grid_2x2,
                  size: 23,
                ),
              ),
            if (onSearch != null)
              IconButton(
                key: const ValueKey('library-search-button'),
                tooltip: tr('搜索'),
                style: style,
                onPressed: onSearch,
                icon: const CNSystemSymbol(
                  'magnifyingglass',
                  fallback: CupertinoIcons.search,
                  size: 23,
                ),
              ),
            if (onImport case final importFiles?)
              _importMenu(
                context,
                tooltip: importTooltip ?? tr('导入漫画'),
                onImport: importFiles,
                onOpenLocal: onOpenLocal,
                onImportFolder: onImportFolder,
                onRescanLocalFolder: onRescanLocalFolder,
                onAdd: onAdd,
                onSources: onSources,
                onCloudLibrary: onCloudLibrary,
                onOnlineCatalogs: onOnlineCatalogs,
                onWebComics: onWebComics,
                style: style,
                iconSize: 23,
                icon: CNSystemSymbol(
                  'plus',
                  fallback: CupertinoIcons.plus,
                  size: 25,
                  color: palette.accent,
                ),
                position: PopupMenuPosition.under,
              ),
          ],
        ),
      ),
    );
  }
}

class LibraryPageTools extends StatelessWidget {
  const LibraryPageTools({
    super.key,
    required this.collapsed,
    required this.onToggleSidebar,
    required this.onImport,
    this.onOpenLocal,
    required this.onImportFolder,
    this.onRescanLocalFolder,
    required this.onAdd,
    required this.onSources,
    this.onCloudLibrary,
    this.onOnlineCatalogs,
    this.onWebComics,
    required this.onSearch,
    required this.actions,
    this.onReceiveFromComputer,
    this.search,
    this.destinations,
    this.importTooltip,
  });

  final bool collapsed;
  final VoidCallback onToggleSidebar, onImport, onImportFolder, onAdd;
  final VoidCallback? onRescanLocalFolder;
  final VoidCallback? onSources, onReceiveFromComputer, onSearch, onOpenLocal;
  final VoidCallback? onCloudLibrary, onOnlineCatalogs, onWebComics;
  final List<Widget> actions;
  final Widget? search;
  final LibraryToolbarDestinations? destinations;
  final String? importTooltip;

  static const _buttonExtent = 44.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 3, vertical: 2);

  double get _idealWidth =>
      _padding.horizontal +
      (2 +
              (onSearch == null ? 0 : 1) +
              (destinations?.count ?? 0) +
              (onCloudLibrary == null ? 0 : 1) +
              actions.length) *
          _buttonExtent;

  static ButtonStyle buttonStyle(BuildContext context) => IconButton.styleFrom(
    foregroundColor: CNPalette.of(context).textSecondary,
    fixedSize: const Size.square(_buttonExtent),
    minimumSize: const Size.square(_buttonExtent),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  @override
  Widget build(BuildContext context) {
    final navigation = AdaptiveLibraryNavigation.maybeOf(context);
    final compact = navigation?.compact == true;
    final style = buttonStyle(context);
    final controls = [
      _sidebarButton(
        compact: compact,
        collapsed: collapsed,
        onPressed: compact ? navigation!.controller.toggle : onToggleSidebar,
        style: style,
        iconSize: 22,
      ),
      _importMenu(
        context,
        tooltip: importTooltip ?? tr('导入漫画'),
        onImport: onImport,
        onOpenLocal: onOpenLocal,
        onImportFolder: onImportFolder,
        onRescanLocalFolder: onRescanLocalFolder,
        onAdd: onAdd,
        onSources: onSources,
        onCloudLibrary: onCloudLibrary,
        onOnlineCatalogs: onOnlineCatalogs,
        onWebComics: onWebComics,
        onReceiveFromComputer: onReceiveFromComputer,
        style: style,
        iconSize: 22,
        position: PopupMenuPosition.under,
      ),
    ];
    final secondary = [
      if (onCloudLibrary case final open?)
        _CloudLibraryButton(onPressed: open, touch: true),
      ...actions,
      ...?destinations?.buttons(context),
    ];
    const radius = 17.0;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: search == null ? 1 : null,
      child: CNLiquidGlass(
        key: const ValueKey('library-page-toolbar'),
        radius: radius,
        fallbackDecoration: CNMacControlGroup.decoration(
          context,
          radius: radius,
        ),
        child: Padding(
          padding: _padding,
          child: search == null
              ? Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (onSearch != null)
                      IconButton(
                        key: const ValueKey('library-search-button'),
                        tooltip: tr('搜索'),
                        onPressed: onSearch,
                        style: style,
                        icon: const CNSystemSymbol(
                          'magnifyingglass',
                          fallback: CupertinoIcons.search,
                          size: 23,
                        ),
                      ),
                    ...controls,
                    ...secondary,
                  ],
                )
              : LayoutBuilder(
                  builder: (context, bounds) {
                    final inline = bounds.maxWidth >= 196 + _idealWidth;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 3,
                                ),
                                child: search,
                              ),
                            ),
                            ...controls,
                            if (inline) ...secondary,
                          ],
                        ),
                        if (!inline && secondary.isNotEmpty)
                          Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                              7,
                              2,
                              3,
                              5,
                            ),
                            child: Wrap(children: secondary),
                          ),
                      ],
                    );
                  },
                ),
        ),
      ),
    );
  }
}

Widget _sidebarButton({
  required bool compact,
  required bool collapsed,
  required VoidCallback onPressed,
  required ButtonStyle style,
  required double iconSize,
}) => IconButton(
  key: ValueKey(compact || collapsed ? 'sidebar-expand' : 'sidebar-collapse'),
  tooltip: compact
      ? tr('打开导航')
      : collapsed
      ? tr('展开侧栏')
      : tr('收起侧栏'),
  style: style,
  onPressed: onPressed,
  icon: CNSystemSymbol(
    'sidebar.left',
    fallback: CupertinoIcons.sidebar_left,
    size: iconSize,
  ),
);

class LibraryToolbarDestinations {
  const LibraryToolbarDestinations({
    required this.selected,
    required this.onSelected,
    required this.showSources,
  });

  final String selected;
  final ValueChanged<String> onSelected;
  final bool showSources;

  int get count => showSources ? 4 : 3;

  List<Widget> buttons(BuildContext context) {
    final touch = CNTheme.usesTouchLayout(context);
    final current = selected.startsWith('tag:')
        ? '题材标签' // l10n-ignore
        : selected;
    Widget item(String id, String label, String symbol, IconData icon) {
      final active = current == id;
      return IconButton(
        key: ValueKey('library-destination-$id'),
        tooltip: label,
        isSelected: active,
        onPressed: () => onSelected(id),
        style: touch
            ? LibraryPageTools.buttonStyle(context).copyWith(
                backgroundColor: WidgetStatePropertyAll(
                  active ? CNPalette.of(context).selected : null,
                ),
              )
            : LibraryWindowToolbar.buttonStyle(context, active: active),
        icon: CNSystemSymbol(symbol, fallback: icon, size: touch ? 23 : 19),
      );
    }

    return [
      item(
        '媒体库', // l10n-ignore
        tr('媒体库'),
        'books.vertical',
        CupertinoIcons.rectangle_stack,
      ),
      item(
        '题材标签', // l10n-ignore
        tr('题材标签'),
        'tag',
        CupertinoIcons.tag,
      ),
      item(
        '阅读统计', // l10n-ignore
        tr('阅读统计'),
        'chart.bar.xaxis',
        CupertinoIcons.chart_bar,
      ),
      if (showSources)
        item(
          '网盘来源', // l10n-ignore
          tr('网盘来源'),
          'icloud',
          CupertinoIcons.cloud,
        ),
    ];
  }
}

Widget _importMenu(
  BuildContext context, {
  required String tooltip,
  required VoidCallback onImport,
  VoidCallback? onOpenLocal,
  VoidCallback? onImportFolder,
  VoidCallback? onRescanLocalFolder,
  VoidCallback? onAdd,
  required VoidCallback? onSources,
  VoidCallback? onCloudLibrary,
  VoidCallback? onOnlineCatalogs,
  VoidCallback? onWebComics,
  VoidCallback? onReceiveFromComputer,
  required ButtonStyle style,
  required double iconSize,
  Widget? icon,
  PopupMenuPosition? position,
}) => CNPopupMenuButton<String>(
  key: const ValueKey('library-import-menu'),
  tooltip: tooltip,
  style: style,
  icon:
      icon ??
      CNSystemSymbol('plus', fallback: CupertinoIcons.plus, size: iconSize),
  position: position,
  onSelected: (value) {
    switch (value) {
      case 'openLocal':
        onOpenLocal?.call();
      case 'local':
        onImport();
      case 'cbr':
      case 'kindle':
        if (context.mounted) showLocalCopyDialog(context, cbr: value == 'cbr');
      case 'folder':
        onImportFolder?.call();
      case 'rescanLocalFolder':
        onRescanLocalFolder?.call();
      case 'computer':
        onReceiveFromComputer?.call();
      case 'record':
        onAdd?.call();
      case 'cloud':
        onSources?.call();
      case 'webComics':
        onWebComics?.call();
      case 'cloudLibrary':
        onCloudLibrary?.call();
      case 'opds':
        onOnlineCatalogs?.call();
    }
  },
  itemBuilder: (_) => [
    if (onOpenLocal != null)
      PopupMenuItem(value: 'openLocal', child: Text(tr('临时打开本地漫画…'))),
    PopupMenuItem(value: 'local', child: Text(tr('导入本地文件…'))),
    if (onImportFolder != null)
      PopupMenuItem(value: 'folder', child: Text(tr('导入本地文件夹…'))),
    if (onRescanLocalFolder != null)
      PopupMenuItem(
        value: 'rescanLocalFolder',
        child: Text(tr('重新扫描上次导入的文件夹…')),
      ),
    if (onReceiveFromComputer != null)
      PopupMenuItem(value: 'computer', child: Text(tr('从电脑接收…'))),
    if (onCloudLibrary != null)
      PopupMenuItem(value: 'cloudLibrary', child: Text(tr('漫笺云端漫画库'))),
    if (onSources != null)
      PopupMenuItem(value: 'cloud', child: Text(tr('浏览网盘漫画…'))),
    if (onWebComics != null)
      PopupMenuItem(value: 'webComics', child: Text(tr('漫画网站…'))),
    if (onOnlineCatalogs != null)
      PopupMenuItem(value: 'opds', child: Text(tr('在线书库（OPDS）…'))),
    if (!kIsWeb &&
        const {
          TargetPlatform.macOS,
          TargetPlatform.windows,
          TargetPlatform.linux,
        }.contains(defaultTargetPlatform)) ...[
      const PopupMenuDivider(),
      if (defaultTargetPlatform == TargetPlatform.macOS)
        PopupMenuItem(value: 'cbr', child: Text(tr('CBR 转为 CBZ…'))),
      PopupMenuItem(value: 'kindle', child: Text(tr('编辑 Kindle 书目…'))),
    ],
    if (onAdd != null) ...[
      const PopupMenuDivider(),
      PopupMenuItem(value: 'record', child: Text(tr('手动创建条目…'))),
    ],
  ],
);

/// The built-in shelf has its own top-level destination. Reserve the cloud
/// symbol for drive sources, including when the sidebar is collapsed.
class _CloudLibraryButton extends StatelessWidget {
  const _CloudLibraryButton({required this.onPressed, required this.touch});

  final VoidCallback onPressed;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final compact = touch || MediaQuery.sizeOf(context).width < 680;
    final title = tr('漫笺云端漫画库');
    final style = TextButton.styleFrom(
      foregroundColor: CNPalette.of(context).accent,
      minimumSize: Size.square(touch ? 44 : 28),
      padding: EdgeInsets.symmetric(horizontal: touch ? 2 : 8),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: touch ? 12 : 13,
      ),
      shape: const StadiumBorder(),
    );
    return Tooltip(
      message: title,
      excludeFromSemantics: true,
      child: TextButton(
        key: const ValueKey('manjian-cloud-library-button'),
        onPressed: onPressed,
        style: style,
        child: compact
            ? SizedBox(
                width: 40,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(tr('云书库'), semanticsLabel: title, maxLines: 1),
                ),
              )
            : MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.2,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    const CNSystemSymbol(
                      'building.columns.fill',
                      fallback: Icons.account_balance_rounded,
                      size: 17,
                    ),
                    Text(tr('云端漫画库'), semanticsLabel: title, maxLines: 1),
                  ],
                ),
              ),
      ),
    );
  }
}

class LibraryUnitButton extends StatelessWidget {
  const LibraryUnitButton({
    super.key,
    required this.singleBooks,
    required this.onPressed,
  });

  final bool singleBooks;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final touch = CNTheme.usesTouchLayout(context);
    return IconButton(
      key: const ValueKey('library-unit-toggle'),
      tooltip: singleBooks ? tr('切换到系列') : tr('切换到单本'),
      style: touch
          ? LibraryPageTools.buttonStyle(context)
          : LibraryWindowToolbar.buttonStyle(context),
      onPressed: onPressed,
      icon: CNSystemSymbol(
        singleBooks ? 'square.stack' : 'book',
        fallback: singleBooks
            ? CupertinoIcons.square_stack
            : CupertinoIcons.book,
        size: libraryBrowseSymbolSize(context),
      ),
    );
  }
}

/// Desktop window controls, navigation, import and search.
class LibraryWindowToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  const LibraryWindowToolbar({
    super.key,
    required this.title,
    this.countLabel,
    this.liveCount,
    required this.collapsed,
    required this.onToggleSidebar,
    required this.onImport,
    this.onOpenLocal,
    required this.onImportFolder,
    this.onRescanLocalFolder,
    required this.onAdd,
    required this.onSources,
    this.onCloudLibrary,
    this.onOnlineCatalogs,
    this.onWebComics,
    this.onSearch,
    this.search,
    this.unitAction,
    this.actions,
    this.trailing,
    this.destinations,
    this.quietDestinations = false,
    this.importTooltip,
    this.windowsTitlebar,
    this.onWindowsDragRegionChanged,
  });
  final String title;
  final String? countLabel;
  final ValueListenable<LibraryWindowCount?>? liveCount;
  final bool collapsed;
  final VoidCallback onToggleSidebar, onImport, onImportFolder, onAdd;
  final VoidCallback? onRescanLocalFolder;
  final VoidCallback? onSources, onOpenLocal;
  final VoidCallback? onCloudLibrary, onOnlineCatalogs, onWebComics;
  final VoidCallback? onSearch;
  final Widget? search, actions, trailing;
  final LibraryUnitButton? unitAction;
  final LibraryToolbarDestinations? destinations;
  final bool quietDestinations;
  final String? importTooltip;
  final WindowsLibraryTitlebarMetrics? windowsTitlebar;
  final ValueChanged<Rect>? onWindowsDragRegionChanged;

  static const _buttonSize = Size.square(28);
  static const _unitActionGap = 8.0;

  @override
  Size get preferredSize => switch (windowsTitlebar) {
    final metrics? => WindowsIntegratedTitlebar.sizeFor(metrics),
    null => const Size.fromHeight(CNCompactWindowToolbar.height),
  };

  static ButtonStyle buttonStyle(BuildContext context, {bool active = false}) {
    return usesDesktopLibraryChrome(context)
        ? macLibraryIconStyle(context, size: _buttonSize, active: active)
        : IconButton.styleFrom(
            foregroundColor: CNPalette.of(context).textSecondary,
            fixedSize: _buttonSize,
            minimumSize: _buttonSize,
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          );
  }

  @override
  Widget build(BuildContext context) {
    final mac = usesDesktopLibraryChrome(context);
    final palette = CNPalette.of(context);
    final style = buttonStyle(context);
    Widget actionGroup(Widget child, {bool liveGlass = false}) => mac
        ? CNMacControlGroup(
            liveGlass: liveGlass,
            padding: EdgeInsets.zero,
            child: child,
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              color: palette.textPrimary.withValues(
                alpha: palette.dark ? .05 : .04,
              ),
              border: Border.all(
                color: palette.separator.withValues(alpha: .58),
              ),
              borderRadius: CNRadius.control,
            ),
            child: child,
          );
    Widget destinationGroup(Widget child) {
      if (!quietDestinations || MediaQuery.highContrastOf(context)) {
        return actionGroup(child);
      }
      final surface = mac
          ? CNMacControlGroup.decoration(context)
          : const BoxDecoration(borderRadius: CNRadius.control);
      return DecoratedBox(
        decoration: surface.copyWith(
          color: palette.surfaceElevated.withValues(alpha: .30),
          border: Border.all(
            color: palette.separator.withValues(alpha: .52),
            width: .5,
          ),
        ),
        child: child,
      );
    }

    final searchAction = onSearch == null
        ? null
        : IconButton(
            key: const ValueKey('library-search-button'),
            tooltip: tr('搜索'),
            onPressed: onSearch,
            style: style,
            icon: const CNSystemSymbol(
              'magnifyingglass',
              fallback: CupertinoIcons.search,
              size: 19,
            ),
          );
    final sidebarAction = _sidebarButton(
      compact: false,
      collapsed: collapsed,
      onPressed: onToggleSidebar,
      style: style,
      iconSize: 19,
    );
    final importAction = _importMenu(
      context,
      tooltip: importTooltip ?? tr('导入漫画'),
      onImport: onImport,
      onOpenLocal: onOpenLocal,
      onImportFolder: onImportFolder,
      onRescanLocalFolder: onRescanLocalFolder,
      onAdd: onAdd,
      onSources: onSources,
      onCloudLibrary: onCloudLibrary,
      onOnlineCatalogs: onOnlineCatalogs,
      onWebComics: onWebComics,
      style: style,
      iconSize: 19,
      position: mac ? PopupMenuPosition.under : null,
    );
    final leadingControls = actionGroup(
      Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [sidebarAction, importAction],
        ),
      ),
      liveGlass: true,
    );
    final cloudLibraryAction = onCloudLibrary == null
        ? null
        : _CloudLibraryButton(onPressed: onCloudLibrary!, touch: false);
    if (windowsTitlebar case final metrics?) {
      return WindowsIntegratedTitlebar(
        key: const ValueKey('library-window-toolbar'),
        metrics: metrics,
        dragRegionKey: const ValueKey('library-window-drag-region'),
        onDragRegionChanged: onWindowsDragRegionChanged,
        controls: Row(
          key: const ValueKey('library-global-titlebar-controls'),
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            sidebarAction,
            importAction,
            ?searchAction,
            ?cloudLibraryAction,
          ],
        ),
      );
    }
    final nativeControlsWidth =
        CNCompactWindowToolbar.available &&
            !MacLibraryFullscreenScope.isFullscreen(context)
        ? 65.0
        : 0.0;
    Widget rightControls(Widget? inlineUnit) => Row(
      key: const ValueKey('library-window-actions'),
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        if (actions != null || inlineUnit != null || cloudLibraryAction != null)
          actionGroup(
            Padding(
              padding: const EdgeInsets.all(2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [?inlineUnit, ?cloudLibraryAction, ?actions],
              ),
            ),
          ),
        if (destinations != null || searchAction != null || trailing != null)
          destinationGroup(
            Padding(
              padding: const EdgeInsets.all(2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?searchAction,
                  ...?destinations?.buttons(context),
                  ?trailing,
                ],
              ),
            ),
          ),
      ],
    );
    return Padding(
      key: const ValueKey('library-window-toolbar'),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
      child: SizedBox(
        height: 36,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final available = bounds.maxWidth - nativeControlsWidth;
            // Keep the switch outside the scroller when the actions can clip.
            final pinUnit = unitAction != null && available < 540;
            final leadingReserve = search != null
                ? 252.0
                : pinUnit
                ? 128.0 + _buttonSize.width + _unitActionGap
                : 144.0;
            return Row(
              children: [
                if (nativeControlsWidth > 0)
                  SizedBox(
                    key: const ValueKey('library-native-window-controls-space'),
                    width: nativeControlsWidth,
                  ),
                leadingControls,
                const SizedBox(width: 12),
                Expanded(
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: LayoutBuilder(
                      builder: (context, titleBounds) {
                        Widget titleRow(LibraryWindowCount? count) => Row(
                          spacing: 8,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Flexible(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  key: const ValueKey('library-window-title'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w700,
                                        color: palette.textPrimary,
                                      ),
                                ),
                              ),
                            ),
                            if (count != null)
                              Text(
                                count.label,
                                key: const ValueKey('library-window-count'),
                                semanticsLabel: count.semanticsLabel,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textSecondary,
                                ),
                              ),
                          ],
                        );
                        if (titleBounds.maxWidth < 144) return titleRow(null);
                        if (liveCount case final count?) {
                          return ValueListenableBuilder(
                            valueListenable: count,
                            builder: (context, value, _) => titleRow(value),
                          );
                        }
                        return titleRow(
                          countLabel == null
                              ? null
                              : (label: countLabel!, semanticsLabel: null),
                        );
                      },
                    ),
                  ),
                ),
                if (search != null)
                  Flexible(
                    flex: 3,
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: search,
                      ),
                    ),
                  ),
                if (pinUnit)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      end: _unitActionGap,
                    ),
                    child: actionGroup(unitAction!),
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: (available - leadingReserve)
                        .clamp(0, bounds.maxWidth)
                        .toDouble(),
                  ),
                  child: _WindowToolbarActionsViewport(
                    child: rightControls(pinUnit ? null : unitAction),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The current destination title, search field and page actions below Windows chrome.
class WindowsLibraryPageHeading extends StatelessWidget {
  const WindowsLibraryPageHeading({
    super.key,
    this.title,
    this.countLabel,
    this.actions,
    this.trailing,
    this.search,
    this.unitAction,
    this.alignWithMediaContent = false,
  });

  final String? title, countLabel;
  final Widget? actions, trailing, search, unitAction;
  final bool alignWithMediaContent;

  @override
  Widget build(BuildContext context) {
    final tools = actions == null && unitAction == null && trailing == null
        ? null
        : _WindowToolbarActionsViewport(
            pageActionsOnly: true,
            child: CNMacControlGroup(
              key: const ValueKey('library-page-actions'),
              liveGlass: false,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [?unitAction, ?actions, ?trailing],
              ),
            ),
          );
    final palette = CNPalette.of(context);
    final titleLabel = title;
    final heading = titleLabel == null
        ? null
        : Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                header: true,
                child: Text(
                  titleLabel,
                  key: const ValueKey('library-page-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CNTheme.withWindowsWorkspaceFont(
                    TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
              if (countLabel case final count?)
                Text(
                  count,
                  key: const ValueKey('library-page-count'),
                  style: CNTheme.withWindowsWorkspaceFont(
                    TextStyle(fontSize: 13, color: palette.textSecondary),
                  ),
                ),
            ],
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = alignWithMediaContent
            ? mediaLibraryContentInset(constraints.maxWidth)
            : 20.0;
        final stacked =
            constraints.maxWidth - 2 * inset < 560 ||
            search != null ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        final trailingTools = tools == null
            ? null
            : Align(alignment: AlignmentDirectional.centerEnd, child: tools);
        return Padding(
          padding: EdgeInsets.fromLTRB(inset, 8, inset, 4),
          child: stacked || heading == null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [?heading, ?search, ?trailingTools],
                )
              : Row(
                  spacing: 12,
                  children: [
                    Expanded(child: heading),
                    if (trailingTools != null) Expanded(child: trailingTools),
                  ],
                ),
        );
      },
    );
  }
}

class _WindowToolbarActionsViewport extends StatefulWidget {
  const _WindowToolbarActionsViewport({
    required this.child,
    this.pageActionsOnly = false,
  });

  final Widget child;
  final bool pageActionsOnly;

  @override
  State<_WindowToolbarActionsViewport> createState() =>
      _WindowToolbarActionsViewportState();
}

class _WindowToolbarActionsViewportState
    extends State<_WindowToolbarActionsViewport> {
  final _scroll = ScrollController();
  double _contentWidth = 0;
  bool _showingPageActions = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateVisibleEnd);
  }

  bool _atPageActions(ScrollMetrics metrics) =>
      metrics.maxScrollExtent > 0 &&
      metrics.pixels >= metrics.maxScrollExtent / 2;

  void _updateVisibleEnd() {
    final showingPageActions = _atPageActions(_scroll.position);
    if (_showingPageActions != showingPageActions) {
      setState(() => _showingPageActions = showingPageActions);
    }
  }

  bool _readMetrics(ScrollMetricsNotification notification) {
    final metrics = notification.metrics;
    final width = metrics.viewportDimension + metrics.maxScrollExtent;
    final showingPageActions = _atPageActions(metrics);
    if ((_contentWidth - width).abs() > .5 ||
        _showingPageActions != showingPageActions) {
      setState(() {
        _contentWidth = width;
        _showingPageActions = showingPageActions;
      });
    }
    return false;
  }

  void _toggleVisibleEnd() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_showingPageActions ? 0 : _scroll.position.maxScrollExtent);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Keep room for both the scroll toggle and one standard toolbar action.
      final overflowing =
          constraints.maxWidth >= 56 &&
          _contentWidth > constraints.maxWidth + .5;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (overflowing)
            IconButton(
              key: const ValueKey('library-window-action-scroll-toggle'),
              tooltip: switch ((widget.pageActionsOnly, _showingPageActions)) {
                (true, true) => tr('显示前面的页面操作'),
                (true, false) => tr('显示后面的页面操作'),
                (false, true) => tr('显示导航'),
                (false, false) => tr('显示页面操作'),
              },
              style: LibraryWindowToolbar.buttonStyle(context),
              onPressed: _toggleVisibleEnd,
              icon: Icon(
                _showingPageActions ==
                        (Directionality.of(context) == TextDirection.ltr)
                    ? CupertinoIcons.chevron_right
                    : CupertinoIcons.chevron_left,
                size: 14,
              ),
            ),
          Flexible(
            key: const ValueKey('library-window-action-scroll-content'),
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: _readMetrics,
              child: SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: widget.child,
              ),
            ),
          ),
        ],
      );
    },
  );
}
