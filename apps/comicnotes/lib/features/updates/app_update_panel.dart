import 'dart:async';
import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/series_web_link.dart';
import 'app_update.dart';

enum _Action { check, download, install, website }

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

/// Both settings surfaces share one state machine. Never interpret a delayed
/// second click on "Download" as consent to install a newly verified package.
class _UpdateSession extends ChangeNotifier {
  _UpdateSession(this.service);
  final OfficialUpdates service;
  AppRelease? _release;
  UpdateFile? _file;
  _Action? _active;
  Future<void>? _task;
  bool _done = false, _opened = false, _closed = false;
  String? _error;
  int _received = 0;

  bool get installing => _active == _Action.install;
  bool get checking => _active == _Action.check;
  bool get downloading => _active == _Action.download;
  double get progress => _received / _release!.package!.size;

  _Action? get action {
    if (_active != null || _opened) return null;
    if (!_done) return _Action.check;
    if (_release == null) return null;
    if (_release!.package == null) return _Action.website;
    if (_file == null) return _Action.download;
    return _Action.install;
  }

  String get current => trf('当前版本　{version}（构建 {build}）', {
    'version': service.currentVersion,
    'build': service.currentBuild,
  });

  String get status {
    if (checking) return tr('正在检查新版本…');
    if (installing) return tr('正在打开系统安装程序…');
    if (_opened) return tr('已打开安装程序，请按系统提示完成更新。');
    if (!_done) return tr('未能检查更新');
    if (_release == null) return tr('已是最新版本');
    if (downloading) {
      if (_received == _release!.package!.size) return tr('正在校验安装包…');
      return trf('正在下载　{percent}%（{done} / {total} MB）', {
        'percent': (progress * 100).floor(),
        'done': _mb(_received),
        'total': _mb(_release!.package!.size),
      });
    }
    if (_file != null) return tr('安装包已通过 SHA-256 校验');
    return tr('发现新版本');
  }

  String get detail {
    final release = _release;
    if (release == null || _opened || downloading || installing) return '';
    if (release.package == null) {
      return switch (service.platform) {
        'ios' => tr('请在电脑上下载 IPA，沿用原来的开发者账号和应用标识签名后覆盖安装。'),
        'macos' => tr('这个版本仅提供 DMG，请下载并将漫笺拖到「应用程序」中替换旧版。'),
        _ => tr('请到漫笺发布页查看适用于此设备的安装方式。'),
      };
    }
    if (_file == null) {
      return trf('安装包大小约 {size} MB。下载完成后，你可以选择是否安装。', {
        'size': _mb(release.package!.size),
      });
    }
    return switch (service.platform) {
      'macos' => tr('请先保存工作。漫笺将退出，系统安装程序会引导你更新「应用程序」里的漫笺。安装包未经 Apple 公证。'),
      'windows' => tr('请先保存工作。漫笺将退出，请在安装程序中沿用原目录。此安装包未做 Windows 代码签名。'),
      _ => tr('请按系统提示更新现有应用。如果签名不匹配，请保留原应用和资料。'),
    };
  }

  String get actionLabel => switch (action) {
    _Action.check => tr('重新检查'),
    _Action.download => tr('下载更新'),
    _Action.install => service.platform == 'android' ? tr('安装更新') : tr('退出并安装'),
    _Action.website => tr('前往发布页'),
    null => '',
  };

  List<String> get lines => [
    current,
    if (_release case final release?)
      trf('新版本　{version}（构建 {build}）', {
        'version': release.version,
        'build': release.build,
      }),
    if (detail.isNotEmpty) detail,
    ?_error,
  ];

  void run(_Action requested) {
    if (action != requested || _closed) return;
    _active = requested;
    _error = null;
    _received = 0;
    notifyListeners();
    _task = _perform(requested);
  }

  Future<void> _perform(_Action requested) async {
    try {
      switch (requested) {
        case _Action.check:
          _release = await service.check();
          _done = true;
        case _Action.website:
          if (!await openSeriesWebLink(_release!.webPage)) {
            _error = tr('无法打开发布页，请稍后重试。');
          }
        case _Action.download:
          _file = await service.download(_release!, (count) {
            if (_closed) return;
            final previous = (progress * 100).floor();
            _received = count;
            if ((progress * 100).floor() != previous) notifyListeners();
          });
        case _Action.install:
          await _file!.install();
          _opened = true;
      }
    } catch (error) {
      if (error is FormatException ||
          error is PlatformException && error.code == 'invalid_package') {
        await _file?.discard();
        _file = null;
        _error = tr('版本信息或安装包校验失败，已停止更新。请重新检查。');
        _release = null;
        _done = false;
      } else if (error is PlatformException && error.code == 'permission') {
        _error = tr('请在系统设置中允许漫笺安装应用，返回后再点「安装更新」。');
      } else if (error is PlatformException &&
          error.code == 'unsupported' &&
          service.platform == 'macos') {
        _error = tr('请从「应用程序」文件夹运行漫笺，再尝试覆盖更新。');
      } else if (installing) {
        _error = tr('未能打开安装程序，请确认系统权限后重试。');
      } else if (error is FileSystemException) {
        _error = tr('安装包写入失败，请检查设备的可用空间。');
      } else {
        _error = tr('无法从 GitHub 获取更新，请检查网络后重试。');
      }
    } finally {
      _active = null;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> close() async {
    _closed = true;
    service.cancel();
    await _task;
    await _file?.discard();
    dispose();
  }
}

Future<void> showAppUpdateDialog(
  BuildContext context, {
  OfficialUpdates? service,
}) async {
  final state = _UpdateSession(service ?? OfficialUpdates())
    ..run(_Action.check);
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => ListenableBuilder(
        listenable: state,
        builder: (context, _) => PopScope(
          canPop: !state.installing,
          child: CNDialog(
            title: Text(tr('软件更新')),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Text(
                    state.status,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (state.downloading || state.checking)
                    LinearProgressIndicator(
                      value: state.downloading ? state.progress : null,
                    ),
                  for (final line in state.lines) Text(line),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: state.installing
                    ? null
                    : () => Navigator.pop(dialog),
                child: Text(state.downloading ? tr('取消下载') : tr('完成')),
              ),
              if (state.action case final action?)
                CNDialogAction.primary(
                  onPressed: () => state.run(action),
                  child: Text(state.actionLabel),
                ),
            ],
          ),
        ),
      ),
    );
  } finally {
    await state.close();
  }
}

Future<void> showNativeAppUpdateDialog({OfficialUpdates? service}) async {
  final state = _UpdateSession(service ?? OfficialUpdates())
    ..run(_Action.check);
  List<Map<String, Object?>> items() => [
    {'type': 'heading', 'label': state.status, 'busy': state.installing},
    for (final line in state.lines) {'label': line},
    if (state.action case final action?)
      {'type': 'button', 'id': action.name, 'label': state.actionLabel},
    if (state.downloading)
      {'type': 'button', 'id': 'cancel', 'label': tr('取消下载')},
  ];
  late final CNNativePanel panel;
  panel = CNNativePanel(
    title: tr('软件更新'),
    closeLabel: tr('完成'),
    parentSettings: true,
    items: items(),
    onAction: (id, _) async {
      if (id == 'cancel' && state.downloading) {
        await panel.close();
      } else if (state.action case final action? when action.name == id) {
        state.run(action);
      }
    },
  );
  void update() {
    unawaited(panel.update(items()).catchError((Object _) {}));
  }

  state.addListener(update);
  try {
    await panel.show();
  } finally {
    state.removeListener(update);
    await state.close();
  }
}
