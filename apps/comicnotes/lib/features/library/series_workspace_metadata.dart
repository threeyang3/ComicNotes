import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../discovery/metadata_identity.dart';
import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../covers/cover_image.dart';
import '../discovery/bangumi_collection_panel.dart';
import '../discovery/comic_discovery.dart';
import '../discovery/series_one_click_enrich_dialog.dart';
import '../discovery/series_metadata_panel.dart';
import '../discovery/wikipedia_publication_panel.dart';
import '../settings/app_preferences.dart';
import 'publication_status.dart';
import 'series_cover.dart';
import 'series_workspace_shell.dart';

Color _metadataSeparator(BuildContext context) {
  final palette = CNPalette.of(context);
  return MediaQuery.highContrastOf(context)
      ? palette.textSecondary
      : palette.separator;
}

/// The work's editable local identity and its separately labelled references.
/// Editors remain owned by the host. Opening this page reads saved metadata and
/// cached artwork only; it never opens a comic or starts a metadata request.
class SeriesWorkspaceMetadata extends StatefulWidget {
  const SeriesWorkspaceMetadata({
    super.key,
    required this.summary,
    required this.onEdit,
    this.covers,
    this.discovery,
    this.appPreferences,
    this.relatedLinks,
    this.onBrowseAuthor,
    this.onManageCover,
    this.onManageBackground,
    this.sourceActions,
    this.headingTrailing,
    this.coverRefresh = 0,
  });

  final SeriesSummary summary;
  final VoidCallback onEdit;
  final CoverCache? covers;
  final ComicDiscovery? discovery;
  final AppPreferencesStore? appPreferences;
  final Widget? relatedLinks;
  final ValueChanged<String>? onBrowseAuthor;
  final VoidCallback? onManageCover;
  final VoidCallback? onManageBackground;
  final Widget? sourceActions;
  final Widget? headingTrailing;
  final int coverRefresh;

  @override
  State<SeriesWorkspaceMetadata> createState() =>
      _SeriesWorkspaceMetadataState();
}

class _SeriesWorkspaceMetadataState extends State<SeriesWorkspaceMetadata> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final series = widget.summary.series;
    final palette = CNPalette.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = constraints.maxWidth >= 900 * scale.clamp(1.0, 1.5);
        final fields = [
          _MetadataField(label: tr('名称'), value: series.title),
          _MetadataField(label: tr('原名'), value: series.originalTitle),
          _MetadataField(
            label: tr('作者'),
            value: series.author,
            trailingAction:
                widget.onBrowseAuthor == null ||
                    (series.author?.trim().isEmpty ?? true)
                ? null
                : TextButton(
                    key: const ValueKey('series-metadata-browse-author'),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.accent,
                      minimumSize: const Size(0, 26),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: palette.accent.withValues(alpha: .08),
                      shape: const StadiumBorder(),
                      textStyle: CNTheme.withSystemFont(
                        const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    onPressed: () =>
                        widget.onBrowseAuthor!(series.author!.trim()),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 3,
                      children: [
                        Text(tr('查看作者作品')),
                        const Icon(CupertinoIcons.chevron_right, size: 11),
                      ],
                    ),
                  ),
          ),
          if (widget.summary.hasPublicationStatus)
            _MetadataField(
              label: tr('连载状态'),
              value: series.publicationStatus == PublicationStatus.unknown
                  ? null
                  : series.publicationStatus.label,
              badge: series.publicationStatus == PublicationStatus.unknown
                  ? null
                  : PublicationStatusBadge(status: series.publicationStatus),
            ),
          _MetadataField(
            label: tr('简介'),
            value: series.description,
            paragraph: true,
          ),
        ];
        final local = _MetadataGroup(
          key: const ValueKey('series-metadata-local'),
          title: tr('本机资料'),
          icon: CupertinoIcons.doc_text,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, field) in fields.indexed) ...[
                if (index != 0)
                  Divider(
                    height: 1,
                    thickness: .5,
                    color: _metadataSeparator(context).withValues(alpha: .65),
                  ),
                field,
              ],
            ],
          ),
        );
        final cover = _MetadataCoverPreview(
          key: ValueKey((series.id, widget.coverRefresh)),
          summary: widget.summary,
          covers: widget.covers,
        );
        final coverActions = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (widget.onManageCover != null)
              OutlinedButton.icon(
                key: const ValueKey('series-metadata-manage-cover'),
                onPressed: widget.onManageCover,
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  foregroundColor: palette.textPrimary,
                  side: BorderSide(color: palette.separator, width: .7),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                ),
                icon: Icon(
                  CupertinoIcons.photo,
                  size: 16,
                  color: palette.accent,
                ),
                label: Text(tr('管理封面')),
              ),
            if (widget.onManageBackground != null)
              OutlinedButton.icon(
                key: const ValueKey('series-metadata-manage-background'),
                onPressed: widget.onManageBackground,
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  foregroundColor: palette.textPrimary,
                  side: BorderSide(color: palette.separator, width: .7),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                ),
                icon: Icon(
                  CupertinoIcons.photo_on_rectangle,
                  size: 16,
                  color: palette.accent,
                ),
                label: Text(tr('设置作品背景')),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                tr('作品背景用于阅读首页，支持横图。'),
                style: CNTypography.caption.copyWith(
                  color: palette.textTertiary,
                  height: 1.45,
                ),
              ),
            ),
          ],
        );
        final references = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _MetadataGroup(
              key: const ValueKey('series-metadata-artwork'),
              title: tr('封面与背景'),
              icon: CupertinoIcons.photo_on_rectangle,
              padded: true,
              child: LayoutBuilder(
                builder: (context, bounds) => bounds.maxWidth >= 320 * scale
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: CNSpace.lg,
                        children: [
                          cover,
                          Expanded(child: coverActions),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: CNSpace.md,
                        children: [cover, coverActions],
                      ),
              ),
            ),
            if (widget.discovery != null ||
                widget.relatedLinks != null ||
                widget.sourceActions != null) ...[
              const SizedBox(height: 20),
              _MetadataGroup(
                key: const ValueKey('series-metadata-references'),
                title: tr('来源资料'),
                icon: CupertinoIcons.globe,
                padded: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.discovery case final model?) ...[
                      ListenableBuilder(
                        listenable: model,
                        builder: (context, _) {
                          final data = model.store.metadata(series.id.value);
                          final japanese = data == null
                              ? AppLocale.isJapanese
                              : metadataProvider(data) == 'ja_wikipedia';
                          return Text(
                            japanese ? tr('日文维基百科') : tr('Bangumi · 评分与标签'),
                            style: CNTypography.label.copyWith(
                              color: palette.textSecondary,
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      SeriesMetadataPanel(
                        model: model,
                        seriesId: series.id.value,
                        title: series.title,
                        appPreferences: widget.appPreferences,
                        relatedLinks: widget.relatedLinks,
                      ),
                      const SizedBox(height: 6),
                      _SavedSourceTags(
                        key: ValueKey((model, series.id)),
                        model: model,
                        seriesId: series.id.value,
                        appPreferences: widget.appPreferences,
                      ),
                      if (widget.summary.hasPublicationStatus) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Divider(
                            height: 1,
                            thickness: .5,
                            color: _metadataSeparator(
                              context,
                            ).withValues(alpha: .65),
                          ),
                        ),
                        SeriesPublicationReferenceDetails(
                          model: model,
                          seriesId: series.id.value,
                        ),
                      ],
                      if (widget.summary.hasPublicationStatus ||
                          widget.sourceActions != null) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (widget.summary.hasPublicationStatus)
                              OutlinedButton.icon(
                                key: const ValueKey(
                                  'series-metadata-publication',
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: palette.textPrimary,
                                  side: BorderSide(
                                    color: palette.separator,
                                    width: .7,
                                  ),
                                  minimumSize: const Size(0, 30),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                ),
                                onPressed: () =>
                                    showSeriesPublicationReferenceDialog(
                                      context,
                                      model: model,
                                      seriesId: series.id.value,
                                    ),
                                icon: Icon(
                                  CupertinoIcons.book,
                                  size: 14,
                                  color: palette.accent,
                                ),
                                label: Text(tr('出版参考')),
                              ),
                            ?widget.sourceActions,
                          ],
                        ),
                      ],
                    ] else ...[
                      ?widget.relatedLinks,
                      if (widget.sourceActions case final actions?) ...[
                        const SizedBox(height: 8),
                        Align(alignment: Alignment.centerLeft, child: actions),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: RawScrollbar(
            controller: _scroll,
            thumbColor: palette.textTertiary.withValues(alpha: .55),
            radius: const Radius.circular(4),
            child: SingleChildScrollView(
              key: PageStorageKey(
                'series-workspace-metadata-${series.id.value}',
              ),
              controller: _scroll,
              primary: false,
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: SeriesWorkspaceLayout.maxContentWidth,
                  ),
                  child: Padding(
                    padding: SeriesWorkspaceLayout.pagePadding(
                      constraints.maxWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SeriesWorkspaceHeading(
                          title: tr('作品资料'),
                          trailing: widget.headingTrailing,
                          action: OutlinedButton.icon(
                            key: const ValueKey('series-metadata-edit'),
                            onPressed: widget.onEdit,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: palette.accent,
                              side: BorderSide(
                                color: palette.accent.withValues(alpha: .38),
                                width: .8,
                              ),
                              backgroundColor: palette.accent.withValues(
                                alpha: .06,
                              ),
                              shape: const StadiumBorder(),
                              minimumSize: Size(
                                0,
                                CNTheme.usesTouchLayout(context) ? 40 : 30,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                            ),
                            icon: const Icon(CupertinoIcons.pencil, size: 14),
                            label: Text(tr('编辑资料')),
                          ),
                        ),
                        if (widget.discovery case final model?) ...[
                          const SizedBox(height: CNSpace.sm),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: SeriesOneClickEnrichButton(
                              model: model,
                              series: series,
                            ),
                          ),
                        ],
                        const SizedBox(height: CNSpace.lg),
                        if (twoColumns)
                          Row(
                            key: const ValueKey('series-metadata-two-columns'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: local),
                              const SizedBox(width: CNSpace.xl),
                              Expanded(flex: 2, child: references),
                            ],
                          )
                        else ...[
                          local,
                          const SizedBox(height: CNSpace.lg),
                          references,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MetadataGroup extends StatelessWidget {
  const _MetadataGroup({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.padded = false,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CNSpace.xs,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Row(
            spacing: 6,
            children: [
              Icon(icon, size: 14, color: palette.textSecondary),
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: CNTypography.label.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        CNSurfaceCard(
          padding: padded
              ? const EdgeInsets.all(CNSpace.md)
              : const EdgeInsets.symmetric(horizontal: CNSpace.md),
          child: child,
        ),
      ],
    );
  }
}

class _MetadataField extends StatelessWidget {
  const _MetadataField({
    required this.label,
    required this.value,
    this.trailingAction,
    this.badge,
    this.paragraph = false,
  });

  final String label;
  final String? value;
  final Widget? trailingAction;
  final Widget? badge;
  final bool paragraph;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final text = value?.trim() ?? '';
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final heading = Text(
      label,
      style: CNTypography.label.copyWith(color: palette.textSecondary),
    );
    final valueWidget = badge != null
        ? Align(
            alignment: AlignmentDirectional.centerStart,
            key: ValueKey('series-metadata-field-$label'),
            child: badge,
          )
        : SelectableText(
            text.isEmpty ? tr('未填写') : text,
            key: ValueKey('series-metadata-field-$label'),
            style: CNTypography.body.copyWith(
              color: text.isEmpty ? palette.textTertiary : palette.textPrimary,
              height: paragraph ? 1.65 : 1.45,
            ),
          );
    final body = trailingAction == null
        ? valueWidget
        : Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [valueWidget, trailingAction!],
          );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: paragraph ? 14 : 12),
      child: LayoutBuilder(
        builder: (context, bounds) =>
            !paragraph && bounds.maxWidth >= 280 * scale
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: CNSpace.sm,
                children: [
                  SizedBox(width: 72 * scale, child: heading),
                  Expanded(child: body),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [heading, body],
              ),
      ),
    );
  }
}

class _MetadataCoverPreview extends StatelessWidget {
  const _MetadataCoverPreview({super.key, required this.summary, this.covers});

  final SeriesSummary summary;
  final CoverCache? covers;

  LibraryEntry? _coverEntry() {
    final selected = seriesCoverDocumentId(summary.series.coverUri);
    if (selected != null) {
      for (final entry in summary.documents) {
        if (entry.document.id.value == selected) return entry;
      }
    }
    // Preserve the existing first-volume choice without sorting/copying the
    // entire list, and allow a metadata-only work with no publication at all.
    LibraryEntry? first;
    for (final entry
        in summary.publications.isEmpty
            ? summary.documents
            : summary.publications) {
      if (first == null || _compare(entry, first) < 0) first = entry;
    }
    return first;
  }

  int _compare(LibraryEntry a, LibraryEntry b) {
    final order = a.publication.sortOrder.compareTo(b.publication.sortOrder);
    if (order != 0) return order;
    final number = (a.publication.number ?? 1 << 30).compareTo(
      b.publication.number ?? 1 << 30,
    );
    if (number != 0) return number;
    final created = a.document.createdAt.compareTo(b.document.createdAt);
    return created != 0
        ? created
        : a.document.id.value.compareTo(b.document.id.value);
  }

  @override
  Widget build(BuildContext context) {
    final series = summary.series;
    final entry = _coverEntry();
    final placeholder = CNPosterPlaceholder(
      title: series.title,
      seed: series.id.value,
      showTitle: false,
    );
    Widget artwork = placeholder;
    if (entry != null) {
      artwork = ComicCover(
        document: entry.document,
        title: series.title,
        seriesCover: series.coverUri?.scheme == 'file'
            ? series.coverUri
            : entry.publication.coverUri,
        applyFolderCover: series.coverUri == null,
        cache: covers,
        cachedOnly: true,
      );
    } else if (series.coverUri case final uri? when uri.scheme == 'file') {
      try {
        final ratio = MediaQuery.devicePixelRatioOf(context);
        artwork = Image(
          image: coverImageProvider(
            File.fromUri(uri),
            width: (132 * ratio).ceil(),
            height: (198 * ratio).ceil(),
          ),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => placeholder,
        );
      } on ArgumentError {
        // A stale asset can still be replaced through the host's cover editor.
      } on UnsupportedError {
        // Keep the metadata-only work usable on a different file platform.
      }
    }
    return Semantics(
      label: tr('作品封面'),
      image: true,
      child: SizedBox(
        width: 132,
        height: 198,
        child: CNDetailArtwork(child: artwork),
      ),
    );
  }
}

/// The existing account panel fetches an uncached collection when mounted.
/// Preserve saved community tags without that request until the user asks for
/// personal data. A cached collection can use the existing panel immediately.
class _SavedSourceTags extends StatefulWidget {
  const _SavedSourceTags({
    super.key,
    required this.model,
    required this.seriesId,
    this.appPreferences,
  });

  final ComicDiscovery model;
  final String seriesId;
  final AppPreferencesStore? appPreferences;

  @override
  State<_SavedSourceTags> createState() => _SavedSourceTagsState();
}

class _SavedSourceTagsState extends State<_SavedSourceTags> {
  int? _requestedSubject;
  Object? _requestedAccount, _requestedProfile;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.model, widget.model.bangumiAccount]),
    builder: (context, _) {
      final data = widget.model.store.metadata(widget.seriesId);
      if (data == null) return const SizedBox.shrink();
      final subject = bangumiSubjectId(data);
      final account = widget.model.bangumiAccount;
      final requiresRequest =
          account != null &&
          account.profile != null &&
          subject != null &&
          account.cachedCollection(subject) == null;
      final requested =
          subject == _requestedSubject &&
          identical(account, _requestedAccount) &&
          identical(account?.profile, _requestedProfile);
      if (!requiresRequest || requested) {
        return SeriesMetadataTagsPanel(
          model: widget.model,
          seriesId: widget.seriesId,
          appPreferences: widget.appPreferences,
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BangumiCollectionPanel(
            account: null,
            subjectId: subject,
            communityTags: data['tags'] is List
                ? (data['tags'] as List).whereType<String>().toList(
                    growable: false,
                  )
                : const [],
            appPreferences: widget.appPreferences,
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('series-metadata-load-personal-tags'),
            onPressed: () => setState(() {
              _requestedSubject = subject;
              _requestedAccount = account;
              _requestedProfile = account.profile;
            }),
            child: Text(tr('加载我的 Bangumi 标签与阅读状态')),
          ),
        ],
      );
    },
  );
}
