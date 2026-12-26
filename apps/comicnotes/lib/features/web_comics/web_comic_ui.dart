import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../library/library_macos_chrome.dart';
import '../library/windows_library_window_chrome.dart';

RouteSettings? get webComicRouteSettings =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
    ? WindowsLibraryWindowChrome.onlineRouteSettings
    : null;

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
  late final buttonTheme = IconButtonThemeData(
    style: CNCompactWindowToolbar.buttonStyle(
      context,
    ).copyWith(iconSize: const WidgetStatePropertyAll(18)),
  );
  final windows = WindowsLibraryWindowChromeScope.maybeOf(context);
  final metrics = windows?.metrics.value;
  final route = metrics == null ? null : ModalRoute.of(context);
  if (windows != null &&
      route != null &&
      route.settings == WindowsLibraryWindowChrome.onlineRouteSettings &&
      metrics != null) {
    // Keep the native caption and a draggable gap reachable even with a
    // long source name or large system text in a narrow window.
    final available = MediaQuery.sizeOf(context).width - metrics.trailingInset;
    return WindowsIntegratedTitlebar(
      metrics: metrics,
      dragRegionKey: const ValueKey('web-comic-window-drag-region'),
      captionSpaceKey: const ValueKey('web-comic-window-caption-space'),
      onDragRegionChanged: (bounds) => windows.updateDragRegion(route, bounds),
      controls: IconButtonTheme(
        data: buttonTheme,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (Navigator.canPop(context)) const BackButton(),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (available / 4).clamp(0.0, 240.0),
              ),
              child: DefaultTextStyle.merge(
                style: Theme.of(context).textTheme.titleMedium,
                child: label,
              ),
            ),
            ...actions,
          ],
        ),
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
                data: buttonTheme,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
          ],
        )
      : AppBar(title: label, actions: actions);
}

String webComicError(Object error) =>
    error is FormatException ? error.message : tr('书源未能完成请求，请检查网络或更新书源后重试。');

/// Shared by website and API catalogs. Local lists can also reset their filter
/// without submitting a request to a source.
class WebComicSearchField extends StatelessWidget {
  const WebComicSearchField({
    super.key,
    required this.controller,
    required this.submit,
    this.hint,
    this.label,
    this.reset,
    this.onChanged,
  });
  final TextEditingController controller;
  final VoidCallback? submit, reset;
  final ValueChanged<String>? onChanged;
  final String? hint, label;

  void _submit(BuildContext context) {
    // The icon should dismiss the soft keyboard just like the Search key.
    FocusScope.of(context).unfocus();
    submit?.call();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    textInputAction: TextInputAction.search,
    onChanged: onChanged,
    onSubmitted: submit == null ? null : (_) => _submit(context),
    decoration: InputDecoration(
      isDense: true,
      hintText: hint ?? tr('搜索作品'),
      labelText: label,
      floatingLabelBehavior: label == null
          ? null
          : FloatingLabelBehavior.always,
      suffixIcon: ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (value.text.isNotEmpty)
              IconButton(
                tooltip: tr('清除筛选'),
                onPressed: () {
                  controller.clear();
                  reset?.call();
                },
                icon: const Icon(CupertinoIcons.clear_circled, size: 16),
              ),
            IconButton(
              tooltip: tr('搜索'),
              icon: const Icon(CupertinoIcons.search, size: 18),
              onPressed: submit == null ? null : () => _submit(context),
            ),
          ],
        ),
      ),
    ),
  );
}

// Website update feeds and recent reading can contain unbounded titles,
// chapter labels and author lists. Keep the progress readable separately.
class WebComicMediaRow extends StatelessWidget {
  const WebComicMediaRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.leading,
    required this.onTap,
    this.progress,
    this.trailing,
  });
  final String title;
  final String? subtitle, progress;
  final Widget leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: CNSpace.xs),
      leading: leading,
      trailing: trailing ?? const Icon(CupertinoIcons.chevron_right, size: 16),
      title: Tooltip(
        message: title,
        excludeFromSemantics: true,
        child: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.bodyLarge,
        ),
      ),
      subtitle: subtitle == null ? null : _details(context, theme.labelMedium!),
      onTap: onTap,
    );
  }

  Widget _details(BuildContext context, TextStyle style) {
    final caption = Text(
      subtitle!,
      maxLines: progress == null ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final page = progress;
    if (page == null) return caption;
    final position = Text(page, style: style);
    final em = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    return LayoutBuilder(
      builder: (context, bounds) {
        // When a long page number would displace the source completely,
        // let the label wrap onto its own line at the requested font size.
        if (bounds.maxWidth < (page.runes.length + 2) * em + CNSpace.xs) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [caption, position],
          );
        }
        return Row(
          spacing: CNSpace.xs,
          children: [
            Expanded(child: caption),
            position,
          ],
        );
      },
    );
  }
}

class WebComicLayoutButton extends StatelessWidget {
  const WebComicLayoutButton({
    super.key,
    required this.gallery,
    required this.toggle,
  });
  final bool gallery;
  final VoidCallback toggle;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: gallery ? tr('切换到紧凑目录') : tr('切换到封面画廊'),
    onPressed: toggle,
    icon: Icon(
      gallery ? CupertinoIcons.list_bullet : CupertinoIcons.square_grid_2x2,
      size: 19,
    ),
  );
}
