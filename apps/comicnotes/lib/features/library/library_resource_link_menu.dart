import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart' show CupertinoIcons;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'edition_tags.dart' show editionIdentityLabel;
import 'library_context_menu.dart';
import 'library_resource_link.dart';
import 'volume_display_name.dart';

List<LibraryMenuCommand> resourceLinkCommands({
  required String uriLabel,
  required ValueChanged<bool> copy,
}) => [
  LibraryMenuCommand(uriLabel, CupertinoIcons.link, () => copy(false)),
  LibraryMenuCommand(
    tr('复制 Markdown 链接'),
    CupertinoIcons.doc_text,
    () => copy(true),
  ),
];

List<LibraryMenuCommand> seriesResourceLinkCommands(
  BuildContext context,
  Series series,
) => resourceLinkCommands(
  uriLabel: tr('复制作品链接'),
  copy: (markdown) =>
      copySeriesResourceLink(context, series, markdown: markdown),
);

List<PopupMenuEntry<LibraryMenuCommand>> seriesOverviewMenuItems(
  BuildContext context, {
  required Series series,
  required bool resume,
  required bool wantToRead,
  required VoidCallback? onRead,
  required VoidCallback onDetails,
  required VoidCallback onToggleWantToRead,
}) => [
  LibraryMenuCommand(
    resume ? tr('继续阅读') : tr('打开阅读'),
    CupertinoIcons.book,
    onRead,
  ).item(context),
  LibraryMenuCommand(
    tr('查看作品详情'),
    CupertinoIcons.info_circle,
    onDetails,
  ).item(context),
  LibraryMenuCommand(
    wantToRead ? tr('移出欲读清单') : tr('加入欲读清单'),
    wantToRead ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
    onToggleWantToRead,
  ).item(context),
  const PopupMenuDivider(),
  for (final command in seriesResourceLinkCommands(context, series))
    command.item(context),
];

Future<void> copySeriesResourceLink(
  BuildContext context,
  Series series, {
  required bool markdown,
}) => copyLibraryResourceLink(
  context,
  SeriesResourceLink(series.id),
  markdownLabel: markdown
      ? trf('{title} · 作品详情', {'title': series.title})
      : null,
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
          ?editionIdentityLabel(entry),
          tr('从首页查阅'),
        ].join(' · ')
      : null,
);
