import 'dart:async';
import 'dart:io' show Platform;

import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_design/comicnotes_design.dart'
    show CNNativeGlass, CNPalette, CNSkin;
import 'package:flutter/material.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import '../../app/app_version.dart';
import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';
import 'app_shortcuts.dart';
import 'settings_category.dart';

enum SettingsControl { choice, toggle, slider, shortcut, action }

String get manjianAccountDescription =>
    tr('进度同步不上传书名。可另行同步书库、文字笔记和个人资料。未登录也能离线阅读。');

const libraryVisualSettings = {
  'libraryCoverWidth',
  'homeCoverWidth',
  'showHomeComicTitles',
  'homeProgressStyle',
  'showPublicationStatusOnCovers',
  'seriesVolumeLayout',
  'volumeReadingStyle',
};

/// The Dart and AppKit presenters consume this same catalogue. Identifiers,
/// accepted values, scope descriptions and labels must not drift by platform.
class SettingsItem {
  const SettingsItem(
    this.id,
    this.title,
    this.symbol,
    this.control, {
    this.options = const {},
    this.detail = '',
    String? button,
    this.opensLibraryDialog = false,
  }) : _button = button;
  final String id, title, symbol, detail;
  final String? _button;
  String get button => _button ?? tr('管理…');
  final SettingsControl control;
  final bool opensLibraryDialog;
  final Map<String, String> options;
  bool get available => switch (id) {
    'liquidGlass' || 'liquidGlassBackground' => CNNativeGlass.available,
    _ => true,
  };

  Map<String, Object?> toMessage() => {
    'id': id,
    'title': title,
    'symbol': symbol,
    'kind': control.name,
    'detail': detail,
    'button': button,
    if (opensLibraryDialog) 'opensLibraryDialog': true,
    if (libraryVisualSettings.contains(id)) 'preview': true,
    if (control == SettingsControl.choice)
      'options': [
        for (final entry in options.entries)
          {
            'value': entry.key,
            'label': entry.value,
            if (id == 'skin')
              ..._skinPreviewMessage(CNSkin.values.byName(entry.key)),
          },
      ],
  };
}

Map<String, String> _skinPreviewMessage(CNSkin skin) {
  String hex(Color color) => color.toARGB32().toRadixString(16).substring(2);
  final light = CNPalette.forSkin(skin, dark: false);
  final dark = CNPalette.forSkin(skin, dark: true);
  return {
    'lightCanvas': hex(light.canvas),
    'lightSidebar': hex(light.sidebar),
    'lightPanel': hex(light.surfaceElevated),
    'lightAccent': hex(light.accent),
    'lightSelected': hex(light.selected),
    'darkCanvas': hex(dark.canvas),
    'darkSidebar': hex(dark.sidebar),
    'darkPanel': hex(dark.surfaceElevated),
    'darkAccent': hex(dark.accent),
    'darkSelected': hex(dark.selected),
  };
}

class SettingsSection {
  const SettingsSection(
    this.id,
    this.category,
    this.title,
    this.items, {
    this.description = '',
  });
  final String id, title, description;
  final SettingsCategory category;
  final List<SettingsItem> items;
  Map<String, Object?> toMessage() => {
    'id': id,
    'category': category.name,
    'title': title,
    'description': description,
    'items': [
      for (final item in items)
        if (item.available) item.toMessage(),
    ],
  };
}

Map<String, String> get _languageOptions => {
  AppLanguagePreference.system.name: tr('跟随系统'),
  for (final language in AppLanguage.values) language.name: language.nativeName,
};

/// Built on each read so titles follow the current interface language.
List<SettingsSection> get settingsSections => <SettingsSection>[
  SettingsSection(
    'librarySections',
    SettingsCategory.general,
    tr('书库分区显示'),
    [
      SettingsItem(
        'showArtbookSection',
        tr('显示画集分区'),
        'photo.on.rectangle',
        SettingsControl.toggle,
      ),
      SettingsItem(
        'showLightNovelSection',
        tr('显示轻小说分区'),
        'text.book.closed',
        SettingsControl.toggle,
      ),
    ],
    description: tr('关闭后会隐藏侧栏分区入口，以及主页、媒体库和欲读清单中的同类作品。书籍、笔记和进度会保留，可随时在这里重新显示。'),
  ),
  SettingsSection(
    'optionalModules',
    SettingsCategory.general,
    tr('可选模块'),
    [
      SettingsItem(
        'lightNovelModule',
        tr('轻小说模块'),
        'text.book.closed',
        SettingsControl.action,
        detail: tr('配置轻小说的卷册管理、译本信息、文字摘录和段落笔记。'),
        button: tr('管理模块…'),
      ),
    ],
    description: tr('按需要启用内置模块，停用后保留阅读资料。'),
  ),
  SettingsSection(
    'appearance',
    SettingsCategory.general,
    tr('外观与启动'),
    [
      SettingsItem(
        'language',
        tr('界面语言'),
        'globe',
        SettingsControl.choice,
        options: _languageOptions,
        detail: tr('切换后立即生效。跟随系统时，系统首选语言为日语则显示日语，否则显示简体中文。'),
      ),
      SettingsItem(
        'appearance',
        tr('外观'),
        'circle.lefthalf.filled',
        SettingsControl.choice,
        options: {'system': tr('跟随系统'), 'light': tr('浅色'), 'dark': tr('深色')},
      ),
      SettingsItem(
        'skin',
        tr('界面配色'),
        'paintpalette',
        SettingsControl.choice,
        options: {
          'classic': tr('经典'),
          'paper': tr('暖纸'),
          'fjord': tr('雾海'),
          'moss': tr('苔绿'),
          'lavender': tr('藤紫'),
          'rose': tr('晚霞'),
          'graphite': tr('石墨'),
          'lagoon': tr('青瓷'),
          'persimmon': tr('柿红'),
          'indigo': tr('群青'),
          'matcha': tr('抹茶'),
          'amber': tr('琥珀'),
          'sakura': tr('樱雪'),
          'ocean': tr('星海'),
        },
      ),
      SettingsItem(
        'liquidGlass',
        tr('液态玻璃'),
        'rectangle.on.rectangle',
        SettingsControl.toggle,
        detail: tr('在支持的系统上，为漫画阅读留白和界面控件使用液态玻璃。'),
      ),
      SettingsItem(
        'liquidGlassBackground',
        tr('液态玻璃背景'),
        'macwindow',
        SettingsControl.toggle,
        detail: tr('为漫笺窗口背景使用系统液态玻璃材质。'),
      ),
      SettingsItem(
        'startupPage',
        tr('启动页面'),
        'house',
        SettingsControl.choice,
        options: {
          'home': tr('主页'),
          'library': tr('全部漫画'),
          'lastRead': tr('上次阅读'),
          'search': tr('搜索'),
          'notes': tr('笔记'),
        },
      ),
    ],
    description: tr('外观立即作用于漫笺及应用窗口。启动页面下次启动生效。'),
  ),
  SettingsSection(
    'system',
    SettingsCategory.general,
    tr('系统协调'),
    [
      SettingsItem(
        'fileAssociations',
        tr('漫画文件的默认打开方式'),
        'doc',
        SettingsControl.action,
        detail: tr('由系统管理，确认后可更改文件关联。'),
        button: tr('设置…'),
      ),
    ],
    description: tr('跟随系统时自动响应深浅色变化。减少动态效果与高对比度由系统控制，漫笺不反向改写系统设置。'),
  ),
  SettingsSection(
    'library',
    SettingsCategory.general,
    tr('书库与作品'),
    [
      SettingsItem(
        'libraryCoverWidth',
        tr('书库封面尺寸'),
        'rectangle.portrait',
        SettingsControl.choice,
        options: {
          '128': tr('小'),
          '160': tr('中'),
          '200': tr('大'),
          '240': tr('特大'),
        },
      ),
      SettingsItem(
        'sidebarIconsOnly',
        tr('侧栏只显示图标'),
        'sidebar.left',
        SettingsControl.toggle,
      ),
      SettingsItem(
        'homeLayout',
        tr('主页布局'),
        'house',
        SettingsControl.choice,
        options: {
          for (final layout in HomeLayout.values) layout.name: layout.label,
        },
      ),
      SettingsItem(
        'homeCoverWidth',
        tr('主页封面尺寸'),
        'rectangle.portrait',
        SettingsControl.choice,
        options: {
          '128': tr('小'),
          '160': tr('中'),
          '200': tr('大'),
          '240': tr('特大'),
        },
        detail: tr('适用于主页的封面书架区域。'),
      ),
      SettingsItem(
        'showHomeComicTitles',
        tr('主页显示漫画名称'),
        'textformat',
        SettingsControl.toggle,
        detail: tr('控制其他封面布局的作品名。桌面封面书架和紧凑列表始终显示作品名。'),
      ),
      SettingsItem(
        'homeProgressStyle',
        tr('主页阅读进度'),
        'chart.bar',
        SettingsControl.choice,
        options: {'bar': tr('进度条与页码'), 'percentage': tr('百分比')},
        detail: tr('桌面封面书架始终显示细进度条。选「进度条与页码」可悬停续读卡查看页码。'),
      ),
      SettingsItem(
        'showPublicationStatusOnCovers',
        tr('封面连载状态'),
        'tag',
        SettingsControl.toggle,
      ),
      SettingsItem(
        'seriesReadingStatusSource',
        tr('作品阅读状况'),
        'book.closed',
        SettingsControl.choice,
        options: {'local': tr('漫笺阅读记录'), 'bangumi': tr('Bangumi 收藏')},
      ),
      SettingsItem(
        'seriesVolumeCountMode',
        tr('库内卷数统计'),
        'number',
        SettingsControl.choice,
        options: {
          'allEditions': tr('累计所有版本'),
          'largestEdition': tr('取卷数最多的版本'),
        },
      ),
      SettingsItem(
        'communityTagVisibility',
        tr('社区标签'),
        'tag',
        SettingsControl.choice,
        options: {
          'automatic': tr('自动（有个人标签时隐藏）'),
          'alwaysShow': tr('始终显示'),
          'alwaysHide': tr('始终隐藏'),
        },
      ),
      SettingsItem(
        'communityTagLimit',
        tr('Bangumi 社区标签数量'),
        'tag',
        SettingsControl.choice,
        options: {
          'five': tr('5 个'),
          'eight': tr('8 个'),
          'ten': tr('10 个'),
          'fifteen': tr('15 个'),
          'twenty': tr('20 个'),
          'all': tr('全部'),
        },
        detail: tr('限制作品详情中显示的 Bangumi 社区标签数量。'),
      ),
    ],
    description: tr('主页和书库的封面尺寸分别设置。'),
  ),
  SettingsSection(
    'series',
    SettingsCategory.general,
    tr('系列详情'),
    [
      SettingsItem(
        'seriesDetailStyle',
        tr('详情样式'),
        'rectangle.on.rectangle',
        SettingsControl.choice,
        options: {
          for (final style in SeriesDetailStyle.values) style.name: style.label,
        },
        detail: tr('经典详情保留资料栏；沉浸详情按阅读、资源、资料和笔记分为四页。'),
      ),
      SettingsItem(
        'seriesVolumesPerPage',
        tr('每页卷册数'),
        'number',
        SettingsControl.choice,
        options: {
          '10': tr('10 卷'),
          '20': tr('20 卷'),
          '50': tr('50 卷'),
          '100': tr('100 卷'),
        },
      ),
      SettingsItem(
        'seriesVolumeLayout',
        tr('卷册布局'),
        'rectangle.grid.1x2',
        SettingsControl.choice,
        options: {
          for (final layout in SeriesVolumeLayout.values)
            layout.name: layout.label,
        },
        detail: tr('用于经典详情及「卷册与资源」；阅读首页的卷册封面尺寸单独保存。'),
      ),
      SettingsItem(
        'volumeReadingStyle',
        tr('卷册阅读状态'),
        'circlebadge',
        SettingsControl.choice,
        options: {'buttons': tr('状态按钮'), 'tinted': tr('背景色与文字')},
      ),
      SettingsItem(
        'seriesDescriptionPosition',
        tr('作品简介'),
        'text.alignleft',
        SettingsControl.choice,
        options: {
          'aboveVolumes': tr('卷册列表上方'),
          'belowVolumes': tr('卷册列表下方'),
          'hidden': tr('隐藏'),
        },
        detail: tr('位置用于经典详情；阅读首页显示简短简介，也遵循「隐藏」设置。'),
      ),
      SettingsItem(
        'seriesResourceOverviewPosition',
        tr('资源概览'),
        'square.stack',
        SettingsControl.choice,
        options: {
          'aboveVolumes': tr('卷册列表上方'),
          'belowVolumes': tr('卷册列表下方'),
          'hidden': tr('隐藏'),
        },
        detail: tr('位置用于经典详情；沉浸详情的资源概览集中在「卷册与资源」。'),
      ),
    ],
    description: tr('「卷册与资源」的自适应卡片随可用宽度显示一至四列。按卷号排序时，同卷的相邻版本尽量放在同一页。'),
  ),
  SettingsSection('about', SettingsCategory.general, tr('关于'), [
    SettingsItem(
      'appVersion',
      tr('当前版本'),
      'info.circle',
      SettingsControl.action,
      detail: trf('漫笺 {version}', {'version': manjianVersionInfo()}),
      button: tr('复制信息'),
    ),
    SettingsItem(
      'appUpdate',
      tr('软件更新'),
      'arrow.down.circle',
      SettingsControl.action,
      detail: tr('检查更新并从漫笺的 GitHub 发布页下载安装包。'),
      button: tr('检查更新…'),
    ),
    SettingsItem(
      'thirdPartyLicenses',
      tr('第三方许可'),
      'doc.text',
      SettingsControl.action,
      detail: tr('查看依赖组件的许可与资源出处。'),
      button: tr('查看…'),
      opensLibraryDialog: true,
    ),
  ]),
  SettingsSection(
    'reading',
    SettingsCategory.reading,
    tr('默认阅读方式'),
    [
      SettingsItem(
        'reader.fit',
        tr('页面适应'),
        'arrow.up.left.and.arrow.down.right',
        SettingsControl.choice,
        options: {'page': tr('整页'), 'height': tr('适合高度'), 'width': tr('适合宽度')},
      ),
      SettingsItem(
        'reader.layout',
        tr('翻页方式'),
        'doc.on.doc',
        SettingsControl.choice,
        options: {
          'horizontal': tr('横向翻页'),
          'vertical': tr('纵向翻页'),
          'continuous': tr('连续滚动'),
        },
      ),
      SettingsItem(
        'reader.turnEffect',
        tr('翻页特效'),
        'book.pages',
        SettingsControl.choice,
        options: {
          'slide': tr('滑动'),
          'curl': tr('仿真翻页'),
          'fade': tr('淡入淡出'),
          'none': tr('无特效'),
        },
      ),
      SettingsItem(
        'reader.direction',
        tr('阅读方向'),
        'arrow.left.and.right',
        SettingsControl.choice,
        options: {
          'document': tr('跟随原作'),
          'rightToLeft': tr('从右往左'),
          'leftToRight': tr('从左往右'),
        },
      ),
    ],
    description: tr('默认值只用于未单独设置偏好的作品；系列与文件夹的专属设置继续优先。'),
  ),
  SettingsSection('readerControls', SettingsCategory.reading, tr('阅读工具栏'), [
    SettingsItem(
      'readerControlsAutoHideSeconds',
      tr('工具栏自动隐藏'),
      'timer',
      SettingsControl.choice,
      options: {
        '2': tr('2 秒'),
        '3': tr('3 秒'),
        '5': tr('5 秒'),
        '10': tr('10 秒'),
      },
      detail: Platform.isMacOS
          ? tr('在 Mac 上打开阅读器时，或点击画面中央显示工具栏后，经过这段空闲时间自动隐藏。')
          : tr('打开阅读器或点击画面中央显示工具栏后，经过这段空闲时间自动隐藏。'),
    ),
  ]),
  SettingsSection('readingContinuation', SettingsCategory.reading, tr('跨卷阅读'), [
    SettingsItem(
      'continueOnLocalVolumeEndTurn',
      continueOnLocalVolumeEndTurnLabel,
      'arrow.right.to.line',
      SettingsControl.toggle,
    ),
  ]),
  SettingsSection(
    'pages',
    SettingsCategory.reading,
    tr('页面显示'),
    [
      SettingsItem(
        'reader.doublePage',
        tr('双页显示'),
        'book',
        SettingsControl.toggle,
      ),
      SettingsItem(
        'reader.coverAlone',
        tr('封面独立显示'),
        'book.closed',
        SettingsControl.toggle,
      ),
      SettingsItem(
        'reader.splitWide',
        tr('宽页分半'),
        'rectangle.split.2x1',
        SettingsControl.toggle,
      ),
      SettingsItem(
        'reader.swapSplitHalves',
        tr('交换分半顺序'),
        'arrow.left.arrow.right',
        SettingsControl.toggle,
      ),
      SettingsItem(
        'reader.tone',
        tr('页面色调'),
        'paintpalette',
        SettingsControl.choice,
        options: {
          'original': tr('原色'),
          'paper': tr('暖纸'),
          'kindle': tr('仿 Kindle'),
        },
      ),
      SettingsItem(
        'reader.brightness',
        tr('画面亮度'),
        'sun.max',
        SettingsControl.slider,
      ),
      SettingsItem(
        'reader.annotationDisplay',
        tr('笔记标注显示'),
        'rectangle.dashed',
        SettingsControl.choice,
        options: {
          for (final mode in ReaderAnnotationDisplay.values)
            mode.name: mode.label,
        },
        detail: tr('默认应用于未单独设置标注显示的作品。'),
      ),
    ],
    description: Platform.isMacOS
        ? tr('画面亮度仅调整漫笺阅读画面，不改变 Mac 屏幕亮度或系统自动亮度。')
        : tr('画面亮度仅调整漫笺阅读画面，不改变设备屏幕亮度或系统自动亮度。'),
  ),
  SettingsSection('translation', SettingsCategory.reading, tr('翻译与日文阅读辅助'), [
    SettingsItem(
      'deeplSettings',
      tr('DeepL 翻译'),
      'character.bubble',
      SettingsControl.action,
      detail: tr('选择 DeepL API Free 或 Pro，管理 API 密钥。'),
      button: tr('配置 DeepL…'),
      opensLibraryDialog: true,
    ),
    SettingsItem(
      'aiTranslationSettings',
      tr('AI 翻译与讲解'),
      'sparkles',
      SettingsControl.action,
      detail: tr('配置 DeepSeek 或兼容服务的 API 地址、模型、密钥和提示词。'),
      button: tr('配置 AI 服务…'),
      opensLibraryDialog: true,
    ),
  ]),
  SettingsSection('accounts', SettingsCategory.accounts, tr('连接服务'), [
    SettingsItem(
      'accounts',
      tr('网盘账号'),
      'cloud',
      SettingsControl.action,
      detail: tr('连接网盘，在「网盘来源」浏览漫画。'),
      button: tr('管理网盘账号'),
    ),
    SettingsItem(
      'opdsConnections',
      tr('OPDS 在线书库'),
      'globe',
      SettingsControl.action,
      detail: tr('添加连接、修改名称、更新登录凭据或断开连接。'),
      button: tr('管理连接…'),
      opensLibraryDialog: true,
    ),
    SettingsItem(
      'bangumi',
      tr('Bangumi 账号'),
      'star',
      SettingsControl.action,
      detail: tr('查看收藏、个人标签和追读进度。'),
      button: tr('管理 Bangumi'),
    ),
    SettingsItem(
      'kindle',
      tr('发送到 Kindle'),
      'paperplane',
      SettingsControl.action,
      detail: tr('使用 QQ 邮箱授权码发送漫画 EPUB。'),
      button: tr('配置发件'),
    ),
  ]),
  SettingsSection('sync', SettingsCategory.data, tr('同步与迁移'), [
    SettingsItem(
      'manjianAccount',
      tr('漫笺账号'),
      'person.crop.circle',
      SettingsControl.action,
      detail: manjianAccountDescription,
      button: tr('管理漫笺账号…'),
    ),
    SettingsItem(
      'icloudDriveSync',
      tr('iCloud Drive 同步'),
      'icloud',
      SettingsControl.action,
      detail: tr('同步 Mac、iPhone 和 iPad 的书库、阅读进度、图文笔记。'),
      button: tr('管理 iCloud Drive 同步…'),
    ),
    SettingsItem(
      'nutstoreSync',
      tr('坚果云同步'),
      'arrow.triangle.2.circlepath',
      SettingsControl.action,
      detail: tr('同步书库、进度、笔记和来源配置。'),
      button: tr('管理坚果云同步…'),
    ),
    SettingsItem(
      'nutstoreSyncNow',
      tr('立即同步坚果云'),
      'arrow.clockwise',
      SettingsControl.action,
      detail: tr('立即合并本机与远端的书库、进度、笔记和来源配置。'),
      button: tr('同步'),
    ),
  ]),
  SettingsSection(
    'files',
    SettingsCategory.data,
    tr('文件与存储'),
    [
      SettingsItem(
        'baiduUpload',
        tr('百度网盘上传'),
        'icloud.and.arrow.up',
        SettingsControl.action,
        detail: tr('设置上传目录，查看任务。'),
        button: tr('管理上传…'),
      ),
      SettingsItem(
        'libraryFolders',
        tr('资料文件夹'),
        'folder',
        SettingsControl.action,
        detail: tr('分别选择漫画下载位置和可直接打开的 Markdown 笔记目录。'),
        button: tr('管理资料文件夹…'),
      ),
      SettingsItem(
        'localStorage',
        tr('空间占用与缓存'),
        'externaldrive',
        SettingsControl.action,
        detail: tr('查看存储占用、设置自动缓存上限或手动清理缓存。'),
        button: tr('管理存储…'),
      ),
      SettingsItem(
        'privacySpace',
        tr('隐藏的作品'),
        'lock',
        SettingsControl.action,
        detail: tr('输入 PIN 后查看隐藏的作品。'),
        button: tr('打开…'),
      ),
    ],
    description: tr('外挂资料在单本「整理章节与资料」中管理。远端核验只做有界抽样，不能开启整本校验。'),
  ),
  SettingsSection('backup', SettingsCategory.data, tr('备份与恢复'), [
    SettingsItem(
      'backup',
      tr('完整资料库'),
      'archivebox',
      SettingsControl.action,
      detail: tr('备份书库、进度、笔记和设置。'),
      button: tr('备份与恢复…'),
    ),
    SettingsItem(
      'notes',
      tr('笔记独立备份'),
      'doc.text',
      SettingsControl.action,
      detail: tr('备份笔记及其附件。'),
      button: tr('前往笔记…'),
    ),
  ]),
  SettingsSection('automation', SettingsCategory.data, tr('自动化'), [
    SettingsItem(
      'agentSettings',
      tr('Agent 接入'),
      'command',
      SettingsControl.action,
      detail: tr('仅向已授权的本机客户端开放书库操作。'),
      button: tr('管理 Agent 接入…'),
    ),
  ]),
  SettingsSection('appShortcuts', SettingsCategory.shortcuts, tr('应用快捷键'), [
    for (final action in AppShortcut.values)
      if (action.reader == null)
        SettingsItem(
          action.settingId,
          action.label,
          'keyboard',
          SettingsControl.shortcut,
        ),
  ]),
  SettingsSection(
    'readerShortcuts',
    SettingsCategory.shortcuts,
    tr('阅读快捷键'),
    [
      for (final action in AppShortcut.values)
        if (action.reader != null)
          SettingsItem(
            action.settingId,
            action.label,
            'keyboard',
            SettingsControl.shortcut,
          ),
    ],
    description: tr('默认翻页方向随漫画的阅读方向切换。每项可单独更改、停用或恢复默认。'),
  ),
  SettingsSection('help', SettingsCategory.help, tr('帮助与指南'), [
    SettingsItem(
      'userGuide',
      tr('应用内使用说明'),
      'book',
      SettingsControl.action,
      detail: tr('离线查阅导入、阅读、整理、笔记、同步与备份等操作。'),
      button: tr('查看指南…'),
      opensLibraryDialog: true,
    ),
    SettingsItem(
      'guideWebsite',
      tr('说明网站'),
      'arrow.up.right.square',
      SettingsControl.action,
      detail: tr('在浏览器查看图文指南。私密站点需有访问权限的 ChatGPT 账号。'),
      button: tr('打开网站'),
    ),
  ]),
];

SettingsItem? settingFor(String id) => settingsSections
    .expand((section) => section.items)
    .where((item) => item.id == id)
    .firstOrNull;

String settingsCategoryLabel(SettingsCategory category) => switch (category) {
  SettingsCategory.general => tr('通用'),
  SettingsCategory.reading => tr('阅读'),
  SettingsCategory.accounts => tr('账号'),
  SettingsCategory.data => tr('数据'),
  SettingsCategory.shortcuts => tr('快捷键'),
  SettingsCategory.help => tr('帮助'),
};

/// One validated write path for either presenter. The stores persist before
/// notifying; a rejected write cannot make the other window show a fake value.
class SettingsMutations {
  const SettingsMutations(this.app, this.reader);
  final AppPreferencesStore app;
  final ReaderPreferencesStore reader;

  Object? value(String id) {
    if (id.startsWith('reader.')) {
      return _readerValues()[id.substring(7)];
    }
    // Choice widgets use string keys, including options with numeric values.
    return switch ((id, _appValue(app.value, id))) {
      ('libraryCoverWidth' || 'homeCoverWidth', final double width) =>
        width.toInt().toString(),
      (
        'readerControlsAutoHideSeconds' || 'seriesVolumesPerPage',
        final int count,
      ) =>
        count.toString(),
      (_, final value) => value,
    };
  }

  Map<String, Object?> snapshotValues() {
    final preferences = app.value;
    return {
      for (final section in settingsSections)
        for (final item in section.items)
          if (item.control != SettingsControl.action &&
              !item.id.startsWith('reader.'))
            item.id: _appValue(preferences, item.id),
      'reader': _readerValues(),
    };
  }

  Map<String, Object?> _readerValues() {
    final defaults = reader.defaults;
    return {
      ...defaults.toJson(),
      'direction': defaults.direction ?? 'document',
    };
  }

  static Object? _appValue(AppPreferences preferences, String id) {
    if (AppShortcut.forSetting(id) case final action?) {
      return action.display(preferences.shortcuts);
    }
    return switch (id) {
      'language' => preferences.language.name,
      'appearance' => preferences.theme.name,
      'skin' => preferences.skin.name,
      'liquidGlass' => preferences.liquidGlass,
      'liquidGlassBackground' => preferences.liquidGlassBackground,
      'sidebarIconsOnly' => preferences.sidebarIconsOnly,
      'showArtbookSection' => preferences.showArtbookSection,
      'showLightNovelSection' => preferences.showLightNovelSection,
      'readerControlsAutoHideSeconds' =>
        preferences.readerControlsAutoHideSeconds,
      'continueOnLocalVolumeEndTurn' =>
        preferences.continueOnLocalVolumeEndTurn,
      'volumeReadingStyle' => preferences.volumeReadingStyle.name,
      'startupPage' => preferences.startupPage.name,
      'communityTagVisibility' => preferences.communityTagVisibility.name,
      'communityTagLimit' => preferences.communityTagLimit.name,
      'libraryCoverWidth' => preferences.libraryCoverWidth,
      'homeLayout' => preferences.homeLayout.name,
      'homeCoverWidth' => preferences.homeCoverWidth,
      'showHomeComicTitles' => preferences.showHomeComicTitles,
      'homeProgressStyle' => preferences.homeProgressStyle.name,
      'seriesVolumeCountMode' => preferences.seriesVolumeCountMode.name,
      'seriesDetailStyle' => preferences.seriesDetailStyle.name,
      'seriesVolumesPerPage' => preferences.seriesVolumesPerPage,
      'seriesVolumeLayout' => preferences.seriesVolumeLayout.name,
      'seriesDescriptionPosition' => preferences.seriesDescriptionPosition.name,
      'seriesResourceOverviewPosition' =>
        preferences.seriesResourceOverviewPosition.name,
      'seriesReadingStatusSource' => preferences.seriesReadingStatusSource.name,
      'showPublicationStatusOnCovers' =>
        preferences.showPublicationStatusOnCovers,
      _ => null,
    };
  }

  FutureOr<void> change(String id, Object? value) {
    final spec = settingFor(id);
    if (spec == null ||
        !spec.available ||
        spec.control == SettingsControl.action) {
      throw FormatException(tr('无法识别的设置'));
    }
    Object? normalized = value;
    switch (spec.control) {
      case SettingsControl.choice:
        normalized = switch (id) {
          'libraryCoverWidth' || 'homeCoverWidth' when value is num =>
            value.isFinite && value == value.toInt()
                ? value.toInt().toString()
                : throw FormatException(tr('设置值无效')),
          'seriesVolumesPerPage' when value is int => value.toString(),
          _ => value,
        };
        if (normalized is! String || !spec.options.containsKey(normalized)) {
          throw FormatException(tr('设置值无效'));
        }
      case SettingsControl.toggle:
        if (value is! bool) throw FormatException(tr('设置值无效'));
      case SettingsControl.slider:
        if (value is! num || !value.isFinite || value < .2 || value > 1) {
          throw FormatException(tr('亮度值无效'));
        }
      case SettingsControl.shortcut:
        app.setShortcut(AppShortcut.forSetting(id)!, value);
        return null;
      case SettingsControl.action:
        throw FormatException(tr('此项目不是可写设置'));
    }
    if (id.startsWith('reader.')) {
      final key = id.substring(7);
      if (key == 'annotationDisplay') {
        return reader.commitDefaults(
          (current) => current.withAnnotationDisplay(
            ReaderAnnotationDisplay.values.byName(normalized as String),
          ),
          annotationOnly: true,
        );
      }
      return reader.commitDefaults(
        (current) => ReaderPreferences.fromJson({
          ...current.toJson(),
          key: key == 'direction' && normalized == 'document'
              ? null
              : key == 'brightness'
              ? (normalized as num).toDouble()
              : normalized,
        }),
      );
    }
    switch (id) {
      case 'language':
        app.setLanguage(AppLanguagePreference.parse(normalized));
      case 'appearance':
        app.setTheme(ThemeMode.values.byName(normalized as String));
      case 'skin':
        app.setSkin(CNSkin.values.byName(normalized as String));
      case 'liquidGlass':
        app.setLiquidGlass(normalized as bool);
      case 'liquidGlassBackground':
        app.setLiquidGlassBackground(normalized as bool);
      case 'sidebarIconsOnly':
        app.setSidebarIconsOnly(normalized as bool);
      case 'showArtbookSection':
        app.setShowArtbookSection(normalized as bool);
      case 'showLightNovelSection':
        app.setShowLightNovelSection(normalized as bool);
      case 'readerControlsAutoHideSeconds':
        app.setReaderControlsAutoHideSeconds(int.parse(normalized as String));
      case 'continueOnLocalVolumeEndTurn':
        app.setContinueOnLocalVolumeEndTurn(normalized as bool);
      case 'volumeReadingStyle':
        app.setVolumeReadingStyle(
          VolumeReadingStyle.values.byName(normalized as String),
        );
      case 'startupPage':
        app.setStartupPage(AppStartupPage.values.byName(normalized as String));
      case 'communityTagVisibility':
        app.setCommunityTagVisibility(
          CommunityTagVisibility.values.byName(normalized as String),
        );
      case 'communityTagLimit':
        app.setCommunityTagLimit(
          CommunityTagLimit.values.byName(normalized as String),
        );
      case 'libraryCoverWidth':
        app.setLibraryCoverWidth(double.parse(normalized as String));
      case 'homeLayout':
        app.setHomeLayout(HomeLayout.values.byName(normalized as String));
      case 'homeCoverWidth':
        app.setHomeCoverWidth(double.parse(normalized as String));
      case 'showHomeComicTitles':
        app.setShowHomeComicTitles(normalized as bool);
      case 'homeProgressStyle':
        app.setHomeProgressStyle(
          HomeProgressStyle.values.byName(normalized as String),
        );
      case 'seriesVolumeCountMode':
        app.setSeriesVolumeCountMode(
          SeriesVolumeCountMode.values.byName(normalized as String),
        );
      case 'seriesDetailStyle':
        app.setSeriesDetailStyle(
          SeriesDetailStyle.values.byName(normalized as String),
        );
      case 'seriesVolumesPerPage':
        app.setSeriesVolumesPerPage(int.parse(normalized as String));
      case 'seriesVolumeLayout':
        app.setSeriesVolumeLayout(
          SeriesVolumeLayout.values.byName(normalized as String),
        );
      case 'seriesDescriptionPosition':
        app.setSeriesDescriptionPosition(
          SeriesInfoPosition.values.byName(normalized as String),
        );
      case 'seriesResourceOverviewPosition':
        app.setSeriesResourceOverviewPosition(
          SeriesInfoPosition.values.byName(normalized as String),
        );
      case 'seriesReadingStatusSource':
        app.setSeriesReadingStatusSource(
          SeriesReadingStatusSource.values.byName(normalized as String),
        );
      case 'showPublicationStatusOnCovers':
        app.setShowPublicationStatusOnCovers(normalized as bool);
      default:
        throw FormatException(tr('无法识别的设置'));
    }
    return null;
  }
}
