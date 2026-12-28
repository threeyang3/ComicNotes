part of 'online_catalog_screen.dart';

// Only presentation groups loose files. Reads always use the original Atom ID.
typedef _CloudSeries = ({
  CatalogEntry entry,
  List<CatalogEntry> volumes,
  bool partial,
});
typedef _CloudPosition = ({DocumentProgress progress, int pages});
final _volumeSuffix = RegExp(
  // l10n-ignore: Match volume ranges in source file names.
  r'^(.*\S)\s*第\s*\d+(?:\s*[-–—~～至]\s*\d+)?\s*[卷话話册冊集]',
);

List<_CloudSeries> _groupCloudBooks(OnlineCatalogController model) {
  final groups = <_CloudSeries>[];
  final loose = <String, List<CatalogEntry>>{};
  for (final entry in model.allEntries) {
    if (_isFolder(entry)) {
      final preview = model.previewOf(entry);
      groups.add((
        entry: entry,
        volumes:
            preview?.entries.where((e) => !_isFolder(e)).toList() ?? const [],
        partial: preview?.nextUri != null,
      ));
    } else {
      final name = cloudBookTitle(entry);
      final series = _volumeSuffix.firstMatch(name)?.group(1)?.trim();
      (loose[series ?? name] ??= []).add(entry);
    }
  }
  for (final group in loose.entries) {
    final first = group.value.first;
    groups.add((
      entry: CatalogEntry(
        id: first.id,
        identityIsStable: first.identityIsStable,
        title: group.key,
        sourceUri: first.sourceUri,
        authors: first.authors,
        summary: group.value.length == 1 ? first.summary : null,
      ),
      volumes: group.value,
      partial: model.nextUri != null,
    ));
  }
  if (model.filter.isEmpty) return groups;
  final query = model.filter.toLowerCase();
  return groups
      .where(
        (item) => [
          item.entry.title,
          ...item.entry.authors,
          for (final book in item.volumes) book.title,
        ].any((text) => text.toLowerCase().contains(query)),
      )
      .toList();
}

String _bookCount(int count, bool partial) =>
    trf('{count} 册', {'count': partial ? '$count+' : count});

CatalogEntry? _latestVolume(
  List<CatalogEntry> volumes,
  Map<String, _CloudPosition> positions,
) {
  CatalogEntry? latest;
  for (final book in volumes) {
    final when = positions[book.id]?.progress.updatedAt;
    if (when != null &&
        (latest == null ||
            when.isAfter(positions[latest.id]!.progress.updatedAt))) {
      latest = book;
    }
  }
  return latest;
}

extension _CloudShelf on _OnlineCatalogScreenState {
  Widget _officialShelf(CatalogConnection connection) {
    final series = _model.series;
    final groups = series == null
        ? _groupCloudBooks(_model)
        : const <_CloudSeries>[];
    final all = series == null
        ? groups.expand((g) => g.volumes).toList()
        : _model.allEntries.where((entry) => !_isFolder(entry)).toList();
    final positions = widget.service.store.readingByEntry(
      connection.id,
      all.map((e) => e.id),
      visibility: _model.visibility,
    );
    final narrow = MediaQuery.sizeOf(context).width < 480;
    final inset = narrow ? 16.0 : 32.0;
    final disabled = _opening || _model.loading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (disabled)
          LinearProgressIndicator(
            minHeight: 2,
            semanticsLabel: _opening ? tr('正在打开漫画') : tr('正在加载目录'),
          ),
        if (_model.error case final message?)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 12, inset, 0),
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: series == null
              ? Column(
                  children: [
                    _cloudTools(
                      inset,
                      trf('{count} 部作品', {'count': groups.length}),
                    ),
                    Expanded(
                      child: groups.isEmpty
                          ? _noCloudBooks()
                          : ShelfGrid(
                              key: PageStorageKey(('official', _model.filter)),
                              metadataMinHeight:
                                  MediaQuery.textScalerOf(context).scale(12) *
                                      2 +
                                  14,
                              coverWidth: narrow ? 138 : 172,
                              itemCount: groups.length,
                              itemBuilder: (_, i) {
                                final group = groups[i];
                                final entry = group.entry;
                                final last = _latestVolume(
                                  group.volumes,
                                  positions,
                                );
                                final info = positions[last?.id];
                                final artwork = _isFolder(entry)
                                    ? entry
                                    : group.volumes.first;
                                return CNPosterCard(
                                  key: ValueKey('catalog-entry-${entry.id}'),
                                  title: entry.title,
                                  subtitle: [
                                    if (group.volumes.isNotEmpty)
                                      _bookCount(
                                        group.volumes.length,
                                        group.partial,
                                      ),
                                    if (last != null)
                                      cloudVolumeName(entry.title, last)
                                    else if (entry.authors.isNotEmpty)
                                      entry.authors.join('、'),
                                  ].join(' · '),
                                  progress: info?.progress.fractionOf(
                                    info.pages,
                                  ),
                                  progressSemanticLabel: tr('阅读进度'),
                                  cover: _artwork(artwork, entry.title),
                                  onTap: disabled
                                      ? null
                                      : () {
                                          if (_isFolder(entry)) {
                                            unawaited(
                                              _showEntry(connection, entry),
                                            );
                                          } else {
                                            _search.clear();
                                            _model.openStandalone(
                                              entry,
                                              group.volumes,
                                            );
                                          }
                                        },
                                );
                              },
                            ),
                    ),
                  ],
                )
              : _seriesHome(connection, series, all, positions, inset, narrow),
        ),
        if (_model.nextUri != null)
          Center(
            child: TextButton(
              onPressed: disabled ? null : _model.loadMore,
              child: Text(tr('加载下一页')),
            ),
          ),
      ],
    );
  }

  Widget _seriesHome(
    CatalogConnection connection,
    CatalogEntry series,
    List<CatalogEntry> all,
    Map<String, _CloudPosition> positions,
    double inset,
    bool narrow,
  ) {
    final visible = _model.entries;
    final scale = MediaQuery.textScalerOf(context).scale(12);
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - 2 * inset;
        final gap = narrow ? 16.0 : 24.0;
        final columns = math.max(
          1,
          ((width + gap) / (narrow ? 145 : 180)).round(),
        );
        final cardWidth = (width - gap * (columns - 1)) / columns;
        return CustomScrollView(
          key: PageStorageKey(('official-volumes', series.id)),
          slivers: [
            SliverToBoxAdapter(
              child: _seriesHero(
                connection,
                series,
                all,
                positions,
                inset,
                narrow,
              ),
            ),
            SliverToBoxAdapter(child: _cloudTools(inset, tr('卷册目录'))),
            if (visible.isEmpty)
              SliverToBoxAdapter(child: _noCloudBooks())
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 18, inset, 32),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: gap,
                    mainAxisSpacing: 12,
                    mainAxisExtent:
                        cardWidth / CNLayout.posterAspectRatio +
                        scale * 4.8 +
                        34,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (_, i) => _volumeCard(
                    connection,
                    series,
                    visible[i],
                    positions[visible[i].id],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _noCloudBooks() {
    if (_model.loading || _model.error != null) return const SizedBox.shrink();
    return _CatalogEmpty(
      icon: CupertinoIcons.book,
      title: tr('暂无条目'),
      message: tr('返回上级目录或清除筛选。'),
    );
  }

  Widget _cloudTools(double inset, String title) => Padding(
    padding: EdgeInsets.fromLTRB(inset, 14, inset - 6, 0),
    child: Row(
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: TextField(
                controller: _search,
                enabled: !_opening && !_model.loading,
                onChanged: _model.search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: _insideSeries ? tr('查找卷册') : tr('搜索系列或作者'),
                  prefixIcon: const Icon(CupertinoIcons.search, size: 16),
                  suffixIcon: _model.filter.isEmpty
                      ? null
                      : IconButton(
                          tooltip: tr('清除筛选'),
                          icon: const Icon(
                            CupertinoIcons.xmark_circle_fill,
                            size: 16,
                          ),
                          onPressed: () {
                            _search.clear();
                            _model.search('');
                          },
                        ),
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: tr('刷新当前目录'),
          icon: const Icon(CupertinoIcons.arrow_clockwise, size: 18),
          onPressed: _opening || _model.loading
              ? null
              : () {
                  _search.clear();
                  _model.refresh();
                },
        ),
      ],
    ),
  );

  Widget _artwork(CatalogEntry entry, String title, {bool backdrop = false}) =>
      CatalogEntryCover(
        key: ValueKey((_model.coverGeneration, entry.id, backdrop)),
        model: _model,
        entry: entry,
        size: Size.infinite,
        cacheWidth: backdrop ? 96 : 420,
        placeholder: backdrop
            ? const SizedBox.shrink()
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: CNPalette.of(context).selected,
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
      );

  Widget _collectionButton(
    CatalogConnection connection,
    CatalogEntry series,
    List<CatalogEntry> volumes,
  ) {
    final members = widget.service.store.collectedEntries(
      connection.id,
      volumes.map((v) => v.id),
      visibility: _model.visibility,
      preferredSeries: cloudSeriesId(connection, series),
    );
    final complete = members.length == volumes.length && _model.nextUri == null;
    final open = complete && widget.onOpenCollection != null;
    final label = open
        ? tr('在书库中打开')
        : complete
        ? tr('已加入书库')
        : members.isEmpty
        ? tr('加入我的书库')
        : tr('补齐新册');
    return OutlinedButton.icon(
      key: const ValueKey('cloud-series-add'),
      onPressed: _opening || _model.loading || (complete && !open)
          ? null
          : () => open
                ? _openCollection(members.values.first)
                : _collectSeries(connection, series),
      icon: Icon(
        complete ? CupertinoIcons.book : CupertinoIcons.plus,
        size: 16,
      ),
      label: Text(label),
    );
  }

  Widget _seriesHero(
    CatalogConnection connection,
    CatalogEntry series,
    List<CatalogEntry> volumes,
    Map<String, _CloudPosition> positions,
    double inset,
    bool narrow,
  ) {
    final latest = _latestVolume(volumes, positions);
    final resume = positions[latest?.id];
    final start = latest ?? volumes.firstOrNull;
    final artwork = _isFolder(series) ? series : volumes.first;
    final palette = CNPalette.of(context);
    final theme = Theme.of(context).textTheme;
    final authors = series.authors.isNotEmpty
        ? series.authors
        : volumes.firstOrNull?.authors;
    final completed = positions.values
        .where((p) => p.progress.completed)
        .length;
    final summary = series.summary?.trim();
    return Stack(
      key: const ValueKey('cloud-series-home'),
      children: [
        Positioned.fill(
          child: ClipRect(
            child: Opacity(
              opacity: palette.dark ? .24 : .14,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: 36,
                  sigmaY: 36,
                  tileMode: TileMode.clamp,
                ),
                child: _artwork(artwork, series.title, backdrop: true),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: inset,
            vertical: narrow ? 18 : 30,
          ),
          child: Row(
            children: [
              SizedBox(
                width: narrow ? 96 : 166,
                child: AspectRatio(
                  aspectRatio: CNLayout.posterAspectRatio,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: CNRadius.card,
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x33000000),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: CNRadius.card,
                      child: _artwork(artwork, series.title),
                    ),
                  ),
                ),
              ),
              SizedBox(width: narrow ? 16 : 32),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      series.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: (narrow ? theme.titleLarge : theme.headlineMedium)
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        if (authors != null && authors.isNotEmpty)
                          authors.join('、'),
                        if (volumes.isNotEmpty)
                          _bookCount(volumes.length, _model.nextUri != null),
                        if (completed > 0)
                          trf('已读 {count} 册', {'count': completed}),
                      ].join(' · '),
                      style: theme.bodyMedium?.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                    if (summary != null && summary.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: Text(
                          summary,
                          maxLines: narrow ? 3 : 5,
                          overflow: TextOverflow.ellipsis,
                          style: theme.bodyMedium?.copyWith(height: 1.5),
                        ),
                      ),
                    ],
                    if (start != null) ...[
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('cloud-series-read'),
                            onPressed: _opening || _model.loading
                                ? null
                                : () => _readVolume(connection, start, resume),
                            icon: const Icon(
                              CupertinoIcons.play_fill,
                              size: 15,
                            ),
                            label: Text(
                              resume == null ? tr('开始阅读') : tr('继续阅读'),
                            ),
                          ),
                          _collectionButton(connection, series, volumes),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        [
                          cloudVolumeName(series.title, start),
                          if (resume != null)
                            trf('第 {page} 页', {
                              'page': resume.progress.pageIndex + 1,
                            }),
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _readVolume(
    CatalogConnection connection,
    CatalogEntry entry,
    _CloudPosition? position,
  ) {
    if (position != null) {
      return _openReading(
        () async => CatalogReadRequest(position.progress.documentId),
        reviewChanged: () => _showEntry(connection, entry),
      );
    }
    final quick = widget.service.choices(entry).singleOrNull;
    if (quick == null || !entry.identityIsStable || entry.detailUri != null) {
      return _showEntry(connection, entry);
    }
    return _readFromFeed(connection, entry, quick);
  }

  Widget _volumeCard(
    CatalogConnection connection,
    CatalogEntry series,
    CatalogEntry entry,
    _CloudPosition? position,
  ) {
    final folder = _isFolder(entry);
    final disabled = _opening || _model.loading;
    final progress = position?.progress;
    final title = folder ? entry.title : cloudVolumeName(series.title, entry);
    return CNPosterCard(
      key: ValueKey('catalog-entry-${entry.id}'),
      title: title,
      cover: _artwork(entry, title),
      subtitle: folder
          ? tr('查看系列')
          : progress == null
          ? tr('未读')
          : progress.completed
          ? tr('已读')
          : trf('第 {page} 页', {'page': progress.pageIndex + 1}),
      progress: progress?.fractionOf(position!.pages),
      progressSemanticLabel: tr('阅读进度'),
      trailing: folder
          ? null
          : IconButton(
              key: ValueKey('catalog-details-${entry.id}'),
              tooltip: tr('卷册详情'),
              icon: const Icon(CupertinoIcons.ellipsis_circle, size: 19),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              onPressed: disabled ? null : () => _showEntry(connection, entry),
            ),
      onTap: disabled
          ? null
          : () => folder
                ? _showEntry(connection, entry)
                : _readVolume(connection, entry, position),
    );
  }
}
