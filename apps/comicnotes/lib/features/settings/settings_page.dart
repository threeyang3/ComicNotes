import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_version.dart';
import '../library/library_window_toolbar.dart'
    show LibraryPageHeading, LibraryPageToolsBuilder;
import '../reader/reader_preferences_store.dart';
import '../updates/app_update_panel.dart';
import 'app_preferences.dart';
import 'app_shortcuts.dart';
import 'file_associations.dart';
import 'shortcut_recorder.dart';
import 'settings_catalog.dart';
import 'settings_category.dart';
import 'settings_previews.dart';
import 'settings_reference_page.dart';
import 'settings_status.dart';
import 'settings_status_card.dart';

SettingsItem get _iPadFileOpeningHelp => SettingsItem(
  'fileAssociations',
  tr('在 iPad 上打开漫画'),
  'doc',
  SettingsControl.action,
  detail: tr('在“文件”中打开漫画，或从漫笺导入文件及文件夹。'),
  button: tr('查看方法…'),
);
SettingsItem get _iPhoneFileOpeningHelp => SettingsItem(
  'fileAssociations',
  tr('在 iPhone 上打开漫画'),
  'doc',
  SettingsControl.action,
  detail: tr('从“文件”打开漫画，或用书库的导入菜单添加文件。'),
  button: tr('查看方法…'),
);
SettingsItem get _androidFileOpeningHelp => SettingsItem(
  'fileAssociations',
  androidFileOpeningTitle,
  'doc',
  SettingsControl.action,
  detail: tr('使用系统文件管理器打开漫画，或从漫笺导入文件。'),
  button: tr('查看方法…'),
);

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.appPreferences,
    required this.readerPreferences,
    this.pageTools,
    this.showHeading = true,
    this.phone = false,
    this.onAccounts,
    this.onBangumi,
    this.onDeepLSettings,
    this.onAiTranslationSettings,
    this.onOpdsConnections,
    this.onKindle,
    this.onManjianAccount,
    this.onICloudDriveSync,
    this.onBaiduUpload,
    this.onNutstoreSync,
    this.onNutstoreSyncNow,
    this.canSyncNutstore,
    this.onAgentSettings,
    this.onLocalStorage,
    this.onPrivacySpace,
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
    this.initialCategory,
  });
  final AppPreferencesStore appPreferences;
  final ReaderPreferencesStore readerPreferences;
  final LibraryPageToolsBuilder? pageTools;
  final bool showHeading;
  final bool phone;
  final VoidCallback? onAccounts, onBangumi, onBackup, onNotes;
  final VoidCallback? onBaiduUpload,
      onNutstoreSync,
      onNutstoreSyncNow,
      onAgentSettings,
      onLocalStorage,
      onPrivacySpace;
  final VoidCallback? onFileAssociations, onICloudDriveSync, onLibraryFolders;
  final VoidCallback? onManjianAccount;
  final VoidCallback? onDeepLSettings,
      onAiTranslationSettings,
      onOpdsConnections;
  final VoidCallback? onLightNovelModule, onKindle;
  final VoidCallback? onThirdPartyLicenses, onUserGuide, onGuideWebsite;
  final bool Function()? canSyncNutstore;
  final ReadSettingsStatuses? readStatuses;
  final Listenable? statusChanges;
  final SettingsCategory? initialCategory;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late SettingsCategory? _phoneCategory = widget.initialCategory;
  final _search = TextEditingController();
  String? _error;
  double? _brightnessDraft;
  SettingsMutations get settings =>
      SettingsMutations(widget.appPreferences, widget.readerPreferences);
  VoidCallback? _actionFor(String id) => switch (id) {
    'accounts' => widget.onAccounts,
    'bangumi' => widget.onBangumi,
    'deeplSettings' => widget.onDeepLSettings,
    'aiTranslationSettings' => widget.onAiTranslationSettings,
    'opdsConnections' => widget.onOpdsConnections,
    'kindle' => widget.onKindle,
    'manjianAccount' => widget.onManjianAccount,
    'icloudDriveSync' => widget.onICloudDriveSync,
    'baiduUpload' => widget.onBaiduUpload,
    'nutstoreSync' => widget.onNutstoreSync,
    'nutstoreSyncNow' =>
      widget.canSyncNutstore?.call() == false ? null : widget.onNutstoreSyncNow,
    'agentSettings' => widget.onAgentSettings,
    'localStorage' => widget.onLocalStorage,
    'privacySpace' => widget.onPrivacySpace,
    'libraryFolders' => widget.onLibraryFolders,
    'lightNovelModule' => widget.onLightNovelModule,
    'fileAssociations' => widget.onFileAssociations,
    'backup' => widget.onBackup,
    'notes' => widget.onNotes,
    'appVersion' => _copyVersionInfo,
    'appUpdate' => () => showAppUpdateDialog(context),
    'thirdPartyLicenses' => widget.onThirdPartyLicenses,
    'userGuide' => widget.onUserGuide,
    'guideWebsite' => widget.onGuideWebsite,
    _ => null,
  };

  Future<void> _copyVersionInfo() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: manjianDiagnosticVersionSummary()),
      );
      if (mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('已复制版本信息'), kind: CNNoticeKind.success),
        );
      }
    } catch (_) {
      if (mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('未能复制版本信息'), kind: CNNoticeKind.error),
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: SettingsCategory.values.length,
      initialIndex: (widget.initialCategory ?? SettingsCategory.general).index,
      animationDuration: Duration.zero,
      vsync: this,
    );
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory) {
      if (widget.phone) {
        _phoneCategory = widget.initialCategory;
      } else {
        _tabs.index =
            (widget.initialCategory ?? SettingsCategory.general).index;
      }
      _search.clear();
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _change(String key, Object? value) async {
    try {
      await settings.change(key, value);
      if (mounted) setState(() => _error = null);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr('设置未能保存。请检查本机存储权限后重试。'));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // External AppKit edits, reader edits and account changes update this page.
    listenable: Listenable.merge([
      widget.appPreferences,
      widget.readerPreferences,
      if (!widget.phone) _tabs,
      ?widget.statusChanges,
    ]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 560;
        final query = _search.text.trim().toLowerCase();
        final category = widget.phone
            ? _phoneCategory
            : SettingsCategory.values[_tabs.index];
        final platform = Theme.of(context).platform;
        final touch = CNTheme.usesTouchLayout(context);
        final statuses =
            widget.readStatuses?.call() ??
            const <String, List<SettingsStatus>>{};
        final visible = <(SettingsSection, List<SettingsItem>)>[];
        for (final section in settingsSections) {
          if (query.isEmpty && section.category != category) continue;
          final description = _sectionDescription(section, touch: touch);
          final platformItems = section.items
              .map((item) => _platformItem(item, platform))
              .nonNulls;
          final items = platformItems.where((item) {
            if (!item.available ||
                (item.id == 'liquidGlass' &&
                    !CNNativeGlass.supports(platform))) {
              return false;
            }
            if (item.control == SettingsControl.action &&
                _actionFor(item.id) == null &&
                !const {'accounts', 'backup', 'notes'}.contains(item.id)) {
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
        if (widget.phone) {
          return _phonePage(
            category: category,
            searching: query.isNotEmpty,
            visible: visible,
            statuses: statuses,
          );
        }
        final heading = Text(
          tr('设置'),
          style: touch
              ? Theme.of(context).textTheme.headlineSmall
              : Theme.of(context).textTheme.headlineMedium,
        );
        final inset = settingsHorizontalInset(bounds.maxWidth);
        return Padding(
          padding: EdgeInsets.fromLTRB(inset, touch ? 12 : 20, inset, 0),
          child: Align(
            alignment: touch ? Alignment.topCenter : Alignment.topLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: touch ? 720 : 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.pageTools case final buildTools?)
                    LibraryPageHeading(heading: heading, buildTools: buildTools)
                  else if (widget.showHeading)
                    heading,
                  if (!touch) ...[
                    const SizedBox(height: 4),
                    Text(
                      Theme.of(context).platform == TargetPlatform.macOS
                          ? tr('立即保存 · 原生窗口与应用内共用同一份设置')
                          : tr('修改后立即生效并保存'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  SizedBox(height: touch ? 10 : 14),
                  _searchField(),
                  SizedBox(height: touch ? 6 : 10),
                  AnimatedOpacity(
                    duration: CNMotion.fast,
                    opacity: _search.text.trim().isEmpty ? 1.0 : 0.55,
                    child: TabBar(
                      controller: _tabs,
                      onTap: (_) {
                        if (_search.text.isNotEmpty) setState(_search.clear);
                      },
                      dividerColor: CNPalette.of(
                        context,
                      ).separator.withValues(alpha: .55),
                      dividerHeight: .5,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicatorPadding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 4,
                      ),
                      indicator: BoxDecoration(
                        color: CNPalette.of(context).selected,
                        borderRadius: CNRadius.control,
                      ),
                      splashBorderRadius: CNRadius.control,
                      labelColor: CNPalette.of(context).textPrimary,
                      unselectedLabelColor: CNPalette.of(context).textSecondary,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      tabs: [
                        for (final value in SettingsCategory.values)
                          if (touch)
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
                        'settings-${query.isEmpty ? category!.name : 'search'}',
                      ),
                      padding: EdgeInsets.symmetric(vertical: touch ? 12 : 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (visible.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(tr('没有匹配的设置。尝试“亮度”“网盘”或“同步”。')),
                            ),
                          for (final (section, items) in visible)
                            _section(
                              section,
                              items,
                              statuses,
                              searching: query.isNotEmpty,
                              touch: touch,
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

  Widget _searchField() => SettingsSearchField(
    controller: _search,
    fieldKey: const ValueKey('settings-search'),
    onChanged: (_) => setState(() {}),
    hint: tr('搜索设置'),
    clearLabel: tr('清除设置搜索'),
  );

  void _openPhoneCategory(SettingsCategory? category) {
    FocusScope.of(context).unfocus();
    setState(() {
      _search.clear();
      _phoneCategory = category;
      _error = null;
    });
  }

  Widget _phonePage({
    required SettingsCategory? category,
    required bool searching,
    required List<(SettingsSection, List<SettingsItem>)> visible,
    required Map<String, List<SettingsStatus>> statuses,
  }) {
    final palette = CNPalette.of(context);
    return ColoredBox(
      color: palette.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (category != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: 20,
                  top: 6,
                  bottom: 10,
                ),
                child: CNGlassCapsule(
                  child: TextButton.icon(
                    key: const ValueKey('phone-settings-back'),
                    onPressed: () => _openPhoneCategory(null),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.textPrimary,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                    icon: CNSystemSymbol(
                      'chevron.left',
                      fallback: CupertinoIcons.chevron_left,
                      size: 16,
                    ),
                    label: Text(tr('设置')),
                  ),
                ),
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              key: PageStorageKey('phone-settings-${category?.name ?? 'menu'}'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                20,
                category == null ? 10 : 0,
                20,
                24,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.showHeading)
                        Semantics(
                          header: true,
                          child: Text(
                            category == null
                                ? tr('设置')
                                : settingsCategoryLabel(category),
                            style: Theme.of(context).textTheme.headlineLarge
                                ?.copyWith(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w700,
                                  height: 1.2,
                                ),
                          ),
                        ),
                      if (category == null) ...[
                        const SizedBox(height: 12),
                        _searchField(),
                      ],
                      const SizedBox(height: 16),
                      if (_error case final error?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            error,
                            key: const ValueKey('settings-error'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      if (category == null && !searching)
                        ..._phoneCategoryGroups(palette)
                      else ...[
                        if (visible.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(tr('没有匹配的设置。')),
                          ),
                        for (final (section, items) in visible)
                          _section(
                            section,
                            items,
                            statuses,
                            searching: searching,
                            touch: true,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _phoneGroup(CNPalette palette, Widget child) => Material(
    color: palette.surfaceElevated,
    borderRadius: BorderRadius.circular(18),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget _phoneDivider(CNPalette palette, {double start = 16}) => Divider(
    height: .5,
    thickness: .5,
    indent: start,
    endIndent: 16,
    color: palette.separator,
  );

  Widget _phoneChevron(CNPalette palette) => CNSystemSymbol(
    'chevron.right',
    fallback: CupertinoIcons.chevron_right,
    size: 13,
    color: palette.textTertiary,
  );

  List<Widget> _phoneCategoryGroups(CNPalette palette) => [
    for (final group in const [
      [SettingsCategory.general, SettingsCategory.reading],
      [SettingsCategory.accounts, SettingsCategory.data],
      [SettingsCategory.shortcuts, SettingsCategory.help],
    ])
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: _phoneGroup(
          palette,
          Column(
            children: [
              for (final category in group) ...[
                if (category != group.first) _phoneDivider(palette, start: 58),
                ListTile(
                  key: ValueKey('phone-settings-${category.name}'),
                  minTileHeight: 56,
                  minLeadingWidth: 30,
                  horizontalTitleGap: 12,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  leading: _phoneCategoryIcon(category),
                  title: Text(
                    settingsCategoryLabel(category),
                    style: TextStyle(fontSize: 17, color: palette.textPrimary),
                  ),
                  trailing: _phoneChevron(palette),
                  onTap: () => _openPhoneCategory(category),
                ),
              ],
            ],
          ),
        ),
      ),
  ];

  Widget _phoneCategoryIcon(SettingsCategory category) {
    final (symbol, fallback, tint) = switch (category) {
      SettingsCategory.general => (
        'gearshape.fill',
        CupertinoIcons.gear_alt_fill,
        const Color(0xFF596377),
      ),
      SettingsCategory.reading => (
        'book.fill',
        CupertinoIcons.book_fill,
        const Color(0xFF176BBD),
      ),
      SettingsCategory.accounts => (
        'person.crop.circle.fill',
        CupertinoIcons.person_crop_circle_fill,
        const Color(0xFF6956AC),
      ),
      SettingsCategory.data => (
        'externaldrive.fill',
        CupertinoIcons.archivebox_fill,
        const Color(0xFF2B795B),
      ),
      SettingsCategory.shortcuts => (
        'keyboard',
        CupertinoIcons.keyboard,
        const Color(0xFF556C9B),
      ),
      SettingsCategory.help => (
        'questionmark',
        CupertinoIcons.question,
        const Color(0xFFAC5C20),
      ),
    };
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(8),
      ),
      child: CNSystemSymbol(
        symbol,
        fallback: fallback,
        size: 17,
        color: Colors.white,
      ),
    );
  }

  SettingsItem? _platformItem(SettingsItem item, TargetPlatform platform) {
    if (item.id == 'liquidGlassBackground' &&
        platform != TargetPlatform.macOS) {
      return null;
    }
    if (item.id == 'fileAssociations') {
      return switch (platform) {
        TargetPlatform.android => _androidFileOpeningHelp,
        TargetPlatform.iOS =>
          widget.phone ? _iPhoneFileOpeningHelp : _iPadFileOpeningHelp,
        _ => item,
      };
    }
    if (!widget.phone) return item;
    if (item.id == 'liquidGlass') {
      return SettingsItem(
        'liquidGlass',
        tr('液态玻璃'),
        'rectangle.on.rectangle',
        SettingsControl.toggle,
        detail: tr('在支持的系统上，为导航和阅读控件使用系统玻璃材质。'),
      );
    }
    if (const {
      'sidebarIconsOnly',
      'homeLayout',
      'homeCoverWidth',
    }.contains(item.id)) {
      return null;
    }
    if (item.id == 'startupPage') {
      return SettingsItem(
        item.id,
        item.title,
        item.symbol,
        item.control,
        options: {...item.options, 'home': tr('在读'), 'library': tr('书库')},
      );
    }
    if (const {
      'showHomeComicTitles',
      'homeProgressStyle',
      'accounts',
      'icloudDriveSync',
    }.contains(item.id)) {
      return SettingsItem(
        item.id,
        switch (item.id) {
          'showHomeComicTitles' => tr('在读显示漫画名称'),
          'homeProgressStyle' => tr('在读阅读进度'),
          _ => item.title,
        },
        item.symbol,
        item.control,
        options: item.options,
        button: item.button,
        detail: switch (item.id) {
          'showHomeComicTitles' => tr('调整其他封面布局的作品名。桌面封面书架始终显示作品名。'),
          'homeProgressStyle' => tr('桌面封面书架始终显示细进度条。选「进度条与页码」可悬停续读卡查看页码。'),
          'accounts' => tr('连接账号后，可在「网盘」浏览和导入漫画。'),
          _ => tr('在设备之间同步书库、阅读进度和图文笔记。'),
        },
      );
    }
    return item;
  }

  String _sectionDescription(SettingsSection section, {required bool touch}) {
    if (!touch) return section.description;
    if (widget.phone) {
      switch (section.id) {
        case 'library':
          return '';
        case 'librarySections':
          return tr('隐藏分区后，书籍、笔记和阅读进度仍会保留。');
        case 'pages':
          return tr('画面亮度仅调整阅读画面。');
      }
    }
    return switch (section.id) {
      'appearance' => tr('外观立即生效。启动页面在下次打开漫笺时生效。'),
      'system' => tr('深浅色、减少动态效果和高对比度可在系统设置中调整。'),
      _ => section.description,
    };
  }

  Widget _section(
    SettingsSection section,
    List<SettingsItem> items,
    Map<String, List<SettingsStatus>> statuses, {
    required bool searching,
    required bool touch,
  }) {
    final description = _sectionDescription(section, touch: touch);
    final palette = CNPalette.of(context);
    final group = Column(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0)
            widget.phone
                ? _phoneDivider(palette)
                : Divider(
                    height: 1,
                    thickness: .5,
                    indent: 14,
                    endIndent: 14,
                    color: palette.separator.withValues(alpha: .55),
                  ),
          _item(items[i], statuses[items[i].id]),
        ],
        if (section.id == 'system') ...[
          if (widget.phone && items.isNotEmpty) _phoneDivider(palette),
          _systemStatus(),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: widget.phone ? 20 : (touch ? 14 : 20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: widget.phone ? 12 : 4,
              bottom: 8,
            ),
            child: Semantics(
              header: true,
              child: Text(
                searching
                    ? '${settingsCategoryLabel(section.category)} · ${section.title}'
                    : section.title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: widget.phone ? palette.textSecondary : null,
                ),
              ),
            ),
          ),
          if (widget.phone)
            _phoneGroup(palette, group)
          else
            CNSurfaceCard(
              padding: EdgeInsets.zero,
              child: ClipRRect(borderRadius: CNRadius.surface, child: group),
            ),
          if (description.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.phone ? 12 : 4,
                8,
                widget.phone ? 12 : 4,
                0,
              ),
              child: Text(
                description,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  Widget _systemStatus() {
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final statuses = [
      (tr('系统外观'), platformBrightness == Brightness.dark ? tr('深色') : tr('浅色')),
      (tr('减少动态效果'), trToggle(disableAnimations)),
      (tr('高对比度'), trToggle(highContrast)),
    ];
    if (widget.phone) {
      final palette = CNPalette.of(context);
      return Column(
        children: [
          for (final (label, status) in statuses) ...[
            if (label != statuses.first.$1) _phoneDivider(palette),
            MergeSemantics(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                minTileHeight: 44,
                title: Text(label),
                trailing: Text(
                  status,
                  style: TextStyle(color: palette.textSecondary),
                ),
              ),
            ),
          ],
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final (label, status) in statuses)
              CNBadge(
                label: '$label：$status',
                color: CNPalette.of(context).textSecondary,
              ),
          ],
        ),
      ),
    );
  }

  Widget _item(SettingsItem item, List<SettingsStatus>? statuses) {
    final touch = CNTheme.usesTouchLayout(context);
    final palette = CNPalette.of(context);
    if (item.control == SettingsControl.action) {
      final callback = _actionFor(item.id);
      final inline =
          statuses?.length == 1 &&
              statuses!.single.label == null &&
              statuses.single.details.isEmpty
          ? statuses.single
          : null;
      return LayoutBuilder(
        builder: (context, bounds) => ListTile(
          contentPadding: EdgeInsets.symmetric(
            horizontal: touch ? 14 : 16,
            vertical: touch ? 4 : 8,
          ),
          minTileHeight: touch ? 48 : null,
          enabled: callback != null,
          onTap: callback,
          leading: CNSystemSymbol(
            item.symbol,
            fallback: _symbol(item.symbol),
            size: widget.phone ? 19 : (touch ? 18 : 19),
            color: callback == null
                ? palette.textTertiary
                : widget.phone
                ? palette.accent
                : palette.textSecondary,
          ),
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
              : Text(callback == null ? tr('当前不可用') : item.detail),
          trailing: callback == null
              ? null
              : widget.phone
              ? _phoneChevron(palette)
              : bounds.maxWidth < 430
              ? Tooltip(
                  message: item.button,
                  child: CNSystemSymbol(
                    'chevron.right',
                    fallback: CupertinoIcons.chevron_right,
                    size: 14,
                    color: palette.textTertiary,
                  ),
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
            width: widget.phone ? 124 : (touch ? 166 : 210),
            constraints: touch ? const BoxConstraints(minHeight: 44) : null,
            padding: widget.phone
                ? const EdgeInsets.symmetric(vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: widget.phone
                ? null
                : BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(7),
                  ),
            child: Row(
              spacing: widget.phone ? 8 : 0,
              children: [
                Expanded(
                  child: Text(
                    item.options[value] ?? tr('未设置'),
                    textAlign: widget.phone ? TextAlign.end : null,
                    style: widget.phone
                        ? TextStyle(color: palette.textSecondary)
                        : null,
                  ),
                ),
                CNSystemSymbol(
                  'chevron.up.chevron.down',
                  fallback: CupertinoIcons.chevron_up_chevron_down,
                  size: widget.phone ? 12 : 14,
                  color: palette.textTertiary,
                ),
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
          width: widget.phone ? double.infinity : (touch ? 210 : 240),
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
    if (widget.phone) return _phoneSetting(item, control);
    final label = Row(
      children: [
        CNSystemSymbol(
          item.symbol,
          fallback: _symbol(item.symbol),
          size: 17,
          color: palette.textSecondary,
        ),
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
        horizontal: touch ? 14 : 16,
        vertical: touch ? 6 : 10,
      ),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final Widget? preview = item.id == 'skin'
              ? SkinSettingPreview(
                  skin: CNSkin.values.byName(value as String),
                  compact: touch,
                )
              : libraryVisualSettings.contains(item.id)
              ? LibrarySettingPreview(item.id, value)
              : null;
          final Widget? skinSwatches = item.id == 'skin'
              ? _skinSwatchGrid(item, value as String)
              : null;
          final Widget rowContent;
          if (preview != null && bounds.maxWidth >= 450) {
            rowContent = Row(
              spacing: touch ? 10 : 12,
              children: [
                Expanded(child: label),
                Flexible(child: control),
                preview,
              ],
            );
          } else {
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
            rowContent = preview == null
                ? setting
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      setting,
                      Align(alignment: Alignment.centerRight, child: preview),
                    ],
                  );
          }
          if (skinSwatches == null) return rowContent;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [rowContent, skinSwatches],
          );
        },
      ),
    );
  }

  Widget _phoneSetting(SettingsItem item, Widget control) {
    final label = Text(item.title);
    final wideControl = item.control == SettingsControl.slider;
    final stack =
        wideControl ||
        (item.control != SettingsControl.toggle &&
            MediaQuery.textScalerOf(context).scale(16) > 21);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (stack) ...[
            const SizedBox(height: 6),
            label,
            Align(alignment: AlignmentDirectional.centerEnd, child: control),
          ] else
            Row(
              spacing: 12,
              children: [
                Expanded(child: label),
                Semantics(label: item.title, child: control),
              ],
            ),
          if (item.id == 'skin')
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: _skinSwatchGrid(item, settings.value(item.id) as String),
            ),
          if (item.detail.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                item.detail,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  Widget _skinSwatchGrid(SettingsItem item, String currentValue) {
    final activePalette = CNPalette.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in item.options.entries)
          Builder(
            builder: (context) {
              final skin = CNSkin.values.byName(entry.key);
              final preview = CNPalette.forSkin(skin, dark: activePalette.dark);
              final selected = entry.key == currentValue;
              return Semantics(
                button: true,
                selected: selected,
                label: entry.value,
                child: InkWell(
                  onTap: () => _change(item.id, entry.key),
                  borderRadius: BorderRadius.circular(10),
                  child: AnimatedContainer(
                    duration: CNMotion.fast,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? activePalette.selected
                          : activePalette.canvas,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? activePalette.accent
                            : activePalette.separator.withValues(alpha: .8),
                        width: selected ? 1.5 : .6,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 7,
                      children: [
                        Container(
                          width: 20,
                          height: 14,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: preview.canvas,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: preview.separator,
                              width: .6,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(width: 6, color: preview.sidebar),
                              Expanded(
                                child: Center(
                                  child: Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: preview.accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          entry.value,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: activePalette.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  IconData _categoryIcon(SettingsCategory category) => switch (category) {
    SettingsCategory.general => CupertinoIcons.gear_alt,
    SettingsCategory.reading => CupertinoIcons.book,
    SettingsCategory.accounts => CupertinoIcons.person,
    SettingsCategory.data => CupertinoIcons.archivebox,
    SettingsCategory.shortcuts => CupertinoIcons.keyboard,
    SettingsCategory.help => CupertinoIcons.question_circle,
  };
  IconData _symbol(String symbol) => switch (symbol) {
    'person.crop.circle' => CupertinoIcons.person_crop_circle,
    'cloud' || 'icloud' => CupertinoIcons.cloud,
    'icloud.and.arrow.up' => CupertinoIcons.cloud_upload,
    'externaldrive' => CupertinoIcons.archivebox,
    'lock' => CupertinoIcons.lock,
    'circle.lefthalf.filled' => CupertinoIcons.circle_lefthalf_fill,
    'rectangle.on.rectangle' => CupertinoIcons.rectangle_on_rectangle,
    'sidebar.left' => CupertinoIcons.sidebar_left,
    'timer' => CupertinoIcons.timer,
    'house' => CupertinoIcons.house,
    'star' => CupertinoIcons.star,
    'tag' => CupertinoIcons.tag,
    'textformat' => CupertinoIcons.textformat,
    'chart.bar' => CupertinoIcons.chart_bar,
    'archivebox' => CupertinoIcons.archivebox,
    'sun.max' => CupertinoIcons.sun_max,
    'rectangle.dashed' => CupertinoIcons.rectangle,
    'command' => CupertinoIcons.command,
    'keyboard' => CupertinoIcons.keyboard,
    'arrow.triangle.2.circlepath' => CupertinoIcons.arrow_2_circlepath,
    'arrow.clockwise' => CupertinoIcons.arrow_clockwise,
    'arrow.down.circle' => CupertinoIcons.arrow_down_circle,
    'book' || 'book.closed' => CupertinoIcons.book,
    'text.book.closed' => CupertinoIcons.doc_text,
    'arrow.up.right.square' => CupertinoIcons.arrow_up_right_square,
    _ => CupertinoIcons.slider_horizontal_3,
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
