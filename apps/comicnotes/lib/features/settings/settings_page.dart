import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';

import '../accounts/cloud_provider_mark.dart';
import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';
import 'settings_category.dart';
import 'settings_status.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.appPreferences,
    required this.readerPreferences,
    this.onAccounts,
    this.onBangumi,
    this.onReadingSync,
    this.onBaiduUpload,
    this.onNutstoreSync,
    this.onAgentSettings,
    this.onLocalStorage,
    this.onFileAssociations,
    this.onBackup,
    this.onNotes,
    this.readStatuses,
    this.statusChanges,
    this.initialCategory = SettingsCategory.general,
  });

  final AppPreferencesStore appPreferences;
  final ReaderPreferencesStore readerPreferences;
  final VoidCallback? onAccounts, onBangumi, onBackup, onNotes, onReadingSync;
  final VoidCallback? onBaiduUpload, onNutstoreSync, onAgentSettings;
  final VoidCallback? onLocalStorage;
  final VoidCallback? onFileAssociations;
  final ReadSettingsStatuses? readStatuses;
  final Listenable? statusChanges;
  final SettingsCategory initialCategory;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: SettingsCategory.values.length,
    initialIndex: widget.initialCategory.index,
    vsync: this,
  );
  String? _error;
  double? _brightnessDraft;

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCategory != oldWidget.initialCategory) {
      _tabs.index = widget.initialCategory.index;
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _apply(VoidCallback save) {
    try {
      save();
      setState(() => _error = null);
    } catch (_) {
      setState(() => _error = '设置未能保存。请检查本机存储权限后重试。');
    }
  }

  void _reader(Map<String, Object?> changes) => _apply(
    () => widget.readerPreferences.setDefaults(
      ReaderPreferences.fromJson({
        ...widget.readerPreferences.defaults.toJson(),
        ...changes,
      }),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('设置', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 12),
              TabBar(
                controller: _tabs,
                labelColor: palette.accent,
                unselectedLabelColor: palette.textSecondary,
                indicatorColor: palette.accent,
                dividerColor: palette.separator,
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                tabs: const [
                  Tab(icon: Icon(CupertinoIcons.gear, size: 19), text: '通用'),
                  Tab(icon: Icon(CupertinoIcons.book, size: 19), text: '阅读'),
                  Tab(
                    icon: Icon(CupertinoIcons.person_crop_circle, size: 19),
                    text: '账号',
                  ),
                  Tab(icon: Icon(CupertinoIcons.tray, size: 19), text: '数据'),
                ],
              ),
              Expanded(
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _tabs,
                    widget.appPreferences,
                    widget.readerPreferences,
                  ]),
                  builder: (context, _) {
                    final category = SettingsCategory.values[_tabs.index];
                    return SingleChildScrollView(
                      key: PageStorageKey(category),
                      padding: const EdgeInsets.only(top: 20, bottom: 28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: [
                          if (_error != null)
                            Text(
                              _error!,
                              key: const ValueKey('settings-error'),
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ...switch (category) {
                            SettingsCategory.general => _generalSections(
                              widget.appPreferences.value,
                            ),
                            SettingsCategory.reading => _readingSections(
                              widget.readerPreferences.defaults,
                            ),
                            SettingsCategory.accounts ||
                            SettingsCategory.data => [
                              _statusSections(category),
                            ],
                          },
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _generalSections(AppPreferences app) => [
    _section('外观与启动', [
      _row(
        '外观',
        icon: CupertinoIcons.circle_lefthalf_fill,
        control: _choice<ThemeMode>(
          'appearance',
          '外观',
          app.theme,
          const {
            ThemeMode.system: '跟随系统',
            ThemeMode.light: '浅色',
            ThemeMode.dark: '深色',
          },
          (value) => _apply(() => widget.appPreferences.setTheme(value)),
        ),
      ),
      _row(
        '启动页面',
        icon: CupertinoIcons.house,
        control: _choice<AppStartupPage>(
          'startup',
          '启动页面',
          app.startupPage,
          const {
            AppStartupPage.home: '主页',
            AppStartupPage.library: '全部漫画',
            AppStartupPage.lastRead: '上次阅读',
            AppStartupPage.search: '搜索',
            AppStartupPage.notes: '笔记',
          },
          (value) => _apply(() => widget.appPreferences.setStartupPage(value)),
        ),
      ),
    ], description: '启动页面在下次打开漫笺时生效。'),
    if (widget.onFileAssociations != null)
      _section('系统集成', [
        _row(
          '漫画文件的默认打开方式',
          icon: CupertinoIcons.doc,
          control: TextButton(
            onPressed: widget.onFileAssociations,
            child: const Text('设置…'),
          ),
        ),
      ]),
    _section('书库与作品', [
      _row(
        '默认封面尺寸',
        icon: CupertinoIcons.photo,
        control: _choice<double>(
          'library-cover-width',
          '默认封面尺寸',
          app.libraryCoverWidth,
          {128: '小', 160: '中', 200: '大', 240: '特大'},
          (value) =>
              _apply(() => widget.appPreferences.setLibraryCoverWidth(value)),
        ),
      ),
      _toggle(
        'cover-publication-status',
        CupertinoIcons.tag,
        '封面连载状态',
        app.showPublicationStatusOnCovers,
        (value) => _apply(
          () => widget.appPreferences.setShowPublicationStatusOnCovers(value),
        ),
      ),
      _row(
        '作品阅读状况',
        icon: CupertinoIcons.book,
        control: _choice<SeriesReadingStatusSource>(
          'series-reading-status-source',
          '作品阅读状况',
          app.seriesReadingStatusSource,
          const {
            SeriesReadingStatusSource.local: '漫笺阅读记录',
            SeriesReadingStatusSource.bangumi: 'Bangumi 收藏',
          },
          (value) => _apply(
            () => widget.appPreferences.setSeriesReadingStatusSource(value),
          ),
        ),
      ),
      _row(
        '社区标签',
        icon: CupertinoIcons.tag,
        control: _choice<CommunityTagVisibility>(
          'community-tag-visibility',
          '社区标签',
          app.communityTagVisibility,
          const {
            CommunityTagVisibility.automatic: '自动（有个人标签时隐藏）',
            CommunityTagVisibility.alwaysShow: '始终显示',
            CommunityTagVisibility.alwaysHide: '始终隐藏',
          },
          (value) => _apply(
            () => widget.appPreferences.setCommunityTagVisibility(value),
          ),
        ),
      ),
    ], description: '主页和书库共用封面尺寸，修改后立即生效并在下次启动时保留。'),
    _section('系列详情', [
      _row(
        '每页卷册数',
        icon: CupertinoIcons.number,
        control: _choice<int>(
          'series-page-size',
          '每页卷册数',
          app.seriesVolumesPerPage,
          {
            for (final value in AppPreferences.seriesPageSizes)
              value: '$value 卷',
          },
          (value) => _apply(
            () => widget.appPreferences.setSeriesVolumesPerPage(value),
          ),
        ),
      ),
      _row(
        '卷册布局',
        icon: CupertinoIcons.square_grid_2x2,
        control: _choice<SeriesVolumeLayout>(
          'series-volume-layout',
          '卷册布局',
          app.seriesVolumeLayout,
          {for (final value in SeriesVolumeLayout.values) value: value.label},
          (value) =>
              _apply(() => widget.appPreferences.setSeriesVolumeLayout(value)),
        ),
      ),
      _row(
        '作品简介',
        icon: CupertinoIcons.doc_text,
        control: _choice<SeriesInfoPosition>(
          'series-description-position',
          '作品简介位置',
          app.seriesDescriptionPosition,
          {for (final value in SeriesInfoPosition.values) value: value.label},
          (value) => _apply(
            () => widget.appPreferences.setSeriesDescriptionPosition(value),
          ),
        ),
      ),
      _row(
        '资源概览',
        icon: CupertinoIcons.square_stack,
        control: _choice<SeriesInfoPosition>(
          'series-resource-overview-position',
          '资源概览位置',
          app.seriesResourceOverviewPosition,
          {for (final value in SeriesInfoPosition.values) value: value.label},
          (value) => _apply(
            () =>
                widget.appPreferences.setSeriesResourceOverviewPosition(value),
          ),
        ),
      ),
    ], description: '按卷号排序时，同卷的相邻版本尽量放在同一页；双列卡片在窄窗口自动变为单列。'),
  ];

  List<Widget> _readingSections(ReaderPreferences reader) => [
    _section('默认阅读方式', [
      _row(
        '页面适应',
        icon: CupertinoIcons.arrow_up_left_arrow_down_right,
        control: _choice<String>('fit', '页面适应', reader.fit, const {
          'page': '整页',
          'height': '适合高度',
          'width': '适合宽度',
        }, (value) => _reader({'fit': value})),
      ),
      _row(
        '翻页方式',
        icon: CupertinoIcons.doc_on_doc,
        control: _choice<String>('layout', '翻页方式', reader.layout, const {
          'horizontal': '横向翻页',
          'vertical': '纵向翻页',
          'continuous': '连续滚动',
        }, (value) => _reader({'layout': value})),
      ),
      _row(
        '翻页特效',
        icon: CupertinoIcons.layers,
        control: _choice<String>(
          'turn-effect',
          '翻页特效',
          reader.turnEffect,
          const {'slide': '滑动', 'curl': '仿真翻页', 'fade': '淡入淡出', 'none': '无特效'},
          (value) => _reader({'turnEffect': value}),
        ),
      ),
      _row(
        '阅读方向',
        icon: CupertinoIcons.arrow_left_right,
        control: _choice<String>(
          'direction',
          '阅读方向',
          reader.direction ?? 'document',
          const {
            'document': '跟随原作',
            'rightToLeft': '从右往左',
            'leftToRight': '从左往右',
          },
          (value) => _reader({'direction': value == 'document' ? null : value}),
        ),
      ),
    ]),
    _section('页面显示', [
      _toggle(
        'double-page',
        CupertinoIcons.book,
        '双页显示',
        reader.doublePage,
        (value) => _reader({'doublePage': value}),
      ),
      _toggle(
        'cover-alone',
        CupertinoIcons.book_fill,
        '封面独立显示',
        reader.coverAlone,
        (value) => _reader({'coverAlone': value}),
      ),
      _toggle(
        'split-wide',
        Icons.vertical_split_outlined,
        '宽页分半',
        reader.splitWide,
        (value) => _reader({'splitWide': value}),
      ),
      _toggle(
        'swap-halves',
        CupertinoIcons.arrow_right_arrow_left,
        '交换分半顺序',
        reader.swapSplitHalves,
        (value) => _reader({'swapSplitHalves': value}),
      ),
      _row(
        '画面亮度',
        icon: CupertinoIcons.sun_max,
        control: SizedBox(
          width: 220,
          child: Row(
            children: [
              Expanded(
                child: Slider(
                  key: const ValueKey('setting-brightness'),
                  min: .2,
                  max: 1,
                  value: _brightnessDraft ?? reader.brightness,
                  label:
                      '${((_brightnessDraft ?? reader.brightness) * 100).round()}%',
                  onChanged: (value) =>
                      setState(() => _brightnessDraft = value),
                  onChangeEnd: (value) {
                    _reader({'brightness': value});
                    setState(() => _brightnessDraft = null);
                  },
                ),
              ),
              SizedBox(
                width: 40,
                child: Text(
                  '${((_brightnessDraft ?? reader.brightness) * 100).round()}%',
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    ], description: '默认值用于未单独设置阅读偏好的作品。'),
  ];

  Widget _statusSections(SettingsCategory category) {
    Widget sections() {
      final statuses =
          widget.readStatuses?.call() ?? const <String, List<SettingsStatus>>{};
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: category == SettingsCategory.accounts
            ? _accountSections(statuses)
            : _dataSections(statuses),
      );
    }

    final changes = widget.statusChanges;
    return changes == null
        ? sections()
        : ListenableBuilder(listenable: changes, builder: (_, _) => sections());
  }

  List<Widget> _accountSections(Map<String, List<SettingsStatus>> statuses) => [
    _section('连接服务', [
      _action(
        CupertinoIcons.cloud,
        '网盘账号',
        '连接网盘，在「网盘来源」浏览漫画。',
        '管理网盘账号…',
        widget.onAccounts,
        statuses: statuses['accounts'],
      ),
      if (widget.onBangumi != null)
        _action(
          CupertinoIcons.star,
          'Bangumi 账号',
          '查看收藏、个人标签和追读进度。',
          '管理 Bangumi…',
          widget.onBangumi,
          statuses: statuses['bangumi'],
        ),
    ]),
  ];

  List<Widget> _dataSections(Map<String, List<SettingsStatus>> statuses) => [
    if (widget.onNutstoreSync != null || widget.onReadingSync != null)
      _section('同步与迁移', [
        if (widget.onNutstoreSync != null)
          _action(
            CupertinoIcons.arrow_2_circlepath,
            '坚果云同步',
            '同步书库、进度、笔记和来源配置。',
            '管理坚果云同步…',
            widget.onNutstoreSync,
            statuses: statuses['nutstoreSync'],
          ),
        if (widget.onReadingSync != null)
          _action(
            CupertinoIcons.cloud_download,
            'iCloud 旧版同步',
            '读取旧版书库和阅读进度。',
            '查看 iCloud 旧记录…',
            widget.onReadingSync,
            statuses: statuses['readingSync'],
          ),
      ]),
    if (widget.onBaiduUpload != null || widget.onLocalStorage != null)
      _section('文件与存储', [
        if (widget.onBaiduUpload != null)
          _action(
            CupertinoIcons.cloud_upload,
            '百度网盘上传',
            '设置上传目录，查看任务。',
            '管理上传…',
            widget.onBaiduUpload,
          ),
        if (widget.onLocalStorage != null)
          _action(
            CupertinoIcons.tray,
            '空间占用与缓存',
            '查看本机占用，清理缓存。',
            '管理存储…',
            widget.onLocalStorage,
          ),
      ]),
    _section('备份与恢复', [
      _action(
        CupertinoIcons.archivebox,
        '完整资料库',
        '备份书库、进度、笔记和设置。',
        '备份与恢复…',
        widget.onBackup,
      ),
      _action(
        CupertinoIcons.doc_text,
        '笔记独立备份',
        '备份笔记及其附件。',
        '前往笔记…',
        widget.onNotes,
      ),
    ]),
    if (widget.onAgentSettings != null)
      _section('自动化', [
        _action(
          CupertinoIcons.command,
          'Agent 接入',
          '允许本机客户端查询和整理书库。',
          '管理 Agent 接入…',
          widget.onAgentSettings,
        ),
      ]),
  ];

  Widget _section(String title, List<Widget> rows, {String? description}) {
    final palette = CNPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 7),
          child: Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
        Material(
          color: palette.surfaceElevated,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: palette.separator, width: .5),
          ),
          child: Column(
            children: [
              for (var index = 0; index < rows.length; index++) ...[
                if (index > 0)
                  const Divider(height: 1, indent: 16, endIndent: 16),
                rows[index],
              ],
            ],
          ),
        ),
        if (description != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
            child: Text(
              description,
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
          ),
      ],
    );
  }

  Widget _row(
    String title, {
    required IconData icon,
    required Widget control,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          SizedBox(
            width: 22,
            child: Icon(
              icon,
              size: 17,
              color: CNPalette.of(context).textSecondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 10),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * .55),
            child: control,
          ),
        ],
      ),
    ),
  );

  Widget _choice<T>(
    String id,
    String title,
    T value,
    Map<T, String> options,
    ValueChanged<T> onSelected,
  ) => CNPopupMenuButton<T>(
    key: ValueKey('setting-$id'),
    tooltip: title,
    onSelected: onSelected,
    itemBuilder: (_) => [
      for (final option in options.entries)
        CNCheckedMenuItem(
          value: option.key,
          checked: option.key == value,
          child: Text(option.value),
        ),
    ],
    child: Container(
      width: 190,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(options[value]!, style: const TextStyle(fontSize: 13)),
          ),
          const Icon(CupertinoIcons.chevron_down, size: 11),
        ],
      ),
    ),
  );

  Widget _toggle(
    String id,
    IconData icon,
    String title,
    bool value,
    ValueChanged<bool> onChanged,
  ) => _row(
    title,
    icon: icon,
    control: Switch.adaptive(
      key: ValueKey('setting-$id'),
      value: value,
      onChanged: onChanged,
    ),
  );

  Widget _action(
    IconData icon,
    String title,
    String detail,
    String action,
    VoidCallback? onTap, {
    List<SettingsStatus>? statuses,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final narrow = constraints.maxWidth < 430;
      final showSummary = statuses != null && statuses.isNotEmpty;
      final inlineStatus =
          showSummary &&
              statuses.length == 1 &&
              statuses.single.label == null &&
              statuses.single.details.isEmpty
          ? statuses.single
          : null;
      final leading = SizedBox(
        width: 22,
        child: Icon(icon, size: showSummary ? 21 : 17),
      );
      final titleText = Text(
        title,
        style: TextStyle(
          fontSize: showSummary ? 16 : 13,
          fontWeight: showSummary ? FontWeight.w600 : FontWeight.w500,
        ),
      );
      final inlineNames = inlineStatus?.accountNames ?? const <String>[];
      final trailing = onTap == null
          ? null
          : narrow
          ? Tooltip(
              message: action,
              child: const Icon(CupertinoIcons.chevron_right, size: 12),
            )
          : Text(
              action,
              style: TextStyle(
                color: CNPalette.of(context).accent,
                fontSize: showSummary ? 14 : 12,
                fontWeight: FontWeight.w500,
              ),
            );
      return ListTile(
        dense: !showSummary,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: showSummary ? 10 : 5,
        ),
        horizontalTitleGap: 12,
        minLeadingWidth: 22,
        leading: showSummary ? null : leading,
        enabled: onTap != null,
        title: showSummary
            ? Row(
                spacing: 12,
                children: [
                  leading,
                  Expanded(
                    child: _SettingsAccountIdentity(
                      title: titleText,
                      names: inlineNames,
                    ),
                  ),
                  if (inlineStatus != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth / 3,
                      ),
                      child: _SettingsStatusBadge(status: inlineStatus),
                    ),
                  ?trailing,
                ],
              )
            : titleText,
        subtitle: showSummary
            ? inlineStatus == null
                  ? _SettingsStatusSummary(statuses: statuses)
                  : null
            : Text(
                onTap == null ? '当前不可用' : detail,
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
        trailing: showSummary ? null : trailing,
        onTap: onTap,
      );
    },
  );
}

class _SettingsStatusSummary extends StatelessWidget {
  const _SettingsStatusSummary({required this.statuses});
  final List<SettingsStatus> statuses;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < statuses.length; index++) ...[
          if (index > 0) const Divider(height: 1),
          _SettingsStatusItem(status: statuses[index]),
        ],
      ],
    ),
  );
}

class _SettingsStatusItem extends StatelessWidget {
  const _SettingsStatusItem({required this.status});
  final SettingsStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: status.providerId == null ? 28 : 46,
          ),
          child: Row(
            spacing: 10,
            children: [
              if (status.providerId case final id?)
                CloudProviderMark(providerId: id, size: 26),
              if (status.label case final label?)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: status.accountNames.isEmpty ? 0 : 6,
                    ),
                    child: _SettingsAccountIdentity(
                      title: Text(
                        label,
                        style: TextStyle(
                          fontSize: 16,
                          color: palette.textPrimary,
                        ),
                      ),
                      names: status.accountNames,
                    ),
                  ),
                )
              else
                const Spacer(),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: _SettingsStatusBadge(status: status),
                ),
              ),
            ],
          ),
        ),
        for (final detail in status.details)
          Text(
            detail,
            style: TextStyle(
              fontSize: 14,
              height: 1.35,
              color: palette.textSecondary,
            ),
          ),
      ],
    );
  }
}

class _SettingsAccountIdentity extends StatelessWidget {
  const _SettingsAccountIdentity({required this.title, required this.names});
  final Widget title;
  final List<String> names;

  @override
  Widget build(BuildContext context) => names.isEmpty
      ? title
      : Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            title,
            Text(
              names.join('\n'),
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: CNPalette.of(context).textSecondary,
              ),
            ),
          ],
        );
}

class _SettingsStatusBadge extends StatelessWidget {
  const _SettingsStatusBadge({required this.status});
  final SettingsStatus status;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final (icon, color) = switch (status.tone) {
      SettingsStatusTone.good => (
        CupertinoIcons.checkmark_circle_fill,
        palette.dark ? const Color(0xFF80D8A1) : const Color(0xFF217548),
      ),
      SettingsStatusTone.caution => (
        CupertinoIcons.exclamationmark_circle_fill,
        palette.dark ? const Color(0xFFFFC174) : const Color(0xFF8C4F13),
      ),
      SettingsStatusTone.busy => (CupertinoIcons.clock, palette.accent),
      SettingsStatusTone.neutral => (
        CupertinoIcons.minus_circle,
        palette.textSecondary,
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: 6,
      children: [
        ExcludeSemantics(child: Icon(icon, size: 16, color: color)),
        Flexible(
          child: Text(
            status.text,
            textAlign: TextAlign.end,
            style: TextStyle(fontSize: 15, color: color),
          ),
        ),
      ],
    );
  }
}
