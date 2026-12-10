import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../library/library_macos_chrome.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

// The first frame after selecting a source belongs to its native page,
// including while the source is still starting.
PageRoute<T> webComicEntryRoute<T>(WidgetBuilder build) => PageRouteBuilder<T>(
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
    error is FormatException ? error.message : tr('书源未能完成请求，请检查网络或更新书源后重试。');
