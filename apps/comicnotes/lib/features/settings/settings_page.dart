import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';
import 'settings_catalog.dart';
import 'settings_category.dart';
import 'settings_status.dart';
import 'settings_status_card.dart';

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
    this.onNutstoreSyncNow,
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
  final VoidCallback? onBaiduUpload,
      onNutstoreSync,
      onNutstoreSyncNow,
      onAgentSettings,
      onLocalStorage;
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
    animationDuration: Duration.zero,
    vsync: this,
  );
  final _search = TextEditingController();
  String? _error;
  double? _brightnessDraft;
  SettingsMutations get settings =>
      SettingsMutations(widget.appPreferences, widget.readerPreferences);
  Map<String, VoidCallback?> get actions => {
    'accounts': widget.onAccounts,
    'bangumi': widget.onBangumi,
    'readingSync': widget.onReadingSync,
    'baiduUpload': widget.onBaiduUpload,
    'nutstoreSync': widget.onNutstoreSync,
    'nutstoreSyncNow': widget.onNutstoreSyncNow,
    'agentSettings': widget.onAgentSettings,
    'localStorage': widget.onLocalStorage,
    'fileAssociations': widget.onFileAssociations,
    'backup': widget.onBackup,
    'notes': widget.onNotes,
  };

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory) {
      _tabs.index = widget.initialCategory.index;
      _search.clear();
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  void _change(String key, Object? value) {
    try {
      settings.change(key, value);
      setState(() => _error = null);
    } catch (_) {
      setState(() => _error = '设置未能保存。请检查本机存储权限后重试。');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // External AppKit edits, reader edits and account changes update this page.
    listenable: Listenable.merge([
      widget.appPreferences,
      widget.readerPreferences,
      _tabs,
      ?widget.statusChanges,
    ]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 560;
        final query = _search.text.trim().toLowerCase();
        final category = SettingsCategory.values[_tabs.index];
        final macOS = Theme.of(context).platform == TargetPlatform.macOS;
        final statuses =
            widget.readStatuses?.call() ??
            const <String, List<SettingsStatus>>{};
        final visible = <(SettingsSection, List<SettingsItem>)>[];
        for (final section in settingsSections) {
          if (query.isEmpty && section.category != category) continue;
          final items = section.items.where((item) {
            if (!item.available || (item.id == 'liquidGlass' && !macOS)) {
              return false;
            }
            if (item.control == SettingsControl.action &&
                actions[item.id] == null &&
                !const {
                  'accounts',
                  'backup',
                  'notes',
                  'nutstoreSyncNow',
                }.contains(item.id)) {
              return false;
            }
            return query.isEmpty ||
                [
                  section.title,
                  section.description,
                  item.title,
                  item.detail,
                  ...item.options.values,
                ].join(' ').toLowerCase().contains(query);
          }).toList();
          if (items.isNotEmpty ||
              (section.id == 'system' &&
                  (query.isEmpty ||
                      section.description.toLowerCase().contains(query)))) {
            visible.add((section, items));
          }
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 12 : 24,
            20,
            compact ? 12 : 24,
            0,
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('设置', style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 4),
                  Text(
                    '立即保存 · 原生窗口与应用内共用同一份设置',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _search,
                    key: const ValueKey('settings-search'),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: '搜索外观、阅读、账号或数据设置',
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除设置搜索',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(_search.clear),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TabBar(
                    controller: _tabs,
                    onTap: (_) {
                      if (_search.text.isNotEmpty) setState(_search.clear);
                    },
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    tabs: [
                      for (final value in SettingsCategory.values)
                        Tab(
                          icon: Icon(_categoryIcon(value), size: 18),
                          text: settingsCategoryLabel(value),
                        ),
                    ],
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _error!,
                        key: const ValueKey('settings-error'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      key: PageStorageKey(
                        'settings-${query.isEmpty ? category.name : 'search'}',
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (visible.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Text('没有匹配的设置。尝试“亮度”“网盘”或“同步”。'),
                            ),
                          for (final (section, items) in visible)
                            _section(
                              section,
                              items,
                              statuses,
                              searching: query.isNotEmpty,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _section(
    SettingsSection section,
    List<SettingsItem> items,
    Map<String, List<SettingsStatus>> statuses, {
    required bool searching,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            searching
                ? '${settingsCategoryLabel(section.category)} · ${section.title}'
                : section.title,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 14, endIndent: 14),
                _item(items[i], statuses[items[i].id]),
              ],
              if (section.id == 'system') _systemStatus(),
            ],
          ),
        ),
        if (section.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              section.description,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    ),
  );

  Widget _systemStatus() {
    final media = MediaQuery.of(context);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            Chip(
              label: Text(
                '系统外观：${media.platformBrightness == Brightness.dark ? '深色' : '浅色'}',
              ),
            ),
            Chip(
              label: Text('减少动态效果：${media.disableAnimations ? '开启' : '关闭'}'),
            ),
            Chip(label: Text('高对比度：${media.highContrast ? '开启' : '关闭'}')),
          ],
        ),
      ),
    );
  }

  Widget _item(SettingsItem item, List<SettingsStatus>? statuses) {
    if (item.control == SettingsControl.action) {
      final callback = actions[item.id];
      final inline =
          statuses?.length == 1 &&
              statuses!.single.label == null &&
              statuses.single.details.isEmpty
          ? statuses.single
          : null;
      return LayoutBuilder(
        builder: (context, bounds) => ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          enabled: callback != null,
          onTap: callback,
          leading: Icon(_symbol(item.symbol), size: 21),
          title: Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                item.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (inline?.accountNames.isNotEmpty == true)
                Text(
                  inline!.accountNames.join('\n'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
          subtitle: statuses?.isNotEmpty == true
              ? SettingsStatusCard(
                  statuses: statuses!,
                  showNames: inline == null,
                )
              : Text(callback == null ? '当前不可用' : item.detail),
          trailing: callback == null
              ? null
              : bounds.maxWidth < 430
              ? Tooltip(
                  message: item.button,
                  child: const Icon(Icons.chevron_right),
                )
              : Text(
                  item.button,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontSize: 12,
                  ),
                ),
        ),
      );
    }
    final value = settings.value(item.id);
    final Widget control;
    switch (item.control) {
      case SettingsControl.choice:
        control = CNPopupMenuButton<String>(
          key: ValueKey('setting-${_legacyKey(item.id)}'),
          tooltip: item.title,
          onSelected: (selected) => _change(item.id, selected),
          itemBuilder: (_) => [
            for (final option in item.options.entries)
              CNCheckedMenuItem(
                value: option.key,
                checked: option.key == value,
                child: item.id == 'skin'
                    ? Row(
                        spacing: 8,
                        children: [
                          _SkinPreview(
                            skin: CNSkin.values.byName(option.key),
                            compact: true,
                          ),
                          Text(option.value),
                        ],
                      )
                    : Text(option.value),
              ),
          ],
          child: Container(
            width: 210,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              children: [
                Expanded(child: Text(item.options[value] ?? '未设置')),
                const Icon(Icons.unfold_more, size: 16),
              ],
            ),
          ),
        );
      case SettingsControl.toggle:
        control = Switch.adaptive(
          key: ValueKey('setting-${_legacyKey(item.id)}'),
          value: value == true,
          onChanged: (selected) => _change(item.id, selected),
        );
      case SettingsControl.slider:
        final current = _brightnessDraft ?? (value as num).toDouble();
        control = SizedBox(
          width: 240,
          child: Row(
            children: [
              Expanded(
                child: Slider(
                  key: const ValueKey('setting-brightness'),
                  min: .2,
                  max: 1,
                  value: current,
                  label: '${(current * 100).round()}%',
                  onChanged: (draft) =>
                      setState(() => _brightnessDraft = draft),
                  onChangeEnd: (next) {
                    _change(item.id, next);
                    setState(() => _brightnessDraft = null);
                  },
                ),
              ),
              SizedBox(
                width: 42,
                child: Text(
                  '${(current * 100).round()}%',
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        );
      case SettingsControl.action:
        throw StateError('Action rendered above');
    }
    final label = Row(
      children: [
        Icon(_symbol(item.symbol), size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: item.detail.isEmpty
              ? Text(item.title)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(item.title),
                    Text(
                      item.detail,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final Widget? preview = item.id == 'skin'
              ? _SkinPreview(skin: CNSkin.values.byName(value as String))
              : libraryVisualSettings.contains(item.id)
              ? _LibrarySettingPreview(item.id, value)
              : null;
          if (preview != null && bounds.maxWidth >= 450) {
            return Row(
              spacing: 12,
              children: [
                Expanded(child: label),
                Flexible(child: control),
                preview,
              ],
            );
          }
          final setting =
              bounds.maxWidth < 380 && item.control != SettingsControl.toggle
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
                    const SizedBox(width: 12),
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: control,
                      ),
                    ),
                  ],
                );
          if (preview == null) return setting;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              setting,
              Align(alignment: Alignment.centerRight, child: preview),
            ],
          );
        },
      ),
    );
  }

  IconData _categoryIcon(SettingsCategory category) => switch (category) {
    SettingsCategory.general => Icons.settings_outlined,
    SettingsCategory.reading => Icons.menu_book_outlined,
    SettingsCategory.accounts => Icons.person_outline,
    SettingsCategory.data => Icons.storage_outlined,
  };
  IconData _symbol(String symbol) => switch (symbol) {
    'cloud' || 'icloud' => Icons.cloud_outlined,
    'icloud.and.arrow.up' => Icons.cloud_upload_outlined,
    'externaldrive' => Icons.storage_outlined,
    'circle.lefthalf.filled' => Icons.contrast,
    'rectangle.on.rectangle' => CupertinoIcons.rectangle_on_rectangle,
    'sidebar.left' => CupertinoIcons.sidebar_left,
    'timer' => Icons.timer_outlined,
    'house' => Icons.home_outlined,
    'star' => Icons.star_border,
    'tag' => Icons.label_outline,
    'textformat' => Icons.title,
    'chart.bar' => Icons.bar_chart,
    'archivebox' => Icons.archive_outlined,
    'sun.max' => Icons.brightness_6_outlined,
    'command' => Icons.terminal,
    'arrow.triangle.2.circlepath' => Icons.sync,
    'arrow.clockwise' => Icons.refresh,
    'book' || 'book.closed' => Icons.menu_book_outlined,
    _ => Icons.tune,
  };
  String _legacyKey(String id) =>
      const {
        'startupPage': 'startup',
        'libraryCoverWidth': 'library-cover-width',
        'homeCoverWidth': 'home-cover-width',
        'showHomeComicTitles': 'home-comic-titles',
        'homeProgressStyle': 'home-progress-style',
        'seriesVolumeCountMode': 'series-volume-count-mode',
        'seriesVolumesPerPage': 'series-page-size',
        'seriesVolumeLayout': 'series-volume-layout',
        'seriesDescriptionPosition': 'series-description-position',
        'seriesResourceOverviewPosition': 'series-resource-overview-position',
        'communityTagVisibility': 'community-tag-visibility',
        'communityTagLimit': 'community-tag-limit',
        'seriesReadingStatusSource': 'series-reading-status-source',
        'showPublicationStatusOnCovers': 'cover-publication-status',
        'reader.doublePage': 'double-page',
        'reader.coverAlone': 'cover-alone',
        'reader.splitWide': 'split-wide',
        'reader.turnEffect': 'turn-effect',
        'reader.swapSplitHalves': 'swap-halves',
      }[id] ??
      id.replaceFirst('reader.', '');
}

class _SkinPreview extends StatelessWidget {
  const _SkinPreview({required this.skin, this.compact = false});

  final CNSkin skin;
  final bool compact;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: compact ? 4 : 10,
    children: [
      for (final dark in [false, true])
        Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            _SkinWindow(
              palette: CNPalette.forSkin(skin, dark: dark),
              compact: compact,
            ),
            if (!compact)
              Text(
                dark ? '深色' : '浅色',
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ),
    ],
  );
}

class _LibrarySettingPreview extends StatelessWidget {
  const _LibrarySettingPreview(this.id, this.value);

  final String id;
  final Object? value;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final size = double.tryParse(value.toString()) ?? 160;
    final volumeLayout = id == 'seriesVolumeLayout'
        ? SeriesVolumeLayout.values.byName(value as String)
        : null;
    final gallery = volumeLayout?.galleryCoverWidth;
    Widget book(int index, double width, {bool badge = false}) => SizedBox(
      width: width,
      height: width * 1.43,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CNPosterPlaceholder(
              title: const ['月与海', '纸飞机', '星际旅人'][index % 3],
              seed: 'settings-book-$index',
              showTitle: false,
            ),
            if (badge)
              Positioned(
                top: 2,
                left: 2,
                child: ColoredBox(
                  color: palette.canvas,
                  child: Text(
                    '连载中',
                    style: TextStyle(fontSize: 5, color: palette.accent),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    Widget caption(String value, {Color? color}) => Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 8, height: 1.1, color: color),
    );

    Widget volume(int index, double width) {
      final reading = id == 'volumeReadingStyle';
      final card = Row(
        spacing: 4,
        children: [
          book(index, width),
          Expanded(child: caption('第 ${index + 1} 卷')),
          if (reading)
            value == 'buttons'
                ? Icon(
                    index == 0
                        ? CupertinoIcons.circle
                        : CupertinoIcons.circle_filled,
                    size: 9,
                    color: index == 0 ? palette.textTertiary : CNColors.success,
                  )
                : caption(
                    index == 0 ? '未读' : '已读',
                    color: palette.textSecondary,
                  ),
        ],
      );
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          color: reading && value == 'tinted' && index == 1
              ? CNColors.success.withValues(alpha: .18)
              : palette.sidebar.withValues(alpha: .65),
        ),
        child: Padding(padding: const EdgeInsets.all(2), child: card),
      );
    }

    final width = gallery != null
        ? (gallery / 6.5).clamp(15.0, 29.0)
        : id.endsWith('CoverWidth')
        ? (size / 8.4).clamp(15.0, 29.0)
        : 24.0;
    final content = switch (id) {
      'volumeReadingStyle' => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 3,
        children: [volume(0, 9), volume(1, 9)],
      ),
      'seriesVolumeLayout' when gallery == null => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 3,
        children: [
          for (
            var i = 0;
            i < (volumeLayout == SeriesVolumeLayout.compact ? 3 : 2);
            i++
          )
            if (volumeLayout == SeriesVolumeLayout.adaptive)
              Row(
                spacing: 3,
                children: [
                  Expanded(child: volume(i * 2, 8)),
                  Expanded(child: volume(i * 2 + 1, 8)),
                ],
              )
            else
              volume(i, volumeLayout == SeriesVolumeLayout.compact ? 6.5 : 11),
        ],
      ),
      'homeProgressStyle' => Row(
        spacing: 6,
        children: [
          book(0, 24),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                if (value == 'percentage')
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      caption('第 1 卷'),
                      caption('64%', color: palette.accent),
                    ],
                  )
                else ...[
                  caption('第 1 卷'),
                  LinearProgressIndicator(
                    value: .64,
                    minHeight: 2,
                    color: palette.accent,
                  ),
                  caption('第 64 / 100 页'),
                ],
              ],
            ),
          ),
        ],
      ),
      _ => Row(
        spacing: 4,
        children: [
          for (var i = 0; i < (100 / (width + 4)).floor(); i++)
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 2,
              children: [
                book(
                  i,
                  width,
                  badge: id == 'showPublicationStatusOnCovers' && value == true,
                ),
                if (id == 'showHomeComicTitles' && value == true)
                  Text(
                    const ['月与海', '纸飞机', '星际旅人'][i % 3],
                    style: const TextStyle(fontSize: 5.5),
                  ),
              ],
            ),
        ],
      ),
    };
    return ExcludeSemantics(
      child: MediaQuery.withNoTextScaling(
        child: Container(
          width: 130,
          height: 58,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.canvas,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: palette.separator),
          ),
          child: Row(
            children: [
              ColoredBox(
                color: palette.sidebar,
                child: SizedBox(
                  width: 18,
                  height: double.infinity,
                  child: Icon(
                    CupertinoIcons.book,
                    size: 9,
                    color: palette.accent,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: content,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkinWindow extends StatelessWidget {
  const _SkinWindow({required this.palette, required this.compact});

  final CNPalette palette;
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    width: compact ? 26 : 94,
    height: compact ? 16 : 48,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: palette.canvas,
      border: Border.all(color: palette.separator),
      borderRadius: BorderRadius.circular(compact ? 3 : 6),
    ),
    child: Row(
      children: [
        ColoredBox(
          color: palette.sidebar,
          child: SizedBox(width: compact ? 7 : 25, height: double.infinity),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.all(compact ? 3 : 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: compact ? 2 : 4,
              children: [
                ColoredBox(
                  color: palette.accent,
                  child: SizedBox(
                    width: compact ? 8 : 23,
                    height: compact ? 2 : 4,
                  ),
                ),
                Expanded(
                  child: Row(
                    spacing: compact ? 2 : 4,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < 3; i++)
                        Expanded(
                          child: ColoredBox(color: palette.surfaceElevated),
                        ),
                    ],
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
