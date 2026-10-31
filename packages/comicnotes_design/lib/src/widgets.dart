import 'package:flutter/material.dart';

import 'tokens.dart';

class CNSectionHeader extends StatelessWidget {
  const CNSectionHeader({super.key, required this.title, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      CNSpace.lg,
      CNSpace.lg,
      CNSpace.lg,
      CNSpace.md,
    ),
    child: Row(
      children: [
        Expanded(child: Text(title, style: CNTypography.title)),
        ?action,
      ],
    ),
  );
}

class CNEmptyState extends StatelessWidget {
  const CNEmptyState({super.key, required this.title, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: CNTypography.body),
        if (action != null) ...[const SizedBox(height: CNSpace.md), action!],
      ],
    ),
  );
}
