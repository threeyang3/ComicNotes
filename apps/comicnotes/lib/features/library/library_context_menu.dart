import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

PopupMenuItem<T> libraryContextMenuItem<T>({
  required T value,
  required IconData icon,
  required String label,
  bool enabled = true,
  Color? foregroundColor,
}) => PopupMenuItem<T>(
  value: value,
  enabled: enabled,
  height: 32,
  padding: const EdgeInsets.symmetric(horizontal: 12),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 14, color: foregroundColor),
      const SizedBox(width: 10),
      Text(
        label,
        style: foregroundColor == null
            ? null
            : TextStyle(color: foregroundColor),
      ),
    ],
  ),
);

Future<T?> showLibraryContextMenu<T>(
  BuildContext context,
  Offset globalPosition,
  List<PopupMenuEntry<T>> items,
) {
  return cnShowMenu<T>(
    context: context,
    globalPosition: globalPosition,
    items: items,
  );
}

class LibraryMenuCommand {
  const LibraryMenuCommand(
    this.label,
    this.icon,
    this.run, {
    this.destructive = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? run;
  final bool destructive;

  PopupMenuItem<LibraryMenuCommand> item(BuildContext context) =>
      libraryContextMenuItem(
        value: this,
        icon: icon,
        label: label,
        enabled: run != null,
        foregroundColor: destructive
            ? Theme.of(context).colorScheme.error
            : null,
      );
}

Future<void> showLibraryActionPanel(
  BuildContext context, {
  required String title,
  required List<LibraryMenuCommand> commands,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<LibraryMenuCommand>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (dialogContext) => CNDialog(
      title: Text(title),
      maxWidth: 400,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final command in commands)
            ListTile(
              leading: Icon(command.icon),
              title: Text(command.label),
              minTileHeight: 44,
              visualDensity: VisualDensity.standard,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              enabled: command.run != null,
              textColor: command.destructive
                  ? Theme.of(dialogContext).colorScheme.error
                  : null,
              iconColor: command.destructive
                  ? Theme.of(dialogContext).colorScheme.error
                  : null,
              onTap: command.run == null
                  ? null
                  : () => Navigator.pop(dialogContext, command),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(tr('取消')),
        ),
      ],
    ),
  );
  final command = await navigator.push(route);
  await route.completed;
  if (context.mounted) command?.run?.call();
}
