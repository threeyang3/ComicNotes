import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'document_edition_editor.dart';
import 'library_resource_link.dart';
import 'volume_display_name.dart';

const copyResourceUri = 'copyResourceUri';
const copyResourceMarkdown = 'copyResourceMarkdown';

List<PopupMenuItem<T>> resourceLinkMenuItems<T>({
  required T uriAction,
  required T markdownAction,
  required String uriLabel,
}) => [
  PopupMenuItem(height: 32, value: uriAction, child: Text(uriLabel)),
  PopupMenuItem(
    height: 32,
    value: markdownAction,
    child: const Text('复制 Markdown 链接'),
  ),
];

Future<void> copySeriesResourceLink(
  BuildContext context,
  Series series, {
  required bool markdown,
}) => copyLibraryResourceLink(
  context,
  SeriesResourceLink(series.id),
  markdownLabel: markdown ? '${series.title} · 作品详情' : null,
);

Future<void> copyDocumentResourceLink(
  BuildContext context,
  LibraryEntry entry, {
  required bool markdown,
}) => copyLibraryResourceLink(
  context,
  DocumentResourceLink(entry.document.id),
  markdownLabel: markdown
      ? [
          volumeDisplayName(entry, includeSeries: true),
          ?fileEdition(entry),
          '从首页查阅',
        ].join(' · ')
      : null,
);
