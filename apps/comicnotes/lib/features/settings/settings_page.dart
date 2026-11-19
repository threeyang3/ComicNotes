import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../library/library_window_toolbar.dart'
    show LibraryPageHeading, LibraryPageToolsBuilder;
import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';
import 'app_shortcuts.dart';
import 'shortcut_recorder.dart';
import 'settings_catalog.dart';
import 'settings_category.dart';
import 'settings_previews.dart';
import 'settings_status.dart';
import 'settings_status_card.dart';

const _iPadFileOpeningHelp = SettingsItem(
  'fileAssociations',
  '在 iPad 上打开漫画',
  'doc',
  SettingsControl.action,
  detail: '在“文件”中打开漫画，或从漫笺导入文件及文件夹。',
  button: '查看方法…',
);

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.appPreferences,
    required this.readerPreferences,
    this.pageTools,
    this.showHeading = true,
    this.onAccounts,
    this.onBangumi,
    this.onDeepLSettings,
    this.onAiTranslationSettings,
    this.onOpdsConnections,
    this.onICloudDriveSync,
    this.onBaiduUpload,
    this.onNutstoreSync,
    this.onNutstoreSyncNow,
    this.onAgentSettings,
    this.onLocalStorage,
    this.onLibraryFolders,
    this.onLightNovelModule,
    this.onFileAssociations,
    this.onBackup,
    this.onNotes,
    this.onThirdPartyLicenses,
    this.onUserGuide,
    this.onGuideWebsite,
    this.readStatuses,
    this.statusChanges,
    this.initialCategory = SettingsCategory.general,
  });
  final AppPreferencesStore appPreferences;
  final ReaderPreferencesStore readerPreferences;
  final LibraryPageToolsBuilder? pageTools;
  final bool showHeading;
  final VoidCallback? onAccounts, onBangumi, onBackup, onNotes;
  final VoidCallback? onBaiduUpload,
      onNutstoreSync,
      onNutstoreSyncNow,
      onAgentSettings,
      onLocalStorage;
  final VoidCallback? onFileAssociations, onICloudDriveSync, onLibraryFolders;
  final VoidCallback? onDeepLSettings,
      onAiTranslationSettings,
      onOpdsConnections;
  final VoidCallback? onLightNovelModule;
  final VoidCallback? onThirdPartyLicenses, onUserGuide, onGuideWebsite;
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
    'deeplSettings': widget.onDeepLSettings,
    'aiTranslationSettings': widget.onAiTranslationSettings,
    'opdsConnections': widget.onOpdsConnections,
    'icloudDriveSync': widget.onICloudDriveSync,
    'baiduUpload': widget.onBaiduUpload,
    'nutstoreSync': widget.onNutstoreSync,
    'nutstoreSyncNow': widget.onNutstoreSyncNow,
    'agentSettings': widget.onAgentSettings,
    'localStorage': widget.onLocalStorage,
    'libraryFolders': widget.onLibraryFolders,
    'lightNovelModule': widget.onLightNovelModule,
    'fileAssociations': widget.onFileAssociations,
    'backup': widget.onBackup,
    'notes': widget.onNotes,
    'thirdPartyLicenses': widget.onThirdPartyLicenses,
    'userGuide': widget.onUserGuide,
    'guideWebsite': widget.onGuideWebsite,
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
    } on FormatException catch (error) {
      setState(() => _error = error.message);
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
        final platform = Theme.of(context).platform;
        final iPad = platform == TargetPlatform.iOS;
        final statuses =
            widget.readStatuses?.call() ??
            const <String, List<SettingsStatus>>{};
        final visible = <(SettingsSection, List<SettingsItem>)>[];
        for (final section in settingsSections) {
          if (query.isEmpty && section.category != category) continue;
          final description = _sectionDescription(section, iPad: iPad);
          final platformItems = platform == TargetPlatform.iOS
              ? section.items.map(
                  (item) => item.id == _iPadFileOpeningHelp.id
                      ? _iPadFileOpeningHelp
                      : item,
                )
              : section.items;
          final items = platformItems.where((item) {
            if (!item.available ||
                (item.id == 'liquidGlass' &&
                    !CNNativeGlass.supports(platform))) {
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
                  description,
                  item.title,
                  item.detail,
                  ...item.options.values,
                ].join(' ').toLowerCase().contains(query);
          }).toList();
          if (items.isNotEmpty ||
              (section.id == 'system' &&
                  (query.isEmpty ||
                      description.toLowerCase().contains(query)))) {
            visible.add((section, items));
          }
        }
        final heading = Text(
          '设置',
          style: iPad
              ? Theme.of(context).textTheme.headlineSmall
              : Theme.of(context).textTheme.headlineMedium,
        );
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 12 : 24,
            iPad ? 12 : 20,
            compact ? 12 : 24,
            0,
          ),
          child: Align(
            alignment: iPad ? Alignment.topCenter : Alignment.topLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: iPad ? 720 : 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.pageTools case final buildTools?)
                    LibraryPageHeading(heading: heading, buildTools: buildTools)
                  else if (widget.showHeading)
                    heading,
                  if (!iPad) ...[
                    const SizedBox(height: 4),
                    Text(
                      '立即保存 · 原生窗口与应用内共用同一份设置',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  SizedBox(height: iPad ? 10 : 14),
                  TextField(
                    controller: _search,
                    key: const ValueKey('settings-search'),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: '搜索设置',
                      prefixIcon: iPad
                          ? const Icon(Icons.search, size: 19)
                          : const Icon(Icons.search),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(iPad ? 10 : 4),
                      ),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除设置搜索',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(_search.clear),
                            ),
                    ),
                  ),
                  SizedBox(height: iPad ? 6 : 10),
                  TabBar(
                    controller: _tabs,
                    onTap: (_) {
                      if (_search.text.isNotEmpty) setState(_search.clear);
                    },
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    tabs: [
                      for (final value in SettingsCategory.values)
                        if (iPad)
                          Tab(
                            height: 44,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                if (!compact)
                                  Icon(_categoryIcon(value), size: 16),
                                Flexible(
                                  child: Text(
                                    settingsCategoryLabel(value),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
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
                      padding: EdgeInsets.symmetric(vertical: iPad ? 12 : 16),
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
                              iPad: iPad,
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

  String _sectionDescription(SettingsSection section, {required bool iPad}) {
    if (!iPad) return section.description;
    return switch (section.id) {
      'appearance' => '外观立即生效。启动页面在下次打开漫笺时生效。',
      'system' => '深浅色、减少动态效果和高对比度可在 iPad 的系统设置中调整。',
      _ => section.description,
    };
  }

  Widget _section(
    SettingsSection section,
    List<SettingsItem> items,
    Map<String, List<SettingsStatus>> statuses, {
    required bool searching,
    required bool iPad,
  }) => Padding(
    padding: EdgeInsets.only(bottom: iPad ? 14 : 20),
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
              _sectionDescription(section, iPad: iPad),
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
    final iPad = Theme.of(context).platform == TargetPlatform.iOS;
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
          contentPadding: EdgeInsets.symmetric(
            horizontal: iPad ? 14 : 16,
            vertical: iPad ? 4 : 8,
          ),
          minTileHeight: iPad ? 48 : null,
          enabled: callback != null,
          onTap: callback,
          leading: Icon(_symbol(item.symbol), size: iPad ? 19 : 21),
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
                          SkinSettingPreview(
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
            width: iPad ? 166 : 210,
            constraints: iPad ? const BoxConstraints(minHeight: 44) : null,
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
          width: iPad ? 210 : 240,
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
      case SettingsControl.shortcut:
        control = MergeSemantics(
          child: Semantics(
            label: item.title,
            child: OutlinedButton(
              key: ValueKey('setting-${item.id}'),
              onPressed: () async {
                final choice = await showShortcutRecorder(
                  context,
                  AppShortcut.forSetting(item.id)!,
                  widget.appPreferences.value.shortcuts,
                );
                if (mounted && choice != null) _change(item.id, choice);
              },
              child: Text(value as String),
            ),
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
      padding: EdgeInsets.symmetric(
        horizontal: iPad ? 14 : 16,
        vertical: iPad ? 6 : 10,
      ),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final Widget? preview = item.id == 'skin'
              ? SkinSettingPreview(
                  skin: CNSkin.values.byName(value as String),
                  compact: iPad,
                )
              : libraryVisualSettings.contains(item.id)
              ? LibrarySettingPreview(item.id, value)
              : null;
          if (preview != null && bounds.maxWidth >= 450) {
            return Row(
              spacing: iPad ? 10 : 12,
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
    SettingsCategory.shortcuts => Icons.keyboard_outlined,
    SettingsCategory.help => Icons.help_outline,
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
    'rectangle.dashed' => Icons.border_outer,
    'command' => Icons.terminal,
    'keyboard' => Icons.keyboard_outlined,
    'arrow.triangle.2.circlepath' => Icons.sync,
    'arrow.clockwise' => Icons.refresh,
    'book' || 'book.closed' => Icons.menu_book_outlined,
    'arrow.up.right.square' => Icons.open_in_new,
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
        'seriesDetailStyle': 'series-detail-style',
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
