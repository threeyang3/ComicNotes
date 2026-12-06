import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../library/library_macos_chrome.dart';
import '../library/windows_library_window_chrome.dart';

const webComicRouteSettings = WindowsLibraryWindowChrome.onlineRouteSettings;

// The first frame after selecting a source belongs to its native page,
// including while the source is still starting.
PageRoute<T> webComicEntryRoute<T>(WidgetBuilder build) => PageRouteBuilder<T>(
  settings: webComicRouteSettings,
  transitionDuration: Duration.zero,
  reverseTransitionDuration: Duration.zero,
  pageBuilder: (context, _, _) => build(context),
);

PreferredSizeWidget webComicBar(
  BuildContext context,
  String title, [
  List<Widget> actions = const [],
]) {
  final label = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
  final windows = WindowsLibraryWindowChromeScope.maybeOf(context);
  final route = ModalRoute.of(context);
  final metrics = windows?.metrics.value;
  if (windows != null &&
      route != null &&
      route.settings == webComicRouteSettings &&
      metrics != null) {
    final navigator = Navigator.of(context);
    return WindowsIntegratedTitlebar(
      metrics: metrics,
      dragRegionKey: const ValueKey('web-comic-window-drag-region'),
      captionSpaceKey: const ValueKey('web-comic-window-caption-space'),
      onDragRegionChanged: (bounds) => windows.updateDragRegion(route, bounds),
      controls: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (navigator.canPop()) const BackButton(),
          DefaultTextStyle.merge(
            style: Theme.of(context).textTheme.titleMedium,
            child: label,
          ),
          ...actions,
        ],
      ),
    );
  }
  return CNCompactWindowToolbar.usesCompactLayout(context) &&
          Navigator.canPop(context)
      ? LibraryCompactWindowToolbar(
          title: label,
          onBack: () => Navigator.maybePop(context),
          actions: [
            if (actions.isNotEmpty)
              IconButtonTheme(
                data: IconButtonThemeData(
                  style: CNCompactWindowToolbar.buttonStyle(
                    context,
                  ).copyWith(iconSize: const WidgetStatePropertyAll(18)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
          ],
        )
      : AppBar(title: label, actions: actions);
}

String webComicError(Object error) =>
    error is FormatException ? error.message : '书源未能完成请求，请检查网络或更新书源后重试。';
