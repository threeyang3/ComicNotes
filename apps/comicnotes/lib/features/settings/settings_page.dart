import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.appPreferences,
    required this.readerPreferences,
    this.onAccounts,
    this.onBangumi,
    this.onBackup,
    this.onNotes,
  });

  final AppPreferencesStore appPreferences;
  final ReaderPreferencesStore readerPreferences;
  final VoidCallback? onAccounts, onBangumi, onBackup, onNotes;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String? _error;
  double? _brightnessDraft;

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
    final app = widget.appPreferences.value;
    final reader = widget.readerPreferences.defaults;
    final palette = CNPalette.of(context);
    return SingleChildScrollView(
      key: const PageStorageKey('settings-scroll'),
      padding: const EdgeInsets.fromLTRB(32, 28, 32, 40),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('设置', style: Theme.of(context).textTheme.displaySmall),
              const SizedBox(height: 8),
              Text(
                '调整漫笺的外观和阅读习惯。',
                style: TextStyle(color: palette.textSecondary, fontSize: 13),
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(
                  _error!,
                  key: const ValueKey('settings-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              _section('通用', CupertinoIcons.gear, [
                _row(
                  '外观',
                  detail: '选择浅色、深色，或跟随系统。',
                  control: _choice<ThemeMode>(
                    'appearance',
                    '外观',
                    app.theme,
                    const {
                      ThemeMode.system: '跟随系统',
                      ThemeMode.light: '浅色',
                      ThemeMode.dark: '深色',
                    },
                    (value) =>
                        _apply(() => widget.appPreferences.setTheme(value)),
                  ),
                ),
                _row(
                  '启动页面',
                  detail: '下次启动漫笺时打开的页面。',
                  control: _choice<AppStartupPage>(
                    'startup',
                    '启动页面',
                    app.startupPage,
                    const {
                      AppStartupPage.home: '主页',
                      AppStartupPage.library: '全部漫画',
                      AppStartupPage.search: '搜索',
                      AppStartupPage.notes: '笔记',
                    },
                    (value) => _apply(
                      () => widget.appPreferences.setStartupPage(value),
                    ),
                  ),
                ),
                _row(
                  '社区标签',
                  detail: '设置作品详情中的社区标签显示方式。',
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
                      () => widget.appPreferences.setCommunityTagVisibility(
                        value,
                      ),
                    ),
                  ),
                ),
              ]),
              _section(
                '默认阅读方式',
                CupertinoIcons.book,
                [
                  _row(
                    '页面适应',
                    control: _choice<String>('fit', '页面适应', reader.fit, const {
                      'page': '整页',
                      'height': '适合高度',
                      'width': '适合宽度',
                    }, (value) => _reader({'fit': value})),
                  ),
                  _row(
                    '翻页方式',
                    control: _choice<String>(
                      'layout',
                      '翻页方式',
                      reader.layout,
                      const {
                        'horizontal': '横向翻页',
                        'vertical': '纵向翻页',
                        'continuous': '连续滚动',
                      },
                      (value) => _reader({'layout': value}),
                    ),
                  ),
                  _row(
                    '阅读方向',
                    control: _choice<String>(
                      'direction',
                      '阅读方向',
                      reader.direction ?? 'document',
                      const {
                        'document': '跟随原作',
                        'rightToLeft': '从右往左',
                        'leftToRight': '从左往右',
                      },
                      (value) => _reader({
                        'direction': value == 'document' ? null : value,
                      }),
                    ),
                  ),
                  _toggle(
                    'double-page',
                    '双页显示',
                    reader.doublePage,
                    (value) => _reader({'doublePage': value}),
                  ),
                  _toggle(
                    'cover-alone',
                    '封面独立显示',
                    reader.coverAlone,
                    (value) => _reader({'coverAlone': value}),
                  ),
                  _toggle(
                    'split-wide',
                    '宽页分半',
                    reader.splitWide,
                    (value) => _reader({'splitWide': value}),
                  ),
                  _toggle(
                    'swap-halves',
                    '交换分半顺序',
                    reader.swapSplitHalves,
                    (value) => _reader({'swapSplitHalves': value}),
                  ),
                  _row(
                    '画面亮度',
                    detail: '只调暗漫画画面，不改变系统亮度。',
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
                ],
                description: '作为没有单独阅读偏好的作品的默认值。已有作品的单独设置会保留。',
              ),
              _section('数据与账号', CupertinoIcons.folder, [
                _action(
                  '来源账号',
                  '管理百度网盘与其他来源。',
                  CupertinoIcons.person_crop_circle,
                  widget.onAccounts,
                ),
                if (widget.onBangumi != null)
                  _action(
                    'Bangumi 账号',
                    '读取个人收藏标签和阅读进度。',
                    CupertinoIcons.book,
                    widget.onBangumi,
                  ),
                _action(
                  '完整资料库备份与恢复',
                  '备份书库、阅读进度、笔记与设置。',
                  CupertinoIcons.arrow_clockwise,
                  widget.onBackup,
                ),
                _action(
                  '笔记与独立备份',
                  '前往笔记工作区，整理、备份或恢复笔记。',
                  CupertinoIcons.square_grid_2x2,
                  widget.onNotes,
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(
    String title,
    IconData icon,
    List<Widget> rows, {
    String? description,
  }) {
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Row(
              children: [
                Icon(icon, size: 17, color: palette.textSecondary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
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
              padding: const EdgeInsets.fromLTRB(4, 9, 4, 0),
              child: Text(
                description,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(String title, {String? detail, required Widget control}) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final label = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (detail != null) ...[
                const SizedBox(height: 4),
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: CNPalette.of(context).textSecondary,
                  ),
                ),
              ],
            ],
          );
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: constraints.maxWidth < 430
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      label,
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerRight, child: control),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: label),
                      const SizedBox(width: 20),
                      control,
                    ],
                  ),
          );
        },
      );

  Widget _choice<T>(
    String id,
    String title,
    T value,
    Map<T, String> options,
    ValueChanged<T> onSelected,
  ) => PopupMenuButton<T>(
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
    String title,
    bool value,
    ValueChanged<bool> onChanged,
  ) => _row(
    title,
    control: Switch.adaptive(
      key: ValueKey('setting-$id'),
      value: value,
      onChanged: onChanged,
    ),
  );

  Widget _action(
    String title,
    String detail,
    IconData icon,
    VoidCallback? onTap,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
    enabled: onTap != null,
    leading: Icon(icon, size: 19),
    title: Text(
      title,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
    ),
    subtitle: Text(
      onTap == null ? '当前不可用' : detail,
      style: const TextStyle(fontSize: 12, height: 1.45),
    ),
    trailing: const Icon(CupertinoIcons.chevron_right, size: 12),
    onTap: onTap,
  );
}
