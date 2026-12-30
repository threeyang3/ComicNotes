import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'library_startup.dart';
import 'startup_progress.dart';

/// Paint the startup screen before opening SQLite or checking offline files.
class AppBootstrap extends StatefulWidget {
  const AppBootstrap({
    super.key,
    required this.initialize,
    required this.errorMessage,
    this.canCancelPendingRestore,
    this.cancelPendingRestore,
  });

  final Future<Widget> Function(ValueChanged<StartupProgress>) initialize;
  final String Function() errorMessage;
  final Future<bool> Function()? canCancelPendingRestore;
  final Future<void> Function()? cancelPendingRestore;

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  Widget? _app;
  final _progress = ValueNotifier(
    const StartupProgress(StartupStage.preparing),
  );
  int _attempt = 0;
  String? _failure;
  bool _canCancelRestore = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    AppLocale.current = resolveDeviceLanguage(
      WidgetsBinding.instance.platformDispatcher.locales.map(
        (locale) => locale.toLanguageTag(),
      ),
    );
    AppLocale.addListener(_onLanguageChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initialize());
    });
  }

  void _onLanguageChanged() {
    // Startup paints before preferences are available. Keep that first frame
    // responsive, then follow the restored library's language during recovery.
    if (mounted && _app == null) setState(() {});
  }

  @override
  void dispose() {
    AppLocale.removeListener(_onLanguageChanged);
    _progress.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    if (_busy) return;
    final attempt = ++_attempt;
    _progress.value = const StartupProgress(StartupStage.preparing);
    setState(() {
      _busy = true;
      _failure = null;
      _canCancelRestore = false;
    });
    try {
      final app = await widget.initialize((progress) {
        if (mounted && _busy && _attempt == attempt) _progress.value = progress;
      });
      if (mounted) setState(() => _app = app);
    } catch (error) {
      var canCancel = false;
      if (widget.canCancelPendingRestore != null &&
          widget.cancelPendingRestore != null) {
        try {
          canCancel = await widget.canCancelPendingRestore!();
        } catch (_) {
          // Probe failure must not hide the primary startup error.
        }
      }
      if (mounted) {
        setState(() {
          _canCancelRestore = canCancel;
          _failure = error is LibraryStartupException
              ? error.message
              : widget.errorMessage();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelPendingRestoreAndRetry() async {
    if (_busy || widget.cancelPendingRestore == null) return;
    setState(() => _busy = true);
    try {
      await widget.cancelPendingRestore!();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _canCancelRestore = false;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await _initialize();
  }

  @override
  Widget build(BuildContext context) {
    if (_app case final app?) return app;
    return MaterialApp(
      locale: AppLocale.isJapanese
          ? const Locale('ja')
          : const Locale('zh', 'CN'),
      supportedLocales: const [
        Locale('en', 'US'),
        Locale('zh', 'CN'),
        Locale('ja'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      debugShowCheckedModeBanner: false,
      theme: CNTheme.light(),
      darkTheme: CNTheme.dark(),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: _failure != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SelectableText(_failure!),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed: _busy
                                    ? null
                                    : () => unawaited(_initialize()),
                                child: Text(tr('重新尝试')),
                              ),
                              if (_canCancelRestore)
                                OutlinedButton(
                                  onPressed: _busy
                                      ? null
                                      : () => unawaited(
                                          _cancelPendingRestoreAndRetry(),
                                        ),
                                  child: Text(tr('取消待执行恢复并保留原资料')),
                                ),
                            ],
                          ),
                        ],
                      )
                    : ValueListenableBuilder(
                        valueListenable: _progress,
                        builder: (context, value, _) => _StartupStatus(value),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupStatus extends StatelessWidget {
  const _StartupStatus(this.progress);
  final StartupProgress progress;

  // These stages are only emitted when upgrading an existing database.
  static const _upgrade = [
    StartupStage.checkingSource,
    StartupStage.copyingSnapshot,
    StartupStage.checkingSnapshot,
    StartupStage.hashingSnapshot,
    StartupStage.migrating,
    StartupStage.checkingUpgrade,
  ];

  String get _title {
    final files = progress.offline;
    return switch (progress.stage) {
      StartupStage.preparing => tr('正在准备资料库…'),
      StartupStage.restoring => tr('正在从备份恢复资料库'),
      StartupStage.inspectingDatabase => tr('正在检查资料库版本'),
      StartupStage.checkingSource => tr('正在检查原资料库的完整性'),
      StartupStage.copyingSnapshot => tr('正在备份升级前的数据库'),
      StartupStage.checkingSnapshot => tr('正在检查备份的完整性'),
      StartupStage.hashingSnapshot => tr('正在计算备份校验值'),
      StartupStage.migrating => tr('正在升级资料库'),
      StartupStage.checkingUpgrade => tr('正在校验升级后的资料库'),
      StartupStage.openingLibrary => tr('正在打开书库'),
      StartupStage.loadingAccounts => tr('正在读取账号信息'),
      StartupStage.restoringFolders => tr('正在恢复文件夹访问权限'),
      StartupStage.checkingSync => tr('正在检查同步状态'),
      StartupStage.offline when files != null && files.total > 0 => trf(
        '正在检查离线文件：{completed} / {total}',
        {'completed': files.completed, 'total': files.total},
      ),
      StartupStage.offline => tr('正在检查离线文件'),
      StartupStage.connectingCatalogs => tr('正在准备在线书库'),
      StartupStage.openingHome => tr('正在打开主页'),
    };
  }

  String? get _details {
    final files = progress.offline;
    if (files != null && files.fileBytes > 0) {
      return trf('正在校验：{verified} / {total} MB', {
        'verified': (files.verifiedBytes / (1024 * 1024)).toStringAsFixed(1),
        'total': (files.fileBytes / (1024 * 1024)).toStringAsFixed(1),
      });
    }
    if (progress.totalBytes > 0) {
      final total = progress.totalBytes;
      final done = progress.completedBytes.clamp(0, total);
      final (scale, unit) = switch (total) {
        >= 1 << 30 => (1 << 30, 'GiB'),
        >= 1 << 20 => (1 << 20, 'MiB'),
        >= 1 << 10 => (1 << 10, 'KiB'),
        _ => (1, 'B'),
      };
      String size(int bytes) =>
          (bytes / scale).toStringAsFixed(scale == 1 ? 0 : 1);
      return '${size(done)} / ${size(total)} $unit';
    }
    if (progress.stage == StartupStage.migrating &&
        progress.fromVersion != null &&
        progress.toVersion != null) {
      return trf('数据库版本 {from} → {to}', {
        'from': progress.fromVersion,
        'to': progress.toVersion,
      });
    }
    return null;
  }

  String? _percentage(double? fraction) {
    if (fraction == null) return null;
    final total = progress.totalBytes;
    if (total > 0) {
      final bytes = progress.completedBytes.clamp(0, total);
      return '${bytes * 100 ~/ total}%';
    }
    return '${(fraction * 100).floor()}%';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.colorScheme;
    final caption = theme.textTheme.bodyMedium?.copyWith(
      color: palette.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final step = _upgrade.indexOf(progress.stage);
    final fraction = progress.fraction;
    final percentage = _percentage(fraction);
    final detail = _details;
    final title = _title;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DefaultTextStyle.merge(
          style: caption,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.auto_stories_outlined,
                    size: 20,
                    color: palette.primary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(child: Text(tr('正在打开漫笺'))),
                ],
              ),
              const _ElapsedTime(),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Semantics(
          liveRegion: true,
          child: Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 14),
        LinearProgressIndicator(
          value: fraction,
          minHeight: 6,
          semanticsLabel: title,
          semanticsValue: percentage,
        ),
        if (detail != null || percentage != null) ...[
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 10,
            runSpacing: 4,
            children: [
              if (detail != null) Text(detail, style: caption),
              if (percentage != null)
                Text(
                  percentage,
                  style: caption?.copyWith(
                    color: palette.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
        if (step >= 0) ...[
          const SizedBox(height: 10),
          Text(
            trf('升级步骤 {step} / {count} · 请保持漫笺打开', {
              'step': step + 1,
              'count': _upgrade.length,
            }),
            style: caption,
          ),
        ],
      ],
    );
  }
}

class _ElapsedTime extends StatefulWidget {
  const _ElapsedTime();

  @override
  State<_ElapsedTime> createState() => _ElapsedTimeState();
}

class _ElapsedTimeState extends State<_ElapsedTime> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = _timer.tick;
    if (elapsed == 0) return const SizedBox.shrink();
    final minutes = (elapsed ~/ 60).toString().padLeft(2, '0');
    final seconds = (elapsed % 60).toString().padLeft(2, '0');
    return Text(trf('已用时 {time}', {'time': '$minutes:$seconds'}));
  }
}
