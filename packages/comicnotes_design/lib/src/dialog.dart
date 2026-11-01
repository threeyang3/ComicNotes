import 'package:flutter/material.dart';

/// Shared desktop sheet proportions. Long forms scroll above a persistent
/// action row; actions wrap automatically in narrow windows.
class CNDialog extends StatelessWidget {
  const CNDialog({
    super.key,
    required this.title,
    this.content,
    this.actions = const [],
    this.maxWidth = 560,
  });
  final Widget title;
  final Widget? content;
  final List<Widget> actions;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: BoxConstraints(maxWidth: maxWidth),
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    scrollable: true,
    titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
    contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
    actionsPadding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
    actionsOverflowButtonSpacing: 8,
    title: title,
    content: content,
    actions: actions,
  );
}
