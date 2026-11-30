import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'library_macos_chrome.dart';
import 'windows_library_window_chrome.dart';

class SeriesWindowToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  const SeriesWindowToolbar({
    super.key,
    this.windowsChrome,
    this.windowsTitlebar,
    required this.onBack,
    required this.actions,
  });

  final WindowsLibraryWindowChrome? windowsChrome;
  final WindowsLibraryTitlebarMetrics? windowsTitlebar;
  final VoidCallback onBack;
  final List<Widget> actions;

  @override
  Size get preferredSize => switch (windowsTitlebar) {
    final metrics? => WindowsIntegratedTitlebar.sizeFor(metrics),
    null => const Size.fromHeight(CNCompactWindowToolbar.height),
  };

  @override
  Widget build(BuildContext context) {
    final chrome = windowsChrome;
    final metrics = windowsTitlebar;
    final route = ModalRoute.of(context);
    if (chrome == null || metrics == null || route == null) {
      return LibraryCompactWindowToolbar(
        onBack: onBack,
        glassActions: false,
        actions: actions,
      );
    }

    final back = IconButton(
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      style: CNCompactWindowToolbar.buttonStyle(context),
      onPressed: onBack,
      icon: const CNSystemSymbol(
        'chevron.left',
        fallback: CupertinoIcons.chevron_left,
        size: 19,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: CNPalette.of(context).separator, width: .5),
        ),
      ),
      child: WindowsIntegratedTitlebar(
        key: const ValueKey('series-window-titlebar'),
        metrics: metrics,
        dragRegionKey: const ValueKey('series-window-drag-region'),
        captionSpaceKey: const ValueKey('series-window-caption-space'),
        onDragRegionChanged: (bounds) => chrome.updateDragRegion(route, bounds),
        controls: CNMacControlGroup(
          liveGlass: false,
          glassEnabled: false,
          radius: 16,
          child: Row(
            key: const ValueKey('series-window-controls'),
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [back, ...actions],
          ),
        ),
      ),
    );
  }
}
