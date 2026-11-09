import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'reading_statistics_store.dart';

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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.seriesId == null
            ? '阅读统计'
            : '${widget.seriesTitle ?? '系列'} · 阅读统计',
      ),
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
                if (summary.total == 0)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 16),
                    child: Text('开始阅读后，时长会记录在这里。已有阅读进度不会换算成阅读时间。'),
                  ),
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
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownButton<ReadingStatisticsPeriod>(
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
                  _TimeBars(buckets: buckets, period: _period),
                if (widget.seriesId == null) ...[
                  const SizedBox(height: 28),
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
                  if (series.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('这段时间还没有系列阅读记录。'),
                    ),
                  if (series.length == 50)
                    const Text('按阅读时间显示前 50 个系列；完整系列统计可从作品详情打开。'),
                ],
                const SizedBox(height: 24),
                Text(
                  '仅统计前台阅读时间；切到后台、菜单或编辑界面时暂停。连续 5 分钟无操作后暂停，翻页或操作后继续。按本机日期统计，每周从周一开始。',
                  style: Theme.of(context).textTheme.bodySmall,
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
  const _TimeBars({required this.buckets, required this.period});
  final List<ReadingTimeBucket> buckets;
  final ReadingStatisticsPeriod period;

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
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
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
