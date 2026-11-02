import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

/// A compact pop-up row, using an AppKit menu when native controls are present.
class NotePopup<T> extends StatelessWidget {
  const NotePopup({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onSelected,
  });
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    List<PopupMenuEntry<T>> entries(BuildContext _) => [
      for (final option in options.entries)
        CNCheckedMenuItem<T>(
          value: option.key,
          checked: option.key == value,
          child: Text(option.value),
        ),
    ];
    final text = Text(
      options[value] ?? '',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        if (CNNativeGlass.available)
          Row(
            children: [
              Expanded(child: text),
              CNGlass(
                background: false,
                child: PopupMenuButton<T>(
                  tooltip: label,
                  icon: const Icon(CupertinoIcons.chevron_down, size: 12),
                  onSelected: onSelected,
                  itemBuilder: entries,
                ),
              ),
            ],
          )
        else
          PopupMenuButton<T>(
            tooltip: label,
            onSelected: onSelected,
            itemBuilder: entries,
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border.all(color: CNPalette.of(context).separator),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(child: text),
                  const Icon(CupertinoIcons.chevron_down, size: 11),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

InputDecoration noteFieldDecoration(
  BuildContext context, {
  String? hintText,
  Widget? prefixIcon,
  Widget? suffixIcon,
}) => InputDecoration(
  hintText: hintText,
  prefixIcon: prefixIcon,
  suffixIcon: suffixIcon,
  isDense: true,
  filled: true,
  fillColor: Theme.of(context).colorScheme.surface,
  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
  hintStyle: TextStyle(fontSize: 12, color: CNPalette.of(context).textTertiary),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: CNPalette.of(context).separator),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: CNPalette.of(context).separator),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: CNPalette.of(context).accent, width: 1.5),
  ),
);
