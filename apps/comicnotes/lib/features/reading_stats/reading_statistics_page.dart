import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import '../library/library_macos_chrome.dart';
import '../library/library_window_toolbar.dart'
    show LibraryPageHeading, LibraryPageTools, LibraryPageToolsBuilder;
import '../privacy/privacy_space_controller.dart';
import 'reading_statistics_store.dart';

ReadingStatisticsVisibility _statisticsVisibility(
  PrivacySpaceController? privacy,
) => ReadingStatisticsVisibility(
  excludedSeries: privacy?.hiddenSeriesIds ?? const {},
  hideAll: privacy?.unavailable ?? false,
);

PreferredSizeWidget _statisticsAppBar(
  BuildContext context, {
  required String title,
  List<Widget> actions = const [],
}) {
  final label = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
  if (CNCompactWindowToolbar.usesCompactLayout(context) &&
      Navigator.canPop(context)) {
    return LibraryCompactWindowToolbar(
      onBack: () => Navigator.maybePop(context),
      title: label,
      actions: actions,
    );
  }
  return AppBar(title: label, actions: actions);
}

Future<void> _showStatisticsHelp(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => CNDialog(
    maxWidth: 440,
    title: Text(tr('统计说明')),
    content: Text(
      tr(
        '仅统计前台阅读时间。切到后台、菜单或编辑界面时暂停。连续 5 分钟无操作后暂停，翻页或操作后继续。'
        '\n\n按本机日期统计，每周从周一开始。已有阅读进度不会换算成阅读时间。'
        '\n\n点击图表中的年份、月份和日期，可逐级查看当天的系列与卷册。点击下方的时长摘要可直接回到对应的当前时段。'
        '\n\n年度活动按所选年份统计。阅读日平均时长只计算有阅读记录的日子。点击阅读最久的一天或热力图中的日期可查看明细。'
        '\n\n系列列表按阅读时间显示前 50 项。也可从作品详情打开完整系列统计。',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('知道了')),
      ),
    ],
  ),
);

class ReadingStatisticsHelpButton extends StatelessWidget {
  const ReadingStatisticsHelpButton({super.key, this.style});

  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('统计说明'),
    style: style,
    onPressed: () => _showStatisticsHelp(context),
    icon: const CNSystemSymbol(
      'info.circle',
      fallback: CupertinoIcons.info_circle,
      size: 18,
    ),
  );
}

class ReadingStatisticsPage extends StatefulWidget {
  const ReadingStatisticsPage({
    super.key,
    required this.store,
    this.seriesId,
    this.seriesTitle,
    this.now,
    this.initialPeriod = ReadingStatisticsPeriod.week,
    this.initialAnchor,
    this.pageTools,
    this.showHeading = true,
    this.privacy,
  });

  final ReadingStatisticsStore store;
  final String? seriesId, seriesTitle;
  final DateTime? now, initialAnchor;
  final ReadingStatisticsPeriod initialPeriod;
  final LibraryPageToolsBuilder? pageTools;
  final bool showHeading;
  final PrivacySpaceController? privacy;

  @override
  State<ReadingStatisticsPage> createState() => _ReadingStatisticsPageState();
}

class _ReadingStatisticsPageState extends State<ReadingStatisticsPage> {
  final _scroll = ScrollController();
  late ReadingStatisticsPeriod _period = widget.initialPeriod;
  late DateTime _anchor = widget.initialAnchor ?? widget.now ?? DateTime.now();
  late int _activityYear = _anchor.year;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String get _title => widget.seriesId == null
      ? tr('阅读统计')
      : trf('{seriesTitle} · 阅读统计', {
          'seriesTitle': widget.seriesTitle ?? tr('系列'),
        });

  void _selectPeriod(ReadingStatisticsPeriod period, DateTime anchor) {
    final now = widget.now ?? DateTime.now();
    // A metric may be tapped with the chart entirely above the viewport.
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    setState(() {
      _period = period;
      // Advancing to the current week from a later weekday must not leave
      // the day tab on a future date.
      _anchor = anchor.isAfter(now) ? now : anchor;
      _activityYear = _anchor.year;
    });
  }

  void _openBucket(DateTime date) {
    final period = switch (_period) {
      ReadingStatisticsPeriod.all => ReadingStatisticsPeriod.year,
      ReadingStatisticsPeriod.year => ReadingStatisticsPeriod.month,
      _ => null,
    };
    if (period == null) {
      _showDay(date);
    } else {
      final now = widget.now ?? DateTime.now();
      _selectPeriod(period, period.range(now).start == date ? now : date);
    }
  }

  void _showDay(DateTime day) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _ReadingDayPage(
        store: widget.store,
        day: day,
        seriesId: widget.seriesId,
        privacy: widget.privacy,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.store, widget.privacy]),
    builder: (context, _) {
      final visibility = _statisticsVisibility(widget.privacy);
      if (widget.seriesId case final id? when !visibility.includes(id)) {
        return Scaffold(
          appBar: _statisticsAppBar(context, title: tr('阅读统计')),
          body: Center(child: Text(tr('没有可查看的阅读记录。'))),
        );
      }
      return _statisticsPage(context, visibility);
    },
  );

  Widget _statisticsPage(
    BuildContext context,
    ReadingStatisticsVisibility visibility,
  ) => Scaffold(
    appBar: widget.pageTools != null || !widget.showHeading
        ? null
        : _statisticsAppBar(
            context,
            title: _title,
            actions: [_helpAction(context)],
          ),
    body: Builder(
      builder: (context) {
        final palette = CNPalette.of(context);
        final now = widget.now ?? DateTime.now();
        final summary = widget.store.summary(
          now: now,
          seriesId: widget.seriesId,
          visibility: visibility,
        );
        final range = _period.range(_anchor);
        final buckets = widget.store.buckets(
          _period,
          _anchor,
          seriesId: widget.seriesId,
          visibility: visibility,
        );
        final selectedTotal = buckets.fold(
          0,
          (sum, item) => sum + item.milliseconds,
        );
        final series = widget.seriesId == null
            ? widget.store.seriesTotals(
                from: range.start,
                before: range.end,
                visibility: visibility,
              )
            : const <ReadingSeriesTime>[];
        final maxSeriesMs = series.fold(
          1,
          (value, item) => math.max(value, item.milliseconds),
        );
        final currentStart = _period.range(now).start;
        final canAdvance =
            range.start != null &&
            currentStart != null &&
            range.start!.isBefore(currentStart);
        final content = Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              children: [
                if (widget.store.checkpointStatus.message
                    case final message?) ...[
                  CNSurfaceCard(
                    key: const ValueKey('reading-checkpoint-recovery'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    color: Theme.of(
                      context,
                    ).colorScheme.errorContainer.withValues(alpha: .42),
                    child: Row(
                      spacing: 10,
                      children: [
                        CNSystemSymbol(
                          'exclamationmark.triangle',
                          fallback: CupertinoIcons.exclamationmark_triangle,
                          size: 16,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        Expanded(
                          child: Text(
                            message,
                            style: CNTypography.bodySecondary.copyWith(
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: widget.store.retryCheckpoints,
                          child: Text(tr('重试保存')),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                _StatisticsPeriodTabs(
                  period: _period,
                  onChanged: (period) => _selectPeriod(period, _anchor),
                ),
                const SizedBox(height: 16),
                CNSurfaceCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_period != ReadingStatisticsPeriod.all)
                        Row(
                          children: [
                            IconButton(
                              tooltip: trf('上一{_periodUnit}', {
                                '_periodUnit': _periodUnit,
                              }),
                              onPressed: () => _selectPeriod(
                                _period,
                                _period.move(_anchor, -1),
                              ),
                              icon: const CNSystemSymbol(
                                'chevron.left',
                                fallback: CupertinoIcons.chevron_left,
                                size: 16,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                _rangeLabel(range),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                            if (_period == ReadingStatisticsPeriod.day)
                              IconButton(
                                key: const ValueKey('reading-day-details'),
                                tooltip: tr('当天卷册明细'),
                                onPressed: () => _showDay(_anchor),
                                icon: CNSystemSymbol(
                                  'list.bullet.rectangle',
                                  fallback: CupertinoIcons.list_bullet,
                                  size: 18,
                                  color: palette.textSecondary,
                                ),
                              ),
                            IconButton(
                              tooltip: trf('下一{_periodUnit}', {
                                '_periodUnit': _periodUnit,
                              }),
                              onPressed: canAdvance
                                  ? () => _selectPeriod(
                                      _period,
                                      _period.move(_anchor, 1),
                                    )
                                  : null,
                              icon: const CNSystemSymbol(
                                'chevron.right',
                                fallback: CupertinoIcons.chevron_right,
                                size: 16,
                              ),
                            ),
                          ],
                        )
                      else
                        Text(
                          tr('全部记录'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      const SizedBox(height: 8),
                      Text(
                        formatReadingTime(selectedTotal),
                        key: const ValueKey('reading-period-total'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      Text(
                        tr('阅读时间'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (selectedTotal == 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            tr('这段时间没有阅读记录。'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: palette.textSecondary),
                          ),
                        )
                      else if (_period == ReadingStatisticsPeriod.day)
                        _DayReadingBars(
                          series: series,
                          volumes: widget.seriesId == null
                              ? const <ReadingVolumeTime>[]
                              : widget.store.volumesForDay(
                                  _anchor,
                                  seriesId: widget.seriesId,
                                  visibility: visibility,
                                ),
                          onSeriesSelected: _showSeries,
                        )
                      else
                        _TimeBars(
                          buckets: buckets,
                          period: _period,
                          onSelected: _openBucket,
                          today: now,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _MetricsStrip(
                  onSelected: (period) => _selectPeriod(period, now),
                  items: [
                    (ReadingStatisticsPeriod.day, tr('今日'), summary.today),
                    (ReadingStatisticsPeriod.week, tr('本周'), summary.week),
                    (ReadingStatisticsPeriod.month, tr('本月'), summary.month),
                    (ReadingStatisticsPeriod.year, tr('本年'), summary.year),
                    (ReadingStatisticsPeriod.all, tr('累计'), summary.total),
                  ],
                ),
                if (_period != ReadingStatisticsPeriod.day &&
                    widget.seriesId == null &&
                    series.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      tr('系列阅读时间'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  CNSurfaceCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, item) in series.indexed) ...[
                          if (index > 0)
                            Divider(
                              height: 1,
                              thickness: .5,
                              color: palette.separator.withValues(alpha: .55),
                            ),
                          InkWell(
                            borderRadius: CNRadius.control,
                            onTap: () => _showSeries(item),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _ReadingDurationRow(
                                    title: item.title,
                                    milliseconds: item.milliseconds,
                                    showChevron: true,
                                  ),
                                  const SizedBox(height: 7),
                                  ExcludeSemantics(
                                    child: ClipRRect(
                                      borderRadius: CNRadius.pill,
                                      child: LinearProgressIndicator(
                                        value: item.milliseconds / maxSeriesMs,
                                        minHeight: 4,
                                        color: palette.accent,
                                        backgroundColor: palette.progressTrack,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                _YearActivity(
                  store: widget.store,
                  year: _activityYear,
                  today: now,
                  seriesId: widget.seriesId,
                  visibility: visibility,
                  onYearChanged: (year) => setState(() => _activityYear = year),
                  onDaySelected: _showDay,
                ),
              ],
            ),
          ),
        );
        return _withPageTools(context, content);
      },
    ),
  );

  Widget _helpAction(BuildContext context) => ReadingStatisticsHelpButton(
    style: widget.pageTools != null
        ? LibraryPageTools.buttonStyle(context)
        : CNCompactWindowToolbar.usesCompactLayout(context)
        ? CNCompactWindowToolbar.buttonStyle(context)
        : IconButton.styleFrom(
            foregroundColor: CNPalette.of(context).textSecondary,
          ),
  );

  Widget _withPageTools(BuildContext context, Widget content) {
    final buildTools = widget.pageTools;
    if (buildTools == null) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: LibraryPageHeading(
            heading: Text(
              _title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            buildTools: buildTools,
            actions: [_helpAction(context)],
          ),
        ),
        Expanded(child: content),
      ],
    );
  }

  void _showSeries(ReadingSeriesTime series) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ReadingStatisticsPage(
        store: widget.store,
        seriesId: series.seriesId,
        seriesTitle: series.title,
        now: widget.now,
        initialPeriod: _period,
        initialAnchor: _anchor,
        privacy: widget.privacy,
      ),
    ),
  );

  String get _periodUnit => switch (_period) {
    ReadingStatisticsPeriod.day => tr('天'),
    ReadingStatisticsPeriod.week => tr('周'),
    ReadingStatisticsPeriod.month => tr('月'),
    ReadingStatisticsPeriod.year => tr('年'),
    ReadingStatisticsPeriod.all => '',
  };

  String _rangeLabel(({DateTime? start, DateTime? end}) range) {
    final first = range.start!;
    final end = range.end!;
    final last = DateTime(end.year, end.month, end.day - 1);
    return switch (_period) {
      ReadingStatisticsPeriod.day => trf('{year} 年 {month} 月 {day} 日', {
        'year': first.year,
        'month': first.month,
        'day': first.day,
      }),
      ReadingStatisticsPeriod.week =>
        '${first.year}/${first.month}/${first.day}—${last.month}/${last.day}',
      ReadingStatisticsPeriod.month => trf('{year} 年 {month} 月', {
        'year': first.year,
        'month': first.month,
      }),
      ReadingStatisticsPeriod.year => trf('{year} 年', {'year': first.year}),
      ReadingStatisticsPeriod.all => tr('全部记录'),
    };
  }
}

class _MetricsStrip extends StatelessWidget {
  const _MetricsStrip({required this.items, required this.onSelected});

  final List<(ReadingStatisticsPeriod, String, int)> items;
  final ValueChanged<ReadingStatisticsPeriod> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    Widget cell((ReadingStatisticsPeriod, String, int) item) {
      final (period, label, milliseconds) = item;
      return Semantics(
        button: true,
        child: InkWell(
          key: ValueKey('reading-metric-${period.name}'),
          borderRadius: CNRadius.card,
          onTap: () => onSelected(period),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: CNTypography.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  formatReadingTime(milliseconds),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return CNSurfaceCard(
      key: const ValueKey('reading-metrics-summary'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 520) {
            return IntrinsicHeight(
              child: Row(
                children: [
                  for (final (index, item) in items.indexed) ...[
                    if (index > 0)
                      VerticalDivider(
                        width: 1,
                        thickness: .5,
                        indent: 4,
                        endIndent: 4,
                        color: palette.separator.withValues(alpha: .65),
                      ),
                    Expanded(child: cell(item)),
                  ],
                ],
              ),
            );
          }
          final columns = constraints.maxWidth >= 340 ? 3 : 2;
          final cellWidth = constraints.maxWidth / columns;
          return Wrap(
            runSpacing: 10,
            children: [
              for (final item in items)
                SizedBox(width: cellWidth, child: cell(item)),
            ],
          );
        },
      ),
    );
  }
}

class _StatisticsPeriodTabs extends StatelessWidget {
  const _StatisticsPeriodTabs({required this.period, required this.onChanged});

  final ReadingStatisticsPeriod period;
  final ValueChanged<ReadingStatisticsPeriod> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: math.max(280, constraints.maxWidth),
          ),
          child: IntrinsicWidth(
            child: CNSegmentedButton<ReadingStatisticsPeriod>(
              key: const ValueKey('reading-period-tabs'),
              segments: [
                for (final value in ReadingStatisticsPeriod.values)
                  ButtonSegment(
                    value: value,
                    label: _label(value, touch: touch),
                  ),
              ],
              selected: {period},
              onSelectionChanged: (selection) => onChanged(selection.single),
              showSelectedIcon: false,
              style: ButtonStyle(
                minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
                padding: const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: CNSpace.sm),
                ),
                shape: const WidgetStatePropertyAll(
                  RoundedRectangleBorder(borderRadius: CNRadius.control),
                ),
                side: const WidgetStatePropertyAll(BorderSide.none),
                backgroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? palette.selected
                      : palette.sidebar,
                ),
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? palette.textPrimary
                      : palette.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(ReadingStatisticsPeriod value, {required bool touch}) {
    final description = value == ReadingStatisticsPeriod.all
        ? tr('累计阅读统计')
        : trf('按{valueLabel}查看阅读统计', {'valueLabel': value.label});
    return ConstrainedBox(
      // The shared Cupertino control adds 16×10 pt around the label.
      constraints: BoxConstraints(
        minWidth: touch ? 28 : 0,
        minHeight: touch ? 34 : 0,
      ),
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: Tooltip(
          message: description,
          excludeFromSemantics: true,
          child: Semantics(
            label: description,
            excludeSemantics: true,
            child: Text(value.label, maxLines: 1),
          ),
        ),
      ),
    );
  }
}

/// Daily history stores actual active time per volume and local calendar day.
/// Display those totals directly; cumulative checkpoints cannot reconstruct
/// which hours contained pauses, so an hourly chart would be misleading.
class _ReadingDurationRow extends StatelessWidget {
  const _ReadingDurationRow({
    required this.title,
    required this.milliseconds,
    required this.showChevron,
  });

  final String title;
  final int milliseconds;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final name = Text(
      title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: CNTypography.body.copyWith(color: palette.textPrimary),
    );
    final duration = Text(
      formatReadingTime(milliseconds),
      style: CNTypography.bodySecondary.copyWith(color: palette.textSecondary),
    );
    return Row(
      spacing: 6,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(14) * 18) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [name, duration],
                );
              }
              return Row(
                spacing: 12,
                children: [
                  Expanded(child: name),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * .55,
                    ),
                    child: duration,
                  ),
                ],
              );
            },
          ),
        ),
        if (showChevron)
          Icon(
            CupertinoIcons.chevron_right,
            size: 12,
            color: palette.textTertiary,
          ),
      ],
    );
  }
}

class _DayReadingBars extends StatelessWidget {
  const _DayReadingBars({
    required this.series,
    required this.volumes,
    required this.onSeriesSelected,
  });

  final List<ReadingSeriesTime> series;
  final List<ReadingVolumeTime> volumes;
  final ValueChanged<ReadingSeriesTime> onSeriesSelected;

  @override
  Widget build(BuildContext context) {
    final rows = <({String title, int milliseconds, VoidCallback? onTap})>[
      for (final item in series)
        (
          title: item.title,
          milliseconds: item.milliseconds,
          onTap: () => onSeriesSelected(item),
        ),
      for (final item in volumes)
        (title: item.title, milliseconds: item.milliseconds, onTap: null),
    ];
    final maximum = rows.fold(
      1,
      (value, row) => math.max(value, row.milliseconds),
    );
    final palette = CNPalette.of(context);
    return Column(
      key: const ValueKey('reading-day-bars'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in rows.take(10))
          InkWell(
            onTap: row.onTap,
            borderRadius: CNRadius.card,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ReadingDurationRow(
                    title: row.title,
                    milliseconds: row.milliseconds,
                    showChevron: row.onTap != null,
                  ),
                  const SizedBox(height: 8),
                  ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: CNRadius.pill,
                      child: LinearProgressIndicator(
                        value: row.milliseconds / maximum,
                        minHeight: 5,
                        color: palette.accent,
                        backgroundColor: palette.progressTrack,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (rows.length > 10)
          Text(
            tr('显示阅读时间最多的 10 项；当天卷册明细包含全部记录。'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: palette.textSecondary),
          ),
      ],
    );
  }
}

class _TimeBars extends StatelessWidget {
  const _TimeBars({
    required this.buckets,
    required this.period,
    required this.today,
    required this.onSelected,
  });
  final List<ReadingTimeBucket> buckets;
  final ReadingStatisticsPeriod period;
  final DateTime today;
  final ValueChanged<DateTime> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final todayKey = readingLocalDay(today);
    VoidCallback? open(ReadingTimeBucket bucket) {
      if (bucket.key.compareTo(todayKey) > 0) return null;
      final date = DateTime.parse(switch (period) {
        ReadingStatisticsPeriod.all => '${bucket.key}-01-01',
        ReadingStatisticsPeriod.year => '${bucket.key}-01',
        _ => bucket.key,
      });
      return () => onSelected(date);
    }

    final maximum = buckets.fold(
      1,
      (value, bucket) => math.max(value, bucket.milliseconds),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final labelStyle = Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: palette.textSecondary);
        // Measure once per chart. A fixed grid clips even two digits at
        // large accessibility sizes, especially in a narrow week view.
        final measure = TextPainter(
          text: TextSpan(
            text: period == ReadingStatisticsPeriod.all ? '0000' : '00',
            style: labelStyle,
          ),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: Directionality.of(context),
        )..layout();
        final minWidth = math.max(32.0, measure.width.ceilToDouble() + 10);
        final chartHeight = 160 + measure.height.ceilToDouble();
        measure.dispose();
        final width = math.max(constraints.maxWidth, buckets.length * minWidth);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                trf('峰值 {time}', {'time': formatReadingTime(maximum)}),
                style: labelStyle,
              ),
            ),
            const SizedBox(height: 4),
            SingleChildScrollView(
              key: ValueKey('reading-chart-${period.name}'),
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width,
                height: chartHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final bucket in buckets)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${bucket.key} · ${formatReadingTime(bucket.milliseconds)}',
                          excludeFromSemantics: true,
                          child: Semantics(
                            button: open(bucket) != null,
                            label: trf('{key}，阅读{milliseconds}', {
                              'key': bucket.key,
                              'milliseconds': formatReadingTime(
                                bucket.milliseconds,
                              ),
                            }),
                            child: InkWell(
                              key: ValueKey('statistics-bar-${bucket.key}'),
                              borderRadius: CNRadius.card,
                              onTap: open(bucket),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    height: math.max(
                                      2,
                                      148 * bucket.milliseconds / maximum,
                                    ),
                                    decoration: BoxDecoration(
                                      color: bucket.milliseconds == 0
                                          ? palette.progressTrack
                                          : palette.accent,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  ExcludeSemantics(
                                    child: Text(
                                      period == ReadingStatisticsPeriod.all
                                          ? bucket.key
                                          : bucket.key.substring(
                                              bucket.key.length - 2,
                                            ),
                                      maxLines: 1,
                                      style: labelStyle,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// This child is built when it enters the statistics page's list viewport. Its
/// whole year comes from one grouped query, never one query per day.
class _YearActivity extends StatelessWidget {
  const _YearActivity({
    required this.store,
    required this.year,
    required this.today,
    required this.onYearChanged,
    required this.onDaySelected,
    this.seriesId,
    required this.visibility,
  });

  final ReadingStatisticsStore store;
  final int year;
  final DateTime today;
  final String? seriesId;
  final ReadingStatisticsVisibility visibility;
  final ValueChanged<int> onYearChanged;
  final ValueChanged<DateTime> onDaySelected;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final days = store.dailyBuckets(
      year,
      seriesId: seriesId,
      visibility: visibility,
    );
    final highlights = readingYearHighlights(days, today);
    final maximum = highlights.peak?.milliseconds ?? 1;
    final offset = DateTime(year).weekday - 1;
    final columns = (days.length + offset + 6) ~/ 7;
    final todayKey = readingLocalDay(today);
    Color color(int value) => value == 0
        ? palette.progressTrack
        : palette.accent.withValues(
            alpha: (value / maximum * 4).ceil().clamp(1, 4) / 4,
          );
    final step = math.max(
      22.0,
      MediaQuery.textScalerOf(context).scale(12) * 2.2,
    );
    return CNSurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        key: const ValueKey('reading-year-activity'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                tr('年度阅读活动'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: tr('上一活动年'),
                    onPressed: () => onYearChanged(year - 1),
                    icon: const CNSystemSymbol(
                      'chevron.left',
                      fallback: CupertinoIcons.chevron_left,
                      size: 15,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      trf('{year} 年', {'year': year}),
                      textAlign: TextAlign.center,
                      style: CNTypography.bodySecondary.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('下一活动年'),
                    onPressed: year < today.year
                        ? () => onYearChanged(year + 1)
                        : null,
                    icon: const CNSystemSymbol(
                      'chevron.right',
                      fallback: CupertinoIcons.chevron_right,
                      size: 15,
                    ),
                  ),
                ],
              ),
            ],
          ),
          _YearSummary(highlights: highlights, onDaySelected: onDaySelected),
          const SizedBox(height: 6),
          SingleChildScrollView(
            key: const ValueKey('reading-activity-scroll'),
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  children: [
                    SizedBox(width: step + 6, height: step),
                    for (final weekday in [
                      tr('一'),
                      tr('二'),
                      tr('三'),
                      tr('四'),
                      tr('五'),
                      tr('六'),
                      tr('日'),
                    ])
                      SizedBox(
                        width: step + 6,
                        height: step,
                        child: Text(
                          weekday,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.textSecondary),
                        ),
                      ),
                  ],
                ),
                for (var column = 0; column < columns; column++)
                  Column(
                    children: [
                      SizedBox(
                        width: step,
                        height: step,
                        child: Text(
                          _monthLabel(column, offset, days.length),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.textSecondary),
                        ),
                      ),
                      for (var row = 0; row < 7; row++)
                        if (column * 7 + row - offset < 0 ||
                            column * 7 + row - offset >= days.length)
                          SizedBox(width: step, height: step)
                        else
                          Builder(
                            builder: (context) {
                              final day = days[column * 7 + row - offset];
                              final enabled = day.key.compareTo(todayKey) <= 0;
                              final label = trf('{key}，阅读{milliseconds}', {
                                'key': day.key,
                                'milliseconds': formatReadingTime(
                                  day.milliseconds,
                                ),
                              });
                              return Semantics(
                                label: label,
                                button: enabled,
                                child: Tooltip(
                                  message: label,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      right: 3,
                                      bottom: 3,
                                    ),
                                    child: InkWell(
                                      key: ValueKey(
                                        'reading-activity-day-${day.key}',
                                      ),
                                      onTap: enabled
                                          ? () => onDaySelected(
                                              DateTime.parse(day.key),
                                            )
                                          : null,
                                      borderRadius: BorderRadius.circular(4),
                                      child: Container(
                                        width: step - 3,
                                        height: step - 3,
                                        decoration: BoxDecoration(
                                          color: enabled
                                              ? color(day.milliseconds)
                                              : palette.canvas.withValues(
                                                  alpha: .35,
                                                ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: day.key == todayKey
                                              ? Border.all(
                                                  color: palette.accent,
                                                  width: 1.8,
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Tooltip(
              message: tr('颜色越深，阅读越久；点击日期查看明细'),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tr('少'),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  for (var level = 0; level <= 4; level++)
                    Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.only(left: 4),
                      decoration: BoxDecoration(
                        color: level == 0
                            ? palette.progressTrack
                            : palette.accent.withValues(alpha: level / 4),
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                  const SizedBox(width: 4),
                  Text(
                    tr('多'),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _monthLabel(int column, int offset, int length) {
    for (var row = 0; row < 7; row++) {
      final index = column * 7 + row - offset;
      if (index < 0 || index >= length) continue;
      final date = DateTime(year, 1, index + 1);
      if (date.day == 1) return '${date.month}';
    }
    return '';
  }
}

class _YearSummary extends StatelessWidget {
  const _YearSummary({required this.highlights, required this.onDaySelected});

  final ReadingYearHighlights highlights;
  final ValueChanged<DateTime> onDaySelected;

  @override
  Widget build(BuildContext context) {
    final peak = highlights.peak;
    final style = CNTypography.bodySecondary.copyWith(
      color: CNPalette.of(context).textSecondary,
    );
    if (peak == null) return Text(tr('这一年暂无阅读记录。'), style: style);
    return DefaultTextStyle(
      style: style,
      child: Wrap(
        spacing: CNSpace.md,
        runSpacing: CNSpace.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(trf('共阅读 {days} 天', {'days': highlights.activeDays})),
          Text(trf('最长连续阅读 {days} 天', {'days': highlights.longestStreak})),
          Text(
            trf('阅读日平均 {duration}', {
              'duration': formatReadingTime(highlights.averageMilliseconds),
            }),
          ),
          TextButton(
            key: const ValueKey('reading-year-peak'),
            onPressed: () => onDaySelected(DateTime.parse(peak.key)),
            child: Text(
              trf('阅读最久的一天 · {date} · {duration}', {
                'date': peak.key,
                'duration': formatReadingTime(peak.milliseconds),
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReadingDayPage extends StatelessWidget {
  const _ReadingDayPage({
    required this.store,
    required this.day,
    this.seriesId,
    this.privacy,
  });
  final ReadingStatisticsStore store;
  final DateTime day;
  final String? seriesId;
  final PrivacySpaceController? privacy;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: _statisticsAppBar(
      context,
      title: trf('{day} · 阅读明细', {'day': readingLocalDay(day)}),
    ),
    body: AnimatedBuilder(
      animation: Listenable.merge([store, privacy]),
      builder: (context, _) {
        final volumes = store.volumesForDay(
          day,
          seriesId: seriesId,
          visibility: _statisticsVisibility(privacy),
        );
        if (volumes.isEmpty) return Center(child: Text(tr('这一天没有阅读记录。')));
        final groups = <String, List<ReadingVolumeTime>>{};
        final totals = <String, int>{};
        for (final volume in volumes) {
          (groups[volume.seriesId] ??= []).add(volume);
          totals.update(
            volume.seriesId,
            (value) => value + volume.milliseconds,
            ifAbsent: () => volume.milliseconds,
          );
        }
        final ids = groups.keys.toList()
          ..sort((a, b) {
            final time = totals[b]!.compareTo(totals[a]!);
            return time == 0 ? a.compareTo(b) : time;
          });
        final rows = <({String title, int milliseconds, bool isSeries})>[
          for (final id in ids) ...[
            (
              title: groups[id]!.first.seriesTitle,
              milliseconds: totals[id]!,
              isSeries: true,
            ),
            for (final volume in groups[id]!)
              (
                title: volume.title,
                milliseconds: volume.milliseconds,
                isSeries: false,
              ),
          ],
        ];
        final total = totals.values.fold(0, (sum, value) => sum + value);
        final palette = CNPalette.of(context);
        final secondary = CNTypography.bodySecondary.copyWith(
          color: palette.textSecondary,
        );
        final seriesStyle = CNTypography.headline.copyWith(
          color: palette.textPrimary,
        );
        final volumeStyle = CNTypography.body.copyWith(
          color: palette.textPrimary,
        );
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: CNSpace.lg),
                    child: Semantics(
                      header: true,
                      child: Text.rich(
                        TextSpan(
                          text: tr('当天阅读 '),
                          children: [
                            TextSpan(
                              text: formatReadingTime(total),
                              style: CNTypography.titleLarge.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                            TextSpan(
                              text: trf(' · {volumesLength} 卷', {
                                'volumesLength': volumes.length,
                              }),
                            ),
                          ],
                        ),
                        style: secondary,
                      ),
                    ),
                  );
                }
                final row = rows[index - 1];
                final title = Text(
                  row.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: row.isSeries ? seriesStyle : volumeStyle,
                );
                return DecoratedBox(
                  decoration: BoxDecoration(
                    border: row.isSeries
                        ? Border(
                            top: BorderSide(
                              color: palette.separator,
                              width: .6,
                            ),
                          )
                        : null,
                  ),
                  child: Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      row.isSeries ? 0 : CNSpace.md,
                      row.isSeries ? CNSpace.sm : CNSpace.xs,
                      0,
                      CNSpace.xs,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: CNSpace.sm,
                      children: [
                        Expanded(
                          flex: 3,
                          child: row.isSeries
                              ? Semantics(header: true, child: title)
                              : title,
                        ),
                        Expanded(
                          child: Text(
                            formatReadingTime(row.milliseconds),
                            textAlign: TextAlign.end,
                            style: row.isSeries ? seriesStyle : secondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    ),
  );
}
