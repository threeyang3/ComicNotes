import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'baozi_publisher_covers.dart';
import 'official_comic_site.dart';
import 'web_comic_store.dart';
import 'web_comic_ui.dart';
import 'web_cover_image.dart';
import 'web_offline_library.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'web_offline_choices.dart';

class WebFavoriteButton extends StatefulWidget {
  const WebFavoriteButton({super.key, required this.store, required this.work});
  final WebFavoritesStore store;
  final WebFavorite work;

  @override
  State<WebFavoriteButton> createState() => _WebFavoriteButtonState();
}

class _WebFavoriteButtonState extends State<WebFavoriteButton> {
  late bool _saved = widget.store.contains(widget.work);

  @override
  void didUpdateWidget(WebFavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store ||
        oldWidget.work.source != widget.work.source ||
        oldWidget.work.comic != widget.work.comic) {
      _saved = widget.store.contains(widget.work);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    icon: Icon(
      _saved ? CupertinoIcons.star_fill : CupertinoIcons.star,
      size: 16,
    ),
    label: Text(_saved ? tr('已收藏') : tr('收藏')),
    onPressed: () {
      if (_saved) {
        widget.store.remove(widget.work);
      } else {
        widget.store.save(widget.work);
      }
      setState(() => _saved = !_saved);
    },
  );
}

class WebFavoritesScreen extends StatefulWidget {
  const WebFavoritesScreen({
    super.key,
    required this.store,
    required this.sourceNames,
    this.offline,
    required this.open,
    required this.resume,
  });
  final WebComicStore store;
  final WebOfflineLibrary? offline;
  final Map<String, String> sourceNames;
  final Future<void> Function(BuildContext, WebFavorite) open;
  final Future<void> Function(BuildContext, WebHistoryEntry) resume;

  @override
  State<WebFavoritesScreen> createState() => _WebFavoritesScreenState();
}

class _WebFavoritesScreenState extends State<WebFavoritesScreen> {
  static const _batch = 48;
  int _limit = _batch;
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _filter() {
    if (_search.text.trim() == _query) return;
    _query = _search.text.trim();
    _limit = _batch;
    _refresh();
  }

  late var _rows = widget.store.favorites.entries(
    limit: _limit + 1,
    query: _query,
  );

  int _loadId = 0;
  late var _volumes = _loadVolumes();
  Future<Map<WebWorkKey, List<WebOfflineVolume>>> _loadVolumes() async {
    final library = widget.offline, id = ++_loadId;
    if (library == null) return {};
    final works = [for (final row in _rows.take(_limit)) row.work];
    final volumes = await library.volumes(works);
    if (!mounted || id != _loadId) return volumes;
    var changed = false;
    for (final work in works) {
      final files = volumes[(work.source, work.comic)];
      if (files != null && library.restoreOnlinePosition(work, files)) {
        changed = true;
      }
    }
    if (changed) {
      setState(
        () => _rows = widget.store.favorites.entries(
          limit: _limit + 1,
          query: _query,
        ),
      );
    }
    return volumes;
  }

  void _refresh() => setState(() {
    _rows = widget.store.favorites.entries(limit: _limit + 1, query: _query);
    _volumes = _loadVolumes();
  });

  bool _opening = false;
  Future<void> _readOffline(
    WebFavorite work,
    List<WebOfflineVolume> volumes,
  ) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await chooseOfflineWebChapter(context, widget.offline!, work, volumes);
    } on Exception catch (e) {
      if (mounted) {
        cnShowNotice(
          context,
          CNNotice(
            title: tr('无法打开本地章节'),
            detail: e is FormatException ? e.message : tr('请在书库中检查文件，或重新下载。'),
          ),
        );
      }
    } finally {
      _opening = false;
      if (mounted) _refresh();
    }
  }

  Future<void> _visit(Future<void> action) async {
    await action;
    if (mounted) _refresh();
  }

  Widget _cover(WebFavorite work) {
    const placeholder = Center(child: Icon(CupertinoIcons.book, size: 20));
    final cover = work.cover;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final pixels = cover == null
        ? (40 * ratio).ceil()
        : webCoverDecodeWidth(cover, 40, ratio);
    Widget fallback() {
      if (work.source == OfficialComicSite.baozi.sourceKey &&
          work.workUrl != null) {
        final cached = widget.store.baoziCovers.cached(
          BaoziPublisherCovers.workKey(work.workUrl!, cover, work.title),
        );
        if (cached != null) {
          return publisherCoverImage(cached, pixels, placeholder);
        }
      }
      return placeholder;
    }

    return ClipRRect(
      borderRadius: CNRadius.control,
      child: SizedBox(
        width: 40,
        height: 52,
        child: ColoredBox(
          color: CNPalette.of(context).surfaceElevated,
          child: cover == null
              ? fallback()
              : Image.network(
                  cover.toString(),
                  cacheWidth: pixels,
                  fit: BoxFit.cover,
                  headers: work.workUrl == null
                      ? null
                      : {'Referer': work.workUrl.toString()},
                  frameBuilder: (_, image, frame, _) =>
                      frame == null ? fallback() : image,
                  errorBuilder: (_, _, _) => fallback(),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CNPalette.of(context).canvas,
    appBar: webComicBar(context, tr('在线收藏')),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: CNSpace.md,
              vertical: CNSpace.xs,
            ),
            child: WebComicSearchField(
              controller: _search,
              submit: _filter,
              reset: _filter,
              hint: tr('搜索作品或书源'),
            ),
          ),
          Expanded(
            child: _rows.isEmpty
                ? _query.isNotEmpty
                      ? CNEmptyState(title: tr('没有找到相关作品'))
                      : CNEmptyState(
                          title: tr('还没有在线收藏'),
                          description: tr('在作品目录点「收藏」，就能在这里找到它。'),
                        )
                : FutureBuilder<Map<WebWorkKey, List<WebOfflineVolume>>>(
                    future: _volumes,
                    builder: (context, snapshot) => ListView.separated(
                      key: ValueKey(_query),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.symmetric(
                        horizontal: CNSpace.md,
                        vertical: CNSpace.xs,
                      ),
                      itemCount: _rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, index) {
                        if (index == _limit) {
                          return TextButton(
                            onPressed: () {
                              _limit += _batch;
                              _refresh();
                            },
                            child: Text(tr('更多收藏')),
                          );
                        }
                        final entry = _rows[index],
                            work = entry.work,
                            progress = entry.progress;
                        final name = widget.sourceNames[work.source];
                        final onlineReady =
                            !_opening &&
                            snapshot.connectionState == ConnectionState.done;
                        final volumes =
                            snapshot.data?[(work.source, work.comic)] ??
                            const <WebOfflineVolume>[];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CNMediaRow(
                              title: work.title,
                              leading: _cover(work),
                              subtitle: [
                                name ?? work.sourceName,
                                if (progress != null) ...[
                                  if (progress.chapter.isNotEmpty)
                                    progress.chapter,
                                  trf('第 {page} 页', {
                                    'page': progress.page + 1,
                                  }),
                                ],
                                if (name == null) tr('需重新导入书源'),
                              ].join(' · '),
                              onTap: name == null
                                  ? null
                                  : () => _visit(widget.open(context, work)),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (progress != null &&
                                      name != null &&
                                      volumes.isEmpty)
                                    IconButton(
                                      tooltip: tr('在线续读'),
                                      icon: const Icon(
                                        CupertinoIcons.play_fill,
                                        size: 17,
                                      ),
                                      onPressed: onlineReady
                                          ? () => _visit(
                                              widget.resume(context, progress),
                                            )
                                          : null,
                                    ),
                                  IconButton(
                                    tooltip: tr('取消收藏'),
                                    icon: const Icon(
                                      CupertinoIcons.star_fill,
                                      size: 17,
                                    ),
                                    onPressed: () {
                                      widget.store.favorites.remove(work);
                                      _refresh();
                                    },
                                  ),
                                ],
                              ),
                            ),
                            if (volumes.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: CNSpace.md,
                                  bottom: CNSpace.xs,
                                ),
                                child: Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: CNSpace.xs,
                                  children: [
                                    TextButton.icon(
                                      icon: const Icon(
                                        CupertinoIcons.arrow_down_circle,
                                        size: 16,
                                      ),
                                      onPressed: _opening
                                          ? null
                                          : () => _readOffline(work, volumes),
                                      label: Text(
                                        _offlineLabel(volumes),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (progress != null && name != null)
                                      TextButton.icon(
                                        onPressed: onlineReady
                                            ? () => _visit(
                                                widget.resume(
                                                  context,
                                                  progress,
                                                ),
                                              )
                                            : null,
                                        icon: const Icon(
                                          CupertinoIcons.play_fill,
                                          size: 15,
                                        ),
                                        label: Text(tr('在线续读')),
                                      ),
                                  ],
                                ),
                              ),
                            if (index == 0 && snapshot.hasError)
                              TextButton(
                                onPressed: _refresh,
                                child: Text(tr('重试读取本地下载')),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    ),
  );
}
