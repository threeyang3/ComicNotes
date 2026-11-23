import 'package:comicnotes_design/comicnotes_design.dart' show CNPalette;
import 'package:flutter/material.dart';

import '../accounts/cloud_provider_mark.dart';
import 'settings_status.dart';

/// Shared account/status presentation, independent of preference persistence.
class SettingsStatusCard extends StatelessWidget {
  const SettingsStatusCard({
    super.key,
    required this.statuses,
    this.showNames = true,
  });
  final List<SettingsStatus> statuses;
  final bool showNames;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final status in statuses)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (status.providerId case final provider?)
                    CloudProviderMark(providerId: provider, size: 24),
                  if (status.label case final label?)
                    Text(label, style: Theme.of(context).textTheme.titleSmall),
                  if (showNames && status.accountNames.isNotEmpty)
                    Text(status.accountNames.join('\n')),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: _color(
                        context,
                        status.tone,
                      ).withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        status.text,
                        style: TextStyle(
                          color: _color(context, status.tone),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              for (final detail in status.details)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    detail,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
    ],
  );

  Color _color(BuildContext context, SettingsStatusTone tone) => switch (tone) {
    SettingsStatusTone.good => CNPalette.of(context).success,
    SettingsStatusTone.caution => Theme.of(context).colorScheme.error,
    SettingsStatusTone.busy => Theme.of(context).colorScheme.primary,
    SettingsStatusTone.neutral => Theme.of(
      context,
    ).colorScheme.onSurfaceVariant,
  };
}
