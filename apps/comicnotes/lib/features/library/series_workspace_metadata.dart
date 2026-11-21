import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../covers/cover_image.dart';
import '../discovery/bangumi_collection_panel.dart';
import '../discovery/comic_discovery.dart';
import '../discovery/series_metadata_panel.dart';
import '../discovery/wikipedia_publication_panel.dart';
import '../settings/app_preferences.dart';
import 'publication_status.dart';
import 'series_cover.dart';
import 'series_workspace_shell.dart';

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
        final local = _MetadataCard(
          key: const ValueKey('series-metadata-local'),
          title: '本机资料',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MetadataField(label: '名称', value: series.title),
              _MetadataField(label: '原名', value: series.originalTitle),
              _MetadataField(
                label: '作者',
                value: series.author,
                action:
                    widget.onBrowseAuthor == null ||
                        (series.author?.trim().isEmpty ?? true)
                    ? null
                    : TextButton(
                        key: const ValueKey('series-metadata-browse-author'),
                        onPressed: () =>
                            widget.onBrowseAuthor!(series.author!.trim()),
                        child: const Text('查看作者作品'),
                      ),
              ),
              if (widget.summary.hasPublicationStatus)
                _MetadataField(
                  label: '连载状态',
                  value: series.publicationStatus == PublicationStatus.unknown
                      ? null
                      : series.publicationStatus.label,
                ),
              _MetadataField(
                label: '简介',
                value: series.description,
                last: true,
              ),
            ],
          ),
        );
        final references = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _MetadataCard(
              key: const ValueKey('series-metadata-artwork'),
              title: '封面与背景',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MetadataCoverPreview(
                    key: ValueKey((series.id, widget.coverRefresh)),
                    summary: widget.summary,
                    covers: widget.covers,
                  ),
                  const SizedBox(height: 14),
                  if (widget.onManageCover != null)
                    TextButton.icon(
                      key: const ValueKey('series-metadata-manage-cover'),
                      onPressed: widget.onManageCover,
                      icon: const Icon(CupertinoIcons.photo, size: 17),
                      label: const Text('管理封面'),
                    ),
                  if (widget.onManageBackground != null)
                    TextButton.icon(
                      key: const ValueKey('series-metadata-manage-background'),
                      onPressed: widget.onManageBackground,
                      icon: const Icon(
                        CupertinoIcons.photo_on_rectangle,
                        size: 17,
                      ),
                      label: const Text('设置作品背景'),
                    ),
                  Text(
                    '作品背景用于阅读首页，支持横图。',
                    style: CNTypography.bodySecondary.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (widget.discovery != null ||
                widget.relatedLinks != null ||
                widget.sourceActions != null) ...[
              const SizedBox(height: 20),
              _MetadataCard(
                key: const ValueKey('series-metadata-references'),
                title: '来源资料',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.discovery case final model?) ...[
                      Text(
                        'Bangumi · 评分与标签',
                        style: CNTypography.bodySecondary.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SeriesMetadataPanel(
                        model: model,
                        seriesId: series.id.value,
                        title: series.title,
                        appPreferences: widget.appPreferences,
                        relatedLinks: widget.relatedLinks,
                      ),
                      _SavedSourceTags(
                        key: ValueKey((model, series.id)),
                        model: model,
                        seriesId: series.id.value,
                        appPreferences: widget.appPreferences,
                      ),
                      if (widget.summary.hasPublicationStatus) ...[
                        const SizedBox(height: 12),
                        SeriesPublicationReferenceDetails(
                          model: model,
                          seriesId: series.id.value,
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const ValueKey('series-metadata-publication'),
                            onPressed: () =>
                                showSeriesPublicationReferenceDialog(
                                  context,
                                  model: model,
                                  seriesId: series.id.value,
                                ),
                            icon: const Icon(CupertinoIcons.book, size: 17),
                            label: const Text('出版参考'),
                          ),
                        ),
                      ],
                    ] else
                      ?widget.relatedLinks,
                    if (widget.sourceActions case final actions?) ...[
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerLeft, child: actions),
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
                          title: '作品资料',
                          trailing: widget.headingTrailing,
                          action: FilledButton.tonalIcon(
                            key: const ValueKey('series-metadata-edit'),
                            onPressed: widget.onEdit,
                            icon: const Icon(CupertinoIcons.pencil, size: 16),
                            label: const Text('编辑资料'),
                          ),
                        ),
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

class _MetadataCard extends StatelessWidget {
  const _MetadataCard({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        border: Border.all(color: palette.separator),
        borderRadius: CNRadius.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: CNTypography.headline.copyWith(color: palette.textPrimary),
          ),
          const SizedBox(height: 18),
          child,
        ],
      ),
    );
  }
}

class _MetadataField extends StatelessWidget {
  const _MetadataField({
    required this.label,
    required this.value,
    this.action,
    this.last = false,
  });

  final String label;
  final String? value;
  final Widget? action;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final text = value?.trim() ?? '';
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: CNTypography.label.copyWith(color: palette.textSecondary),
          ),
          const SizedBox(height: 6),
          SelectableText(
            text.isEmpty ? '未填写' : text,
            key: ValueKey('series-metadata-field-$label'),
            style: CNTypography.body.copyWith(
              color: text.isEmpty ? palette.textTertiary : palette.textPrimary,
              height: 1.6,
            ),
          ),
          ?action,
        ],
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
      label: '作品封面',
      image: true,
      child: SizedBox(
        width: 132,
        height: 198,
        child: ClipRRect(borderRadius: CNRadius.card, child: artwork),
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
      final subject = data['id'];
      final account = widget.model.bangumiAccount;
      final requiresRequest =
          account != null &&
          account.profile != null &&
          subject is int &&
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
            child: const Text('加载我的 Bangumi 标签与阅读状态'),
          ),
        ],
      );
    },
  );
}
