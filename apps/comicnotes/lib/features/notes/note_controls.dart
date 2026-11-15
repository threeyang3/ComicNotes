import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

/// Compact popup using the same route, input and focus ownership as other menus.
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
    const radius = BorderRadius.all(Radius.circular(6));
    final field = Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(color: CNPalette.of(context).separator, width: .5),
        borderRadius: radius,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              options[value] ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          const Icon(CupertinoIcons.chevron_down, size: 11),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        CNPopupMenuButton<T>(
          tooltip: label,
          borderRadius: radius,
          enabled: options.isNotEmpty,
          initialValue: value,
          onSelected: onSelected,
          itemBuilder: (_) => [
            for (final option in options.entries)
              CNCheckedMenuItem<T>(
                value: option.key,
                checked: option.key == value,
                child: Text(option.value),
              ),
          ],
          child: field,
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

ButtonStyle notePrimaryButtonStyle() => FilledButton.styleFrom(
  minimumSize: const Size(68, 30),
  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
);

ButtonStyle noteSecondaryButtonStyle() => TextButton.styleFrom(
  minimumSize: const Size(60, 30),
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
);

/// Rich-content sheets share the same hierarchy as the AppKit forms: a clear
/// heading, scrollable content, and a persistent trailing action row.
class NoteSheet extends StatelessWidget {
  const NoteSheet({
    super.key,
    required this.title,
    required this.content,
    this.subtitle,
    this.actions = const [],
    this.width = 460,
    this.height,
  });
  final String title;
  final String? subtitle;
  final Widget content;
  final List<Widget> actions;
  final double width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return FilledButtonTheme(
      data: FilledButtonThemeData(style: notePrimaryButtonStyle()),
      child: TextButtonTheme(
        data: TextButtonThemeData(style: noteSecondaryButtonStyle()),
        child: CNDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 28,
          ),
          constraints: BoxConstraints(
            maxWidth: width,
            maxHeight:
                height ??
                (MediaQuery.sizeOf(context).height - 56).clamp(180, 780),
          ),
          scrollable: false,
          titlePadding: EdgeInsets.zero,
          contentPadding: EdgeInsets.zero,
          actionsPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 14,
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
          ),
          content: SizedBox(width: width, height: height, child: content),
          actions: actions,
        ),
      ),
    );
  }
}
