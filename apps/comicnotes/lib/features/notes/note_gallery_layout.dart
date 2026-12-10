import 'dart:math' as math;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../settings/app_preferences.dart';
import 'note_previews.dart';

export '../settings/app_preferences.dart' show NoteGalleryLayout;

/// Reads the dimensions of an existing PNG thumbnail without decoding pixels.
/// No source document or full attachment is opened to lay out the gallery.
double? noteThumbnailAspectRatio(Uint8List bytes) {
  if (bytes.length < 33) return null;
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return null;
  }
  final header = ByteData.sublistView(bytes);
  if (header.getUint32(8) != 13 || header.getUint32(12) != 0x49484452) {
    return null;
  }
  final width = header.getUint32(16);
  final height = header.getUint32(20);
  if (width == 0 || height == 0 || width > 0x7fffffff || height > 0x7fffffff) {
    return null;
  }
  return width / height;
}

class NoteGallerySeriesGroup {
  const NoteGallerySeriesGroup({
    required this.id,
    required this.title,
    required this.items,
  });

  final ValueId id;
  final String title;

  /// Only the current query page, never the total number of notes in a series.
  final List<NoteGalleryItem> items;
}

ValueId _seriesIdentity(NoteGalleryItem item) => item.sourceAvailable
    ? item.entry.series.id
    : item.note.source?.seriesId ?? item.note.documentId;

/// Keep item order within each series, and sort groups deterministically.
/// A missing source without a saved SeriesId stays in its typed DocumentId
/// group; similarly named works and unrelated missing sources never merge.
List<NoteGallerySeriesGroup> groupNoteGalleryItems(
  List<NoteGalleryItem> items, {
  ValueId? Function(NoteGalleryItem)? seriesIdentityFor,
}) {
  final groups = <ValueId, List<NoteGalleryItem>>{};
  for (final item in items) {
    final id = seriesIdentityFor?.call(item) ?? _seriesIdentity(item);
    (groups[id] ??= []).add(item);
  }
  final result = [
    for (final group in groups.entries)
      NoteGallerySeriesGroup(
        id: group.key,
        title: _seriesTitle(group.value),
        items: List.unmodifiable(group.value),
      ),
  ];
  result.sort((a, b) {
    var order = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    if (order == 0) {
      order = a.id.runtimeType.toString().compareTo(
        b.id.runtimeType.toString(),
      );
    }
    return order == 0 ? a.id.value.compareTo(b.id.value) : order;
  });
  return List.unmodifiable(result);
}

String _seriesTitle(List<NoteGalleryItem> items) {
  var titles = items
      .where((item) => item.sourceAvailable)
      .map((item) => item.entry.series.title.trim())
      .where((title) => title.isNotEmpty)
      .toList();
  if (titles.isEmpty) {
    titles = items
        .map(
          (item) =>
              (item.note.source?.seriesTitle ?? item.entry.series.title).trim(),
        )
        .where((title) => title.isNotEmpty)
        .toList();
  }
  titles.sort();
  return titles.firstOrNull ?? tr('原作不可用');
}

class NoteGalleryTileMetrics {
  const NoteGalleryTileMetrics({
    required this.width,
    required this.previewHeight,
    required this.height,
    this.isList = false,
  });

  final double width, previewHeight;

  /// Tight card height for grids. List rows retain their natural content height.
  final double height;
  final bool isList;
}

typedef NoteGalleryItemBuilder =
    Widget Function(
      BuildContext context,
      NoteGalleryItem item,
      NoteGalleryTileMetrics metrics,
    );

/// Renders one already-paginated result page (currently at most 48 notes).
/// Only inexpensive geometry is calculated eagerly; thumbnail widgets are
/// built by lazy scroll delegates and retain their annotation identity.
class NoteGalleryLayoutView extends StatelessWidget {
  const NoteGalleryLayoutView({
    super.key,
    required this.items,
    required this.layout,
    required this.cardWidth,
    required this.itemBuilder,
    this.controller,
    this.aspectRatioFor,
    this.groupByWork = false,
    this.seriesIdentityFor,
    this.groupHeaderBuilder,
    this.cardFooterExtent = 144,
    this.footerExtentFor,
    this.padding = const EdgeInsets.all(16),
    this.spacing = 12,
  }) : assert(cardWidth > 0),
       assert(cardFooterExtent >= 0),
       assert(spacing >= 0);

  final List<NoteGalleryItem> items;
  final NoteGalleryLayout layout;
  final bool groupByWork;
  final double cardWidth, cardFooterExtent, spacing;
  final double Function(NoteGalleryItem item, double width)? footerExtentFor;
  final EdgeInsets padding;
  final ScrollController? controller;
  final NoteGalleryItemBuilder itemBuilder;
  final double? Function(NoteGalleryItem)? aspectRatioFor;
  final ValueId? Function(NoteGalleryItem)? seriesIdentityFor;
  final Widget Function(BuildContext, NoteGallerySeriesGroup)?
  groupHeaderBuilder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final available = math.max(
        1.0,
        constraints.maxWidth - padding.horizontal,
      );
      final columns = math.max(1, (available / (cardWidth + spacing)).ceil());
      final width = math.max(
        1.0,
        (available - spacing * (columns - 1)) / columns,
      );
      final indices = {
        for (var index = 0; index < items.length; index++)
          items[index].note.id: index,
      };
      int? findIndex(Key key) =>
          key is ValueKey<AnnotationId> ? indices[key.value] : null;

      final thumbnail = (cardWidth / 3).clamp(56.0, 120.0);
      final listMetrics = layout == NoteGalleryLayout.list
          ? NoteGalleryTileMetrics(
              width: available,
              previewHeight: thumbnail,
              height: math.max(cardFooterExtent, thumbnail + 16),
              isList: true,
            )
          : null;
      if (groupByWork) {
        final groups = groupNoteGalleryItems(
          items,
          seriesIdentityFor: seriesIdentityFor,
        );
        if (layout == NoteGalleryLayout.grid || listMetrics != null) {
          return _groupedRows(groups, columns, width, listMetrics);
        }
        return CustomScrollView(
          key: PageStorageKey('note-work-${layout.name}'),
          controller: controller,
          slivers: [
            SliverPadding(
              padding: padding,
              sliver: SliverMainAxisGroup(
                slivers: [
                  for (final group in groups)
                    SliverMainAxisGroup(
                      key: ValueKey(group.id),
                      slivers: [
                        SliverToBoxAdapter(child: _groupHeader(context, group)),
                        _groupedMasonry(group.items, available, columns, width),
                        SliverToBoxAdapter(child: SizedBox(height: spacing)),
                      ],
                    ),
                ],
              ),
            ),
          ],
        );
      }
      if (listMetrics != null) {
        return ListView.builder(
          key: const PageStorageKey('note-list'),
          controller: controller,
          padding: padding,
          itemCount: items.length,
          findChildIndexCallback: findIndex,
          itemBuilder: (context, index) =>
              _item(context, items[index], listMetrics),
        );
      }
      if (layout == NoteGalleryLayout.grid) {
        return ListView.builder(
          key: const PageStorageKey('note-grid'),
          controller: controller,
          padding: padding,
          itemCount: (items.length / columns).ceil(),
          findChildIndexCallback: (key) {
            final index = findIndex(key);
            return index == null ? null : index ~/ columns;
          },
          itemBuilder: (context, row) {
            final start = row * columns;
            return Padding(
              padding: EdgeInsets.only(
                bottom: start + columns < items.length ? spacing : 0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) SizedBox(width: spacing),
                    Expanded(
                      child: start + column < items.length
                          ? _item(
                              context,
                              items[start + column],
                              _metrics(width, null, items[start + column]),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      }
      final grid = _masonryGrid(items, available, columns, width);
      return GridView.custom(
        key: PageStorageKey(
          layout == NoteGalleryLayout.masonryHeight
              ? 'note-masonry-height'
              : 'note-masonry',
        ),
        controller: controller,
        padding: padding,
        gridDelegate: grid.gridDelegate,
        childrenDelegate: grid.delegate,
        semanticChildCount: items.length,
      );
    },
  );

  Widget _groupedMasonry(
    List<NoteGalleryItem> items,
    double available,
    int columns,
    double width,
  ) {
    final grid = _masonryGrid(items, available, columns, width);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        // SliverGrid builds at least one card even with no visible extent.
        // Offscreen groups only need their height; defer thumbnail widgets.
        final height = grid.gridDelegate
            .getLayout(constraints)
            .computeMaxScrollOffset(items.length);
        if (constraints.remainingCacheExtent == 0 ||
            constraints.scrollOffset + constraints.cacheOrigin >= height) {
          return SliverToBoxAdapter(child: SizedBox(height: height));
        }
        return grid;
      },
    );
  }

  SliverGrid _masonryGrid(
    List<NoteGalleryItem> items,
    double available,
    int columns,
    double width,
  ) {
    final List<NoteGalleryTileMetrics> metrics;
    final SliverGridDelegate gridDelegate;
    if (layout == NoteGalleryLayout.masonryHeight) {
      final previewHeight = math.max(
        64.0,
        (math.min(cardWidth, available) - 16) * .75,
      );
      final widths = [
        for (final item in items)
          (_aspectRatio(item) * previewHeight + 16)
              .clamp(math.min(108.0, available), available)
              .toDouble(),
      ];
      var footer = 0.0;
      for (final (index, item) in items.indexed) {
        footer = math.max(footer, _footerExtent(item, widths[index]));
      }
      final height = previewHeight + footer;
      metrics = [
        for (final width in widths)
          NoteGalleryTileMetrics(
            width: width,
            previewHeight: previewHeight,
            height: height,
          ),
      ];
      gridDelegate = _EqualHeightMasonryDelegate(
        widths: widths,
        height: height,
        spacing: spacing,
      );
    } else {
      metrics = [
        for (final item in items) _metrics(width, _aspectRatio(item), item),
      ];
      gridDelegate = _MasonryDelegate(
        columns: columns,
        heights: [for (final item in metrics) item.height],
        spacing: spacing,
      );
    }
    final indices = {
      for (final (index, item) in items.indexed) item.note.id: index,
    };
    return SliverGrid.builder(
      gridDelegate: gridDelegate,
      itemCount: items.length,
      findChildIndexCallback: (key) =>
          key is ValueKey<AnnotationId> ? indices[key.value] : null,
      itemBuilder: (context, index) =>
          _item(context, items[index], metrics[index]),
    );
  }

  NoteGalleryTileMetrics _metrics(
    double width,
    double? aspectRatio, [
    NoteGalleryItem? item,
  ]) {
    final preview = item?.note.kind == AnnotationKind.bookmark
        ? 64.0
        : aspectRatio == null
        ? math.max(64.0, (width - 16) * .75)
        : ((width - 16) / aspectRatio)
              .clamp(64.0, math.max(64.0, width * 2.5))
              .toDouble();
    return NoteGalleryTileMetrics(
      width: width,
      previewHeight: preview,
      height:
          preview +
          (item == null ? cardFooterExtent : _footerExtent(item, width)),
    );
  }

  double _footerExtent(NoteGalleryItem item, double width) =>
      footerExtentFor?.call(item, width) ?? cardFooterExtent;

  double _aspectRatio(NoteGalleryItem item) {
    final measured = aspectRatioFor?.call(item);
    if (measured != null && measured.isFinite && measured > 0) return measured;
    return switch (item.note.kind) {
      AnnotationKind.pageNote => 2 / 3,
      AnnotationKind.bookmark => 1.5,
      AnnotationKind.region => 1.0,
    };
  }

  Widget _item(
    BuildContext context,
    NoteGalleryItem item,
    NoteGalleryTileMetrics metrics,
  ) => KeyedSubtree(
    key: ValueKey(item.note.id),
    child: itemBuilder(context, item, metrics),
  );

  Widget _groupHeader(BuildContext context, NoteGallerySeriesGroup group) =>
      KeyedSubtree(
        key: ValueKey(('note-series-heading', group.id)),
        child:
            groupHeaderBuilder?.call(context, group) ??
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      group.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    trf('本页 {count} 则', {'count': group.items.length}),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
      );

  Widget _groupedRows(
    List<NoteGallerySeriesGroup> groups,
    int columns,
    double width,
    NoteGalleryTileMetrics? listMetrics,
  ) {
    final rowSize = listMetrics == null ? columns : 1;
    final rows = <({NoteGallerySeriesGroup group, int? start})>[
      for (final group in groups) ...[
        (group: group, start: null),
        for (var start = 0; start < group.items.length; start += rowSize)
          (group: group, start: start),
      ],
    ];
    return ListView.builder(
      key: PageStorageKey('note-work-${layout.name}'),
      controller: controller,
      padding: padding,
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        final start = row.start;
        if (start == null) return _groupHeader(context, row.group);
        if (listMetrics != null) {
          return _item(context, row.group.items[start], listMetrics);
        }
        return Padding(
          key: ValueKey(('note-series-row', row.group.id, start)),
          padding: EdgeInsets.only(bottom: spacing),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var column = 0; column < columns; column++) ...[
                if (column > 0) SizedBox(width: spacing),
                SizedBox(
                  width: width,
                  child: start + column < row.group.items.length
                      ? _item(
                          context,
                          row.group.items[start + column],
                          _metrics(
                            width,
                            null,
                            row.group.items[start + column],
                          ),
                        )
                      : null,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MasonryDelegate extends SliverGridDelegate {
  const _MasonryDelegate({
    required this.columns,
    required this.heights,
    required this.spacing,
  });

  final int columns;
  final List<double> heights;
  final double spacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = math.max(
      1.0,
      (constraints.crossAxisExtent - spacing * (columns - 1)) / columns,
    );
    final bottoms = List<double>.filled(columns, 0);
    final geometry = <SliverGridGeometry>[];
    final reverse = axisDirectionIsReversed(constraints.crossAxisDirection);
    for (final height in heights) {
      var column = 0;
      for (var candidate = 1; candidate < columns; candidate++) {
        if (bottoms[candidate] < bottoms[column]) column = candidate;
      }
      geometry.add(
        SliverGridGeometry(
          scrollOffset: bottoms[column],
          crossAxisOffset:
              (reverse ? columns - column - 1 : column) * (width + spacing),
          mainAxisExtent: height,
          crossAxisExtent: width,
        ),
      );
      bottoms[column] += height + spacing;
    }
    return _MasonryGridLayout(geometry);
  }

  @override
  bool shouldRelayout(covariant _MasonryDelegate oldDelegate) =>
      columns != oldDelegate.columns ||
      spacing != oldDelegate.spacing ||
      !listEquals(heights, oldDelegate.heights);
}

/// Wraps each note in query order, without stretching the last card in a row.
class _EqualHeightMasonryDelegate extends SliverGridDelegate {
  const _EqualHeightMasonryDelegate({
    required this.widths,
    required this.height,
    required this.spacing,
  });

  final List<double> widths;
  final double height, spacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final available = constraints.crossAxisExtent;
    final reverse = axisDirectionIsReversed(constraints.crossAxisDirection);
    final geometry = <SliverGridGeometry>[];
    var x = 0.0;
    var y = 0.0;
    for (final preferredWidth in widths) {
      final width = math.min(available, preferredWidth);
      if (x > 0 && x + width > available) {
        x = 0;
        y += height + spacing;
      }
      geometry.add(
        SliverGridGeometry(
          scrollOffset: y,
          crossAxisOffset: reverse ? available - x - width : x,
          mainAxisExtent: height,
          crossAxisExtent: width,
        ),
      );
      x += width + spacing;
    }
    return _MasonryGridLayout(geometry);
  }

  @override
  bool shouldRelayout(covariant _EqualHeightMasonryDelegate oldDelegate) =>
      height != oldDelegate.height ||
      spacing != oldDelegate.spacing ||
      !listEquals(widths, oldDelegate.widths);
}

class _MasonryGridLayout extends SliverGridLayout {
  const _MasonryGridLayout(this.geometry);
  final List<SliverGridGeometry> geometry;

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) {
    for (var index = 0; index < geometry.length; index++) {
      if (geometry[index].trailingScrollOffset > scrollOffset) return index;
    }
    return math.max(0, geometry.length - 1);
  }

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) {
    for (var index = geometry.length - 1; index >= 0; index--) {
      if (geometry[index].scrollOffset < scrollOffset) return index;
    }
    return 0;
  }

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) => geometry.isEmpty
      ? const SliverGridGeometry(
          scrollOffset: 0,
          crossAxisOffset: 0,
          mainAxisExtent: 0,
          crossAxisExtent: 0,
        )
      : geometry[index];

  @override
  double computeMaxScrollOffset(int childCount) => geometry
      .take(childCount)
      .fold(0.0, (extent, item) => math.max(extent, item.trailingScrollOffset));
}
