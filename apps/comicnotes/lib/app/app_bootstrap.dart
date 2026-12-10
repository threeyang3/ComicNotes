import 'dart:async';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'library_startup.dart';

/// Paint the startup screen before opening SQLite or checking offline files.
class AppBootstrap extends StatefulWidget {
  const AppBootstrap({
    super.key,
    required this.initialize,
    required this.errorMessage,
    this.canCancelPendingRestore,
    this.cancelPendingRestore,
  });

  final Future<Widget> Function(ValueChanged<OfflineRecoveryProgress>)
  initialize;
  final String errorMessage;
  final Future<bool> Function()? canCancelPendingRestore;
  final Future<void> Function()? cancelPendingRestore;

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  Widget? _app;
  OfflineRecoveryProgress? _progress;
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initialize());
    });
  }

  Future<void> _initialize() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failure = null;
      _canCancelRestore = false;
      _progress = null;
    });
    try {
      final app = await widget.initialize((progress) {
        if (mounted) setState(() => _progress = progress);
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
              : widget.errorMessage;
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
    final progress = _progress;
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    return MaterialApp(
      locale: AppLocale.isJapanese ? const Locale('ja') : null,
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
      theme: windows ? CNTheme.light() : null,
      darkTheme: windows ? CNTheme.dark() : null,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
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
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('正在打开漫笺')),
                        const SizedBox(height: 20),
                        LinearProgressIndicator(
                          value: progress == null || progress.total == 0
                              ? null
                              : progress.fraction,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          progress == null || progress.total == 0
                              ? tr('正在准备资料库…')
                              : trf('正在检查离线文件：{completed} / {total}', {
                                  'completed': progress.completed,
                                  'total': progress.total,
                                }),
                        ),
                        if (progress != null && progress.fileBytes > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            trf('正在校验：{verified} / {total} MB', {
                              'verified': _megabytes(progress.verifiedBytes),
                              'total': _megabytes(progress.fileBytes),
                            }),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  String _megabytes(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);
}
