import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';
import 'settings_category.dart';

enum SettingsControl { choice, toggle, slider, action }

/// The Dart and AppKit presenters consume this same catalogue. Identifiers,
/// accepted values, scope descriptions and labels must not drift by platform.
class SettingsItem {
  const SettingsItem(this.id, this.title, this.symbol, this.control, {
    this.options = const {}, this.detail = '', this.button = '管理…',
  });
  final String id, title, symbol, detail, button;
  final SettingsControl control;
  final Map<String, String> options;
  Map<String, Object?> toMessage() => {
    'id': id, 'title': title, 'symbol': symbol, 'kind': control.name,
    'detail': detail, 'button': button,
    if (control == SettingsControl.choice)
      'options': [for (final entry in options.entries)
        {'value': entry.key, 'label': entry.value}],
  };
}

class SettingsSection {
  const SettingsSection(this.id, this.category, this.title, this.items, {
    this.description = '',
  });
  final String id, title, description;
  final SettingsCategory category;
  final List<SettingsItem> items;
  Map<String, Object?> toMessage() => {
    'id': id, 'category': category.name, 'title': title,
    'description': description,
    'items': items.map((item) => item.toMessage()).toList(),
  };
}

const settingsSections = <SettingsSection>[
  SettingsSection('appearance', SettingsCategory.general, '外观与启动', [
    SettingsItem('appearance', '外观', 'circle.lefthalf.filled', SettingsControl.choice,
      options: {'system': '跟随系统', 'light': '浅色', 'dark': '深色'}),
    SettingsItem('startupPage', '启动页面', 'house', SettingsControl.choice,
      options: {'home': '主页', 'library': '全部漫画', 'lastRead': '上次阅读',
        'search': '搜索', 'notes': '笔记'}),
  ], description: '外观立即作用于漫笺及原生窗口，不修改 macOS 全局外观。启动页面下次启动生效。'),
  SettingsSection('system', SettingsCategory.general, '系统协调', [
    SettingsItem('fileAssociations', '漫画文件的默认打开方式', 'doc', SettingsControl.action,
      detail: '由 macOS 管理；仅在确认后更改文件关联。', button: '设置…'),
  ], description: '跟随系统时自动响应深浅色变化。减少动态效果与高对比度由系统控制，漫笺不反向改写系统设置。'),
  SettingsSection('library', SettingsCategory.general, '书库与作品', [
    SettingsItem('showPublicationStatusOnCovers', '封面连载状态', 'tag', SettingsControl.toggle),
    SettingsItem('seriesReadingStatusSource', '作品阅读状况', 'book.closed', SettingsControl.choice,
      options: {'local': '漫笺阅读记录', 'bangumi': 'Bangumi 收藏'}),
    SettingsItem('communityTagVisibility', '社区标签', 'tag', SettingsControl.choice,
      options: {'automatic': '自动（有个人标签时隐藏）', 'alwaysShow': '始终显示', 'alwaysHide': '始终隐藏'}),
  ]),
  SettingsSection('reading', SettingsCategory.reading, '默认阅读方式', [
    SettingsItem('reader.fit', '页面适应', 'arrow.up.left.and.arrow.down.right', SettingsControl.choice,
      options: {'page': '整页', 'height': '适合高度', 'width': '适合宽度'}),
    SettingsItem('reader.layout', '翻页方式', 'doc.on.doc', SettingsControl.choice,
      options: {'horizontal': '横向翻页', 'vertical': '纵向翻页', 'continuous': '连续滚动'}),
    SettingsItem('reader.direction', '阅读方向', 'arrow.left.and.right', SettingsControl.choice,
      options: {'document': '跟随原作', 'rightToLeft': '从右往左', 'leftToRight': '从左往右'}),
  ], description: '默认值只用于未单独设置偏好的作品；系列与文件夹的专属设置继续优先。'),
  SettingsSection('pages', SettingsCategory.reading, '页面显示', [
    SettingsItem('reader.doublePage', '双页显示', 'book', SettingsControl.toggle),
    SettingsItem('reader.coverAlone', '封面独立显示', 'book.closed', SettingsControl.toggle),
    SettingsItem('reader.splitWide', '宽页分半', 'rectangle.split.2x1', SettingsControl.toggle),
    SettingsItem('reader.swapSplitHalves', '交换分半顺序', 'arrow.left.arrow.right', SettingsControl.toggle),
    SettingsItem('reader.brightness', '画面亮度', 'sun.max', SettingsControl.slider),
  ], description: '画面亮度仅调整漫笺阅读画面，不改变 Mac 屏幕亮度或系统自动亮度。'),
  SettingsSection('accounts', SettingsCategory.accounts, '连接服务', [
    SettingsItem('accounts', '网盘账号', 'cloud', SettingsControl.action,
      detail: '连接网盘，在「网盘来源」浏览漫画。', button: '管理网盘账号…'),
    SettingsItem('bangumi', 'Bangumi 账号', 'star', SettingsControl.action,
      detail: '查看收藏、个人标签和追读进度。', button: '管理 Bangumi…'),
  ]),
  SettingsSection('sync', SettingsCategory.data, '同步与迁移', [
    SettingsItem('nutstoreSync', '坚果云同步', 'arrow.triangle.2.circlepath', SettingsControl.action,
      detail: '同步书库、进度、笔记和来源配置。', button: '管理坚果云同步…'),
    SettingsItem('readingSync', 'iCloud 旧版同步', 'icloud', SettingsControl.action,
      detail: '读取旧版书库和阅读进度。', button: '查看 iCloud 旧记录…'),
  ]),
  SettingsSection('files', SettingsCategory.data, '文件与存储', [
    SettingsItem('baiduUpload', '百度网盘上传', 'icloud.and.arrow.up', SettingsControl.action,
      detail: '设置上传目录，查看任务。', button: '管理上传…'),
    SettingsItem('localStorage', '空间占用与缓存', 'externaldrive', SettingsControl.action,
      detail: '清理缓存不等于删除下载漫画或笔记。', button: '管理存储…'),
  ], description: '外挂资料在单本「整理章节与资料」中管理。远端核验只做有界抽样，不能开启整本校验。'),
  SettingsSection('backup', SettingsCategory.data, '备份与恢复', [
    SettingsItem('backup', '完整资料库', 'archivebox', SettingsControl.action,
      detail: '备份书库、进度、笔记和设置。', button: '备份与恢复…'),
    SettingsItem('notes', '笔记独立备份', 'doc.text', SettingsControl.action,
      detail: '备份笔记及其附件。', button: '前往笔记…'),
  ]),
  SettingsSection('automation', SettingsCategory.data, '自动化', [
    SettingsItem('agentSettings', 'Agent 接入', 'command', SettingsControl.action,
      detail: '仅向已授权的本机客户端开放书库操作。', button: '管理 Agent 接入…'),
  ]),
];

SettingsItem? settingFor(String id) => settingsSections
    .expand((section) => section.items).where((item) => item.id == id).firstOrNull;

String settingsCategoryLabel(SettingsCategory category) => switch (category) {
  SettingsCategory.general => '通用', SettingsCategory.reading => '阅读',
  SettingsCategory.accounts => '账号', SettingsCategory.data => '数据',
};

/// One validated write path for either presenter. The stores persist before
/// notifying; a rejected write cannot make the other window show a fake value.
class SettingsMutations {
  const SettingsMutations(this.app, this.reader);
  final AppPreferencesStore app;
  final ReaderPreferencesStore reader;

  Object? value(String id) {
    if (id.startsWith('reader.')) {
      final key = id.substring(7);
      return reader.defaults.toJson()[key] ?? (key == 'direction' ? 'document' : null);
    }
    return switch (id) {
      'appearance' => app.value.theme.name,
      'startupPage' => app.value.startupPage.name,
      'communityTagVisibility' => app.value.communityTagVisibility.name,
      'seriesReadingStatusSource' => app.value.seriesReadingStatusSource.name,
      'showPublicationStatusOnCovers' => app.value.showPublicationStatusOnCovers,
      _ => null,
    };
  }

  void change(String id, Object? value) {
    final spec = settingFor(id);
    if (spec == null || spec.control == SettingsControl.action) {
      throw const FormatException('无法识别的设置');
    }
    switch (spec.control) {
      case SettingsControl.choice:
        if (value is! String || !spec.options.containsKey(value)) {
          throw const FormatException('设置值无效');
        }
      case SettingsControl.toggle:
        if (value is! bool) throw const FormatException('设置值无效');
      case SettingsControl.slider:
        if (value is! num || !value.isFinite || value < .2 || value > 1) {
          throw const FormatException('亮度值无效');
        }
      case SettingsControl.action:
        throw const FormatException('此项目不是可写设置');
    }
    if (id.startsWith('reader.')) {
      final key = id.substring(7);
      reader.setDefaults(ReaderPreferences.fromJson({
        ...reader.defaults.toJson(),
        key: key == 'direction' && value == 'document' ? null
            : key == 'brightness' ? (value as num).toDouble() : value,
      }));
      return;
    }
    switch (id) {
      case 'appearance': app.setTheme(ThemeMode.values.byName(value as String));
      case 'startupPage': app.setStartupPage(AppStartupPage.values.byName(value as String));
      case 'communityTagVisibility':
        app.setCommunityTagVisibility(CommunityTagVisibility.values.byName(value as String));
      case 'seriesReadingStatusSource':
        app.setSeriesReadingStatusSource(SeriesReadingStatusSource.values.byName(value as String));
      case 'showPublicationStatusOnCovers': app.setShowPublicationStatusOnCovers(value as bool);
      default: throw const FormatException('无法识别的设置');
    }
  }
}
