import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'reading_statistics_store.dart';

PreferredSizeWidget _statisticsAppBar(
  BuildContext context, {
  required String title,
  List<Widget> actions = const [],
}) {
  final label = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
  if (CNCompactWindowToolbar.available && Navigator.canPop(context)) {
    return CNCompactWindowToolbar(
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
    title: const Text('统计说明'),
    content: const Text(
      '仅统计前台阅读时间；切到后台、菜单或编辑界面时暂停。连续 5 分钟无操作后暂停，翻页或操作后继续。'
      '\n\n按本机日期统计，每周从周一开始。已有阅读进度不会换算成阅读时间。'
      '\n\n年度活动可横向滚动；点击日期查看系列与卷册明细。颜色越深，当天阅读越久。'
      '\n\n系列列表按阅读时间显示前 50 项；也可从作品详情打开完整系列统计。',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('知道了'),
      ),
    ],
  ),
);

class ReadingStatisticsPage extends StatefulWidget {
  const ReadingStatisticsPage({
    super.key,
    required this.store,
    this.seriesId,
    this.seriesTitle,
    this.now,
  });

  final ReadingStatisticsStore store;
  final String? seriesId, seriesTitle;
  final DateTime? now;

  @override
  State<ReadingStatisticsPage> createState() => _ReadingStatisticsPageState();
}

class _ReadingStatisticsPageState extends State<ReadingStatisticsPage> {
  ReadingStatisticsPeriod _period = ReadingStatisticsPeriod.week;
  late DateTime _anchor = widget.now ?? DateTime.now();
  late int _activityYear = _anchor.year;

  void _showDay(DateTime day) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _ReadingDayPage(
        store: widget.store,
        day: day,
        seriesId: widget.seriesId,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: _statisticsAppBar(
      context,
      title: widget.seriesId == null
          ? '阅读统计'
          : '${widget.seriesTitle ?? '系列'} · 阅读统计',
      actions: [
        IconButton(
          tooltip: '统计说明',
          style: CNCompactWindowToolbar.available
              ? CNCompactWindowToolbar.buttonStyle(context)
              : IconButton.styleFrom(
                  foregroundColor: CNPalette.of(context).textSecondary,
                ),
          onPressed: () => _showStatisticsHelp(context),
          icon: const Icon(Icons.info_outline, size: 18),
        ),
      ],
    ),
    body: AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final now = widget.now ?? DateTime.now();
        final summary = widget.store.summary(
          now: now,
          seriesId: widget.seriesId,
        );
        final range = _period.range(_anchor);
        final buckets = widget.store.buckets(
          _period,
          _anchor,
          seriesId: widget.seriesId,
        );
        final selectedTotal = buckets.fold(
          0,
          (sum, item) => sum + item.milliseconds,
        );
        final series = widget.seriesId == null
            ? widget.store.seriesTotals(from: range.start, before: range.end)
            : const <ReadingSeriesTime>[];
        final currentStart = _period.range(now).start;
        final canAdvance =
            range.start != null &&
            currentStart != null &&
            range.start!.isBefore(currentStart);
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 750
                        ? 5
                        : constraints.maxWidth >= 450
                        ? 3
                        : 2;
                    final width =
                        (constraints.maxWidth - (columns - 1) * 10) / columns;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final (label, value) in [
                          ('今日', summary.today),
                          ('本周', summary.week),
                          ('本月', summary.month),
                          ('本年', summary.year),
                          ('累计', summary.total),
                        ])
                          SizedBox(
                            width: width,
                            child: _TimeCard(label: label, milliseconds: value),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    CNDropdownButton<ReadingStatisticsPeriod>(
                      value: _period,
                      onChanged: (period) {
                        if (period != null) setState(() => _period = period);
                      },
                      items: [
                        for (final period in ReadingStatisticsPeriod.values)
                          DropdownMenuItem(
                            value: period,
                            child: Text(period.label),
                          ),
                      ],
                    ),
                    if (_period != ReadingStatisticsPeriod.all)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip:
                                '上一${_period == ReadingStatisticsPeriod.week
                                    ? '周'
                                    : _period == ReadingStatisticsPeriod.month
                                    ? '月'
                                    : '年'}',
                            onPressed: () => setState(
                              () => _anchor = _period.move(_anchor, -1),
                            ),
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text(_rangeLabel(range)),
                          IconButton(
                            tooltip:
                                '下一${_period == ReadingStatisticsPeriod.week
                                    ? '周'
                                    : _period == ReadingStatisticsPeriod.month
                                    ? '月'
                                    : '年'}',
                            onPressed: canAdvance
                                ? () => setState(
                                    () => _anchor = _period.move(_anchor, 1),
                                  )
                                : null,
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                    Text(
                      formatReadingTime(selectedTotal),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (selectedTotal == 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text('这段时间没有阅读记录。'),
                  )
                else
                  _TimeBars(
                    buckets: buckets,
                    period: _period,
                    onDaySelected: _showDay,
                    today: now,
                  ),
                if (widget.seriesId == null && series.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(
                    '系列阅读时间',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  for (final item in series)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(formatReadingTime(item.milliseconds)),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ReadingStatisticsPage(
                            store: widget.store,
                            seriesId: item.seriesId,
                            seriesTitle: item.title,
                            now: widget.now,
                          ),
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 20),
                _YearActivity(
                  store: widget.store,
                  year: _activityYear,
                  today: now,
                  seriesId: widget.seriesId,
                  onYearChanged: (year) => setState(() => _activityYear = year),
                  onDaySelected: _showDay,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  String _rangeLabel(({DateTime? start, DateTime? end}) range) {
    final first = range.start!;
    return switch (_period) {
      ReadingStatisticsPeriod.week =>
        '${first.year}/${first.month}/${first.day}—${range.end!.subtract(const Duration(days: 1)).month}/${range.end!.subtract(const Duration(days: 1)).day}',
      ReadingStatisticsPeriod.month => '${first.year} 年 ${first.month} 月',
      ReadingStatisticsPeriod.year => '${first.year} 年',
      ReadingStatisticsPeriod.all => '全部记录',
    };
  }
}

class _TimeCard extends StatelessWidget {
  const _TimeCard({required this.label, required this.milliseconds});
  final String label;
  final int milliseconds;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Text(
            formatReadingTime(milliseconds),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
      ),
    ),
  );
}

class _TimeBars extends StatelessWidget {
  const _TimeBars({
    required this.buckets,
    required this.period,
    required this.today,
    required this.onDaySelected,
  });
  final List<ReadingTimeBucket> buckets;
  final ReadingStatisticsPeriod period;
  final DateTime today;
  final ValueChanged<DateTime> onDaySelected;

  @override
  Widget build(BuildContext context) {
    final maximum = buckets.fold(
      1,
      (value, bucket) => math.max(value, bucket.milliseconds),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(constraints.maxWidth, buckets.length * 32.0);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: 180,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final bucket in buckets)
                  Expanded(
                    child: Tooltip(
                      message:
                          '${bucket.key} · ${formatReadingTime(bucket.milliseconds)}',
                      child: Semantics(
                        label:
                            '${bucket.key}，阅读${formatReadingTime(bucket.milliseconds)}',
                        child: InkWell(
                          key: ValueKey('statistics-bar-${bucket.key}'),
                          onTap:
                              bucket.key.length == 10 &&
                                  bucket.key.compareTo(
                                        readingLocalDay(today),
                                      ) <=
                                      0
                              ? () => onDaySelected(DateTime.parse(bucket.key))
                              : null,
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
                                      ? Theme.of(
                                          context,
                                        ).colorScheme.surfaceContainerHighest
                                      : Theme.of(context).colorScheme.primary,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                period == ReadingStatisticsPeriod.all
                                    ? bucket.key
                                    : bucket.key.substring(
                                        bucket.key.length - 2,
                                      ),
                                style: Theme.of(context).textTheme.labelSmall,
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
  });

  final ReadingStatisticsStore store;
  final int year;
  final DateTime today;
  final String? seriesId;
  final ValueChanged<int> onYearChanged;
  final ValueChanged<DateTime> onDaySelected;

  @override
  Widget build(BuildContext context) {
    final days = store.dailyBuckets(year, seriesId: seriesId);
    final maximum = days.fold(
      1,
      (value, day) => math.max(value, day.milliseconds),
    );
    final offset = DateTime(year).weekday - 1;
    final columns = (days.length + offset + 6) ~/ 7;
    final todayKey = readingLocalDay(today);
    final colors = Theme.of(context).colorScheme;
    Color color(int value) => value == 0
        ? colors.surfaceContainerHighest
        : colors.primary.withValues(
            alpha: (value / maximum * 4).ceil().clamp(1, 4) / 4,
          );
    const step = 22.0;
    return Column(
      key: const ValueKey('reading-year-activity'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('年度阅读活动', style: Theme.of(context).textTheme.titleMedium),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '上一活动年',
                  onPressed: () => onYearChanged(year - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('$year 年'),
                IconButton(
                  tooltip: '下一活动年',
                  onPressed: year < today.year
                      ? () => onYearChanged(year + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        ),
        SingleChildScrollView(
          key: const ValueKey('reading-activity-scroll'),
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  const SizedBox(width: 30, height: step),
                  for (final weekday in ['一', '二', '三', '四', '五', '六', '日'])
                    SizedBox(
                      width: 30,
                      height: step,
                      child: Text(
                        weekday,
                        style: Theme.of(context).textTheme.labelSmall,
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
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                    for (var row = 0; row < 7; row++)
                      if (column * 7 + row - offset < 0 ||
                          column * 7 + row - offset >= days.length)
                        const SizedBox(width: step, height: step)
                      else
                        Builder(
                          builder: (context) {
                            final day = days[column * 7 + row - offset];
                            final enabled = day.key.compareTo(todayKey) <= 0;
                            final label =
                                '${day.key}，阅读${formatReadingTime(day.milliseconds)}';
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
                                    borderRadius: BorderRadius.circular(3),
                                    child: Container(
                                      width: step - 3,
                                      height: step - 3,
                                      decoration: BoxDecoration(
                                        color: enabled
                                            ? color(day.milliseconds)
                                            : colors.surfaceContainerLowest,
                                        borderRadius: BorderRadius.circular(3),
                                        border: day.key == todayKey
                                            ? Border.all(
                                                color: colors.primary,
                                                width: 2,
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
            message: '颜色越深，阅读越久；点击日期查看明细',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('少', style: Theme.of(context).textTheme.labelSmall),
                for (var level = 0; level <= 4; level++)
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: level == 0
                          ? colors.surfaceContainerHighest
                          : colors.primary.withValues(alpha: level / 4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                const SizedBox(width: 4),
                Text('多', style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
        ),
      ],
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

class _ReadingDayPage extends StatelessWidget {
  const _ReadingDayPage({
    required this.store,
    required this.day,
    this.seriesId,
  });
  final ReadingStatisticsStore store;
  final DateTime day;
  final String? seriesId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: _statisticsAppBar(context, title: '${readingLocalDay(day)} · 阅读明细'),
    body: AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final volumes = store.volumesForDay(day, seriesId: seriesId);
        if (volumes.isEmpty) return const Center(child: Text('这一天没有阅读记录。'));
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
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(
                      '当天阅读 ${formatReadingTime(total)} · ${volumes.length} 卷',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  );
                }
                final row = rows[index - 1];
                return ListTile(
                  contentPadding: EdgeInsets.only(left: row.isSeries ? 0 : 16),
                  title: Text(
                    row.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: row.isSeries
                        ? Theme.of(context).textTheme.titleMedium
                        : null,
                  ),
                  trailing: Text(formatReadingTime(row.milliseconds)),
                );
              },
            ),
          ),
        );
      },
    ),
  );
}
