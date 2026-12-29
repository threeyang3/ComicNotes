import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../notes/note_workspace_sources.dart';
import '../privacy/privacy_space_controller.dart';
import '../reading_stats/reading_statistics_store.dart';

/// A compact home summary that queries each store only while mounted.
class LibraryHomeActivity extends StatelessWidget {
  const LibraryHomeActivity({
    super.key,
    required this.statistics,
    required this.catalog,
    required this.annotations,
    required this.onShowStatistics,
    required this.onShowNotes,
    required this.onOpenNote,
    this.privacy,
    this.annotationChanges,
    this.now,
  });

  final ReadingStatisticsStore statistics;
  final LibraryCatalog catalog;
  final AnnotationStore annotations;
  final VoidCallback onShowStatistics, onShowNotes;
  final ValueChanged<Annotation> onOpenNote;
  final PrivacySpaceController? privacy;
  final Listenable? annotationChanges;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Material(
      key: const ValueKey('home-activity-summary'),
      color: palette.surfaceElevated.withValues(alpha: .84),
      shape: RoundedRectangleBorder(
        borderRadius: CNRadius.surface,
        side: BorderSide(color: palette.separator, width: .5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(CNSpace.sm),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final parallel =
                constraints.maxWidth >= 230 &&
                MediaQuery.textScalerOf(context).scale(14) <= 17.5;
            final weekly = ListenableBuilder(
              listenable: statistics,
              builder: (context, _) =>
                  _weeklyReading(context, compact: parallel),
            );
            final notes = ListenableBuilder(
              listenable: Listenable.merge([
                ?annotationChanges,
                if (annotations case final Listenable changes
                    when !identical(changes, annotationChanges))
                  changes,
              ]),
              builder: (context, _) => _recentNotes(context),
            );
            if (parallel) {
              return Table(
                columnWidths: const {
                  0: FlexColumnWidth(4),
                  1: FixedColumnWidth(17),
                  2: FlexColumnWidth(5),
                },
                children: [
                  TableRow(
                    children: [
                      weekly,
                      TableCell(
                        verticalAlignment: TableCellVerticalAlignment.fill,
                        child: VerticalDivider(
                          thickness: .5,
                          color: palette.separator,
                        ),
                      ),
                      notes,
                    ],
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: CNSpace.xs,
              children: [
                weekly,
                Divider(height: .5, thickness: .5, color: palette.separator),
                notes,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _weeklyReading(BuildContext context, {required bool compact}) {
    final palette = CNPalette.of(context);
    final date = (now ?? DateTime.now()).toLocal();
    final today = readingLocalDay(date);
    final buckets = statistics.buckets(
      ReadingStatisticsPeriod.week,
      date,
      visibility: ReadingStatisticsVisibility(
        excludedSeries: privacy?.hiddenSeriesIds ?? const {},
        hideAll: privacy?.unavailable ?? false,
      ),
    );
    final elapsed = [
      for (final bucket in buckets)
        bucket.key.compareTo(today) <= 0 ? bucket.milliseconds : 0,
    ];
    final total = elapsed.fold(0, (sum, day) => sum + day);
    return Column(
      key: const ValueKey('home-weekly-reading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActivityHeading(
          title: tr('本周阅读'),
          tooltip: tr('查看阅读统计'),
          actionKey: const ValueKey('home-open-reading-statistics'),
          onPressed: onShowStatistics,
        ),
        if (total == 0)
          _ActivityHint(tr('本周暂无阅读记录'))
        else ...[
          Text(
            formatReadingTime(total),
            style: CNTypography.headline.copyWith(
              color: palette.textPrimary,
              fontSize: compact ? 19 : 22,
              height: 1.2,
            ),
          ),
          const SizedBox(height: CNSpace.xxs),
          _WeeklyBars(elapsed: elapsed, today: date.weekday - 1),
        ],
      ],
    );
  }

  Widget _recentNotes(BuildContext context) {
    List<Annotation>? notes;
    try {
      notes = annotations.query(
        AnnotationQuery(
          kinds: const [AnnotationKind.pageNote, AnnotationKind.region],
          limit: 3,
          visibility: annotationVisibilityFor(privacy, catalog, annotations),
        ),
      );
    } catch (_) {
      // A partially available privacy scope must not expose note previews.
    }

    return Column(
      key: const ValueKey('home-recent-notes'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActivityHeading(
          title: tr('最近笔记'),
          tooltip: tr('查看全部笔记'),
          actionKey: const ValueKey('home-open-notes'),
          onPressed: onShowNotes,
        ),
        if (notes == null)
          _ActivityHint(tr('暂时无法读取笔记'))
        else if (notes.isEmpty)
          _ActivityHint(tr('暂无笔记'))
        else
          for (final note in notes)
            _RecentNote(
              key: ValueKey('home-note:${note.id.value}'),
              note: note,
              onPressed: () => onOpenNote(note),
            ),
      ],
    );
  }
}

class _ActivityHeading extends StatelessWidget {
  const _ActivityHeading({
    required this.title,
    required this.tooltip,
    required this.actionKey,
    required this.onPressed,
  });

  final String title, tooltip;
  final Key actionKey;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: CNTypography.headline.copyWith(
                color: palette.textPrimary,
                fontSize: 14,
              ),
            ),
          ),
        ),
        IconButton(
          key: actionKey,
          tooltip: tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            foregroundColor: palette.textSecondary,
            minimumSize: Size.square(
              CNTheme.usesTouchLayout(context) ? CNLayout.minTouchTarget : 28,
            ),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: const CNSystemSymbol(
            'chevron.right',
            fallback: CupertinoIcons.chevron_right,
            size: 12,
          ),
        ),
      ],
    );
  }
}

class _ActivityHint extends StatelessWidget {
  const _ActivityHint(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Text(
    message,
    style: CNTypography.bodySecondary.copyWith(
      color: CNPalette.of(context).textSecondary,
    ),
  );
}

class _WeeklyBars extends StatelessWidget {
  const _WeeklyBars({required this.elapsed, required this.today});

  final List<int> elapsed;
  final int today;

  static List<String> get _weekdays => [
    tr('一'),
    tr('二'),
    tr('三'),
    tr('四'),
    tr('五'),
    tr('六'),
    tr('日'),
  ];

  @override
  Widget build(BuildContext context) {
    const chartHeight = 29.0;
    final palette = CNPalette.of(context);
    final maxDay = elapsed.reduce((a, b) => a > b ? a : b);
    final weekdays = _weekdays;
    return Row(
      children: [
        for (var day = 0; day < weekdays.length; day++)
          Expanded(
            child: Tooltip(
              message: trf('周{day} {time}', {
                'day': weekdays[day],
                'time': formatReadingTime(elapsed[day]),
              }),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: CNSpace.xxs,
                children: [
                  SizedBox(
                    height: chartHeight,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        width: 7,
                        height: elapsed[day] == 0
                            ? 2
                            : (chartHeight * elapsed[day] / maxDay).clamp(
                                4,
                                chartHeight,
                              ),
                        decoration: BoxDecoration(
                          borderRadius: CNRadius.pill,
                          color: elapsed[day] == 0
                              ? palette.separator
                              : palette.accent.withValues(
                                  alpha: day == today ? 1 : .7,
                                ),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    weekdays[day],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CNTypography.caption.copyWith(
                      fontSize: 11,
                      color: day == today
                          ? palette.textPrimary
                          : palette.textSecondary,
                      fontWeight: day == today ? FontWeight.w600 : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _RecentNote extends StatelessWidget {
  const _RecentNote({super.key, required this.note, required this.onPressed});

  final Annotation note;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final title = note.title.trim();
    final body = note.body.trim();
    final label = title.isNotEmpty
        ? title
        : body.isNotEmpty
        ? body
        : tr('未命名笔记');
    final source = note.source?.seriesTitle.trim() ?? '';
    final date = note.updatedAt.toLocal();
    final secondary = CNTypography.caption.copyWith(
      color: palette.textSecondary,
      fontSize: 11,
    );
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: InkWell(
        onTap: onPressed,
        borderRadius: CNRadius.control,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CNTypography.bodySecondary.copyWith(
                  color: palette.textPrimary,
                  fontSize: 12,
                  height: 1.25,
                ),
              ),
              Row(
                spacing: CNSpace.xxs,
                children: [
                  if (source.isNotEmpty)
                    Expanded(
                      child: Text(
                        source,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: secondary,
                      ),
                    ),
                  Text('${date.month}/${date.day}', style: secondary),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
