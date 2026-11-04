import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'volume_display_name.dart';

bool hasUnavailableLibraryFile(LibraryEntry entry) =>
    entry.isSyncedOnly ||
    (entry.originLocations.isNotEmpty &&
        entry.replica?.availability != DocumentAvailability.available);

Future<bool> showLibraryFileLocations(
  BuildContext context,
  LibraryEntry entry, {
  bool canSelectFile = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(volumeDisplayName(entry, includeSeries: true)),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.isSyncedOnly
                    ? '已从 iCloud 同步书库记录，此 Mac 暂不可读。'
                    : '此 Mac 上的漫画文件暂不可用。',
              ),
              if (entry.originLocations.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('原始位置', style: Theme.of(context).textTheme.titleSmall),
                for (final location in entry.originLocations)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: SelectableText(location),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('完成'),
          ),
          if (canSelectFile)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('选择原文件…'),
            ),
        ],
      ),
    ) ??
    false;
