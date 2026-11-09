import 'package:comicnotes_design/comicnotes_design.dart';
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
