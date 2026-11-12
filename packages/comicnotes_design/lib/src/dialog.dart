import 'package:flutter/material.dart';

import 'tokens.dart';

/// Shared desktop sheet proportions. Long forms scroll above a persistent
/// action row; actions wrap automatically in narrow windows.
class CNDialog extends StatelessWidget {
  const CNDialog({
    super.key,
    required this.title,
    this.content,
    this.actions = const [],
    this.maxWidth = 560,
    this.scrollable = true,
    this.constraints,
    this.insetPadding = const EdgeInsets.symmetric(
      horizontal: 20,
      vertical: 24,
    ),
    this.titlePadding,
    this.contentPadding,
    this.actionsPadding,
  });
  final Widget title;
  final Widget? content;
  final List<Widget> actions;
  final double maxWidth;
  final bool scrollable;
  final BoxConstraints? constraints;
  final EdgeInsets insetPadding;
  final EdgeInsetsGeometry? titlePadding, contentPadding, actionsPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final apple =
        theme.platform == TargetPlatform.macOS ||
        theme.platform == TargetPlatform.iOS;
    if (!apple)
      return AlertDialog(
        constraints: constraints ?? BoxConstraints(maxWidth: maxWidth),
        insetPadding: insetPadding,
        scrollable: scrollable,
        titlePadding: titlePadding ?? const EdgeInsets.fromLTRB(24, 24, 24, 16),
        contentPadding:
            contentPadding ?? const EdgeInsets.fromLTRB(24, 0, 24, 8),
        actionsPadding:
            actionsPadding ?? const EdgeInsets.fromLTRB(20, 12, 20, 20),
        actionsOverflowButtonSpacing: 8,
        title: title,
        content: content,
        actions: actions,
      );
    final palette = CNPalette.of(context);
    return Dialog(
      constraints: constraints ?? BoxConstraints(maxWidth: maxWidth),
      insetPadding: insetPadding,
      backgroundColor: palette.skin != CNSkin.classic
          ? palette.surfaceElevated
          : palette.dark
          ? const Color(0xFF29292C)
          : const Color(0xFFF6F6F8),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outlineVariant, width: .5),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: titlePadding ?? const EdgeInsets.fromLTRB(20, 18, 20, 14),
            child: DefaultTextStyle.merge(
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              child: title,
            ),
          ),
          if (content != null)
            Flexible(
              fit: FlexFit.loose,
              child: Padding(
                padding:
                    contentPadding ?? const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: scrollable
                    ? SingleChildScrollView(child: content)
                    : content!,
              ),
            ),
          if (actions.isNotEmpty) ...[
            Divider(
              height: .5,
              thickness: .5,
              color: theme.colorScheme.outlineVariant,
            ),
            Padding(
              padding:
                  actionsPadding ??
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: actions,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
