import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'series_volume_actions.dart';

/// A bounded, text-only view of one work's notes. The parent owns scrolling and
/// navigation; this widget never resolves source files or note attachments.
class SeriesWorkspaceNotes extends StatefulWidget {
  const SeriesWorkspaceNotes({
    super.key,
    required this.store,
    required this.documentIds,
    required this.onOpen,
    this.compact = false,
    this.onShowAll,
    this.changes,
    this.revision = 0,
  });

  final AnnotationStore store;
  final Iterable<DocumentId> documentIds;
  final ValueChanged<Annotation> onOpen;
  final bool compact;
  final VoidCallback? onShowAll;

  /// Optional host notification for stores such as SqliteAnnotationStore which
  /// expose an owner-managed callback instead of implementing Listenable.
  /// The store's existing onChanged callback is never replaced here.
  final Listenable? changes;
  final int revision;

  @override
  State<SeriesWorkspaceNotes> createState() => _SeriesWorkspaceNotesState();
}

class _SeriesWorkspaceNotesState extends State<SeriesWorkspaceNotes> {
  static const _pageSize = 30;
  final _search = TextEditingController();
  final _listeners = <Listenable>[];
  late Set<DocumentId> _documentIds;
  List<Annotation> _items = const [];
  Timer? _debounce;
  String _query = '';
  bool _bookmarks = false, _hasMore = false, _failed = false;
  bool _refreshScheduled = false;
  int _page = 0;
  int _loadVersion = 0;

  @override
  void initState() {
    super.initState();
    _documentIds = widget.documentIds.toSet();
    _listen();
    _load();
  }

  void _listen() {
    final store = widget.store;
    if (store is Listenable) _listeners.add(store as Listenable);
    final changes = widget.changes;
    if (changes != null &&
        !_listeners.any((item) => identical(item, changes))) {
      _listeners.add(changes);
    }
    for (final source in _listeners) {
      source.addListener(_onChanged);
    }
  }

  void _unlisten() {
    for (final source in _listeners) {
      source.removeListener(_onChanged);
    }
    _listeners.clear();
  }

  @override
  void didUpdateWidget(SeriesWorkspaceNotes oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = widget.documentIds.toSet();
    final scopeChanged = !setEquals(ids, _documentIds);
    final storeChanged = !identical(widget.store, oldWidget.store);
    final modeChanged = widget.compact != oldWidget.compact;
    if (storeChanged || !identical(widget.changes, oldWidget.changes)) {
      _unlisten();
      _listen();
    }
    if (scopeChanged || storeChanged || modeChanged) {
      _documentIds = ids;
      _debounce?.cancel();
      _page = 0;
      _query = '';
      _bookmarks = false;
      _search.clear();
    }
    if (scopeChanged ||
        storeChanged ||
        modeChanged ||
        widget.revision != oldWidget.revision) {
      _load();
    }
  }

  void _onChanged() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    final version = _loadVersion;
    scheduleMicrotask(() {
      _refreshScheduled = false;
      if (mounted && version == _loadVersion) _refresh();
    });
  }

  AnnotationQuery _filter() => AnnotationQuery(
    documentIds: _documentIds,
    kinds: _bookmarks
        ? const [AnnotationKind.bookmark]
        : const [AnnotationKind.pageNote, AnnotationKind.region],
    text: _query,
    offset: widget.compact ? 0 : _page * _pageSize,
    limit: widget.compact ? 3 : _pageSize + 1,
  );

  void _load() {
    _loadVersion++;
    _failed = false;
    _items = const [];
    _hasMore = false;
    if (_documentIds.isEmpty) {
      _page = 0;
      return;
    }
    try {
      var rows = widget.store.query(_filter());
      // Deletion can remove the final page. Return to the first page with one
      // extra bounded query, rather than walking backwards through the work.
      if (rows.isEmpty && _page > 0) {
        _page = 0;
        rows = widget.store.query(_filter());
      }
      _hasMore = !widget.compact && rows.length > _pageSize;
      _items = widget.compact ? rows : rows.take(_pageSize).toList();
    } catch (_) {
      _failed = true;
    }
  }

  void _refresh() => setState(_load);

  void _change(VoidCallback update) {
    setState(() {
      update();
      _page = 0;
      _load();
    });
  }

  void _searchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () {
      final query = value.trim().toLowerCase();
      if (!mounted || query == _query) return;
      _change(() => _query = query);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _unlisten();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final dividerColor = highContrast
        ? palette.textSecondary
        : palette.separator;
    final iconStyle = touch
        ? seriesVolumeTouchStyle(context)
        : CNCompactWindowToolbar.buttonStyle(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.compact ? tr('最近的笔记') : tr('笔记与书签'),
                style: CNTypography.headline.copyWith(
                  color: palette.textPrimary,
                ),
              ),
            ),
            if (widget.compact && widget.onShowAll != null)
              IconButton(
                key: const ValueKey('series-notes-show-all'),
                tooltip: tr('查看全部'),
                style: iconStyle,
                onPressed: widget.onShowAll,
                icon: const CNSystemSymbol(
                  'chevron.right',
                  fallback: CupertinoIcons.chevron_right,
                  size: 16,
                ),
              ),
            IconButton(
              key: const ValueKey('series-notes-refresh'),
              tooltip: tr('刷新笔记'),
              style: iconStyle,
              onPressed: _refresh,
              icon: const Icon(CupertinoIcons.arrow_clockwise, size: 16),
            ),
          ],
        ),
        if (!widget.compact) ...[
          const SizedBox(height: CNSpace.xs),
          LayoutBuilder(
            builder: (context, bounds) {
              final scale = (MediaQuery.textScalerOf(context).scale(13) / 13)
                  .clamp(1.0, double.infinity);
              final kindWidth = (140 * scale).clamp(0.0, bounds.maxWidth);
              final searchWidth = bounds.maxWidth >= 480 * scale
                  ? bounds.maxWidth - kindWidth - CNSpace.sm
                  : bounds.maxWidth;
              return Wrap(
                spacing: CNSpace.sm,
                runSpacing: CNSpace.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: kindWidth,
                    child: CNSegmentedButton<bool>(
                      key: const ValueKey('series-notes-kind'),
                      segments: [
                        for (final (value, label) in [
                          (false, tr('笔记')),
                          (true, tr('书签')),
                        ])
                          ButtonSegment(
                            value: value,
                            label: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: touch ? 34 : 0,
                              ),
                              child: Align(
                                alignment: Alignment.center,
                                heightFactor: 1,
                                widthFactor: 1,
                                child: Text(label),
                              ),
                            ),
                          ),
                      ],
                      selected: {_bookmarks},
                      showSelectedIcon: false,
                      onSelectionChanged: (values) {
                        if (values.first != _bookmarks) {
                          _change(() => _bookmarks = values.first);
                        }
                      },
                    ),
                  ),
                  SizedBox(
                    width: searchWidth,
                    child: ValueListenableBuilder(
                      valueListenable: _search,
                      builder: (context, value, _) => TextField(
                        key: const ValueKey('series-notes-search'),
                        controller: _search,
                        onChanged: _searchChanged,
                        textInputAction: TextInputAction.search,
                        maxLength: 256,
                        decoration: cnSearchDecoration(
                          context,
                          hint: tr('搜索这部作品的笔记或标签'),
                          onClear: value.text.isEmpty
                              ? null
                              : () {
                                  _search.clear();
                                  _searchChanged('');
                                },
                        ).copyWith(counterText: ''),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
        const SizedBox(height: CNSpace.sm),
        if (_failed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              tr('暂时无法读取笔记，请刷新重试。'),
              style: CNTypography.bodySecondary.copyWith(
                color: palette.textSecondary,
              ),
            ),
          )
        else if (_items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _query.isNotEmpty
                  ? tr('没有找到符合条件的记录。')
                  : _bookmarks
                  ? tr('这部作品还没有书签。')
                  : tr('阅读时记下的想法，会出现在这里。'),
              style: CNTypography.bodySecondary.copyWith(
                color: palette.textSecondary,
              ),
            ),
          )
        else
          CNSurfaceCard(
            padding: EdgeInsets.zero,
            child: ClipRRect(
              borderRadius: CNRadius.surface,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, note) in _items.indexed) ...[
                      if (index != 0)
                        Divider(
                          height: 1,
                          thickness: .5,
                          indent: 40,
                          endIndent: CNSpace.sm,
                          color: highContrast
                              ? dividerColor
                              : dividerColor.withValues(alpha: .55),
                        ),
                      _NoteRow(
                        key: ValueKey('series-note-${note.id.value}'),
                        note: note,
                        compact: widget.compact,
                        onPressed: () => widget.onOpen(note),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        if (!widget.compact && !_failed && (_page > 0 || _hasMore))
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                key: const ValueKey('series-notes-previous'),
                tooltip: tr('上一页笔记'),
                style: iconStyle,
                onPressed: _page == 0
                    ? null
                    : () => setState(() {
                        _page--;
                        _load();
                      }),
                icon: const Icon(CupertinoIcons.chevron_left, size: 16),
              ),
              Text(
                trf('第 {page} 页', {'page': _page + 1}),
                style: CNTypography.bodySecondary.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              IconButton(
                key: const ValueKey('series-notes-next'),
                tooltip: tr('下一页笔记'),
                style: iconStyle,
                onPressed: !_hasMore
                    ? null
                    : () => setState(() {
                        _page++;
                        _load();
                      }),
                icon: const Icon(CupertinoIcons.chevron_right, size: 16),
              ),
            ],
          ),
      ],
    );
  }
}

class _NoteRow extends StatelessWidget {
  const _NoteRow({
    super.key,
    required this.note,
    required this.compact,
    required this.onPressed,
  });

  final Annotation note;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final date = note.updatedAt.toLocal();
    final title = note.title.trim();
    final body = note.body.trim();
    final publication = note.source?.publicationTitle.trim() ?? '';
    final position = note.pageIndex == null
        ? tr('原阅读页')
        : 'P.${note.pageIndex! + 1}';
    return InkWell(
      onTap: onPressed,
      hoverColor: palette.hover,
      focusColor: palette.accent.withValues(alpha: highContrast ? .35 : .18),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: touch ? 44 : 36),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CNSpace.sm,
            vertical: 10,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  note.kind == AnnotationKind.bookmark
                      ? CupertinoIcons.bookmark
                      : CupertinoIcons.text_bubble,
                  size: 16,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.isNotEmpty
                          ? title
                          : body.isNotEmpty
                          ? body
                          : note.kind == AnnotationKind.bookmark
                          ? tr('书签')
                          : tr('图片摘录'),
                      maxLines: compact ? 2 : 3,
                      overflow: TextOverflow.ellipsis,
                      style: CNTypography.body.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (title.isNotEmpty && body.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        body,
                        maxLines: compact ? 2 : 3,
                        overflow: TextOverflow.ellipsis,
                        style: CNTypography.bodySecondary.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 5),
                    Text(
                      [
                        if (publication.isNotEmpty) publication,
                        position,
                        '${date.year}/${date.month}/${date.day}',
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: CNTypography.caption.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                CupertinoIcons.chevron_right,
                size: 13,
                color: palette.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
