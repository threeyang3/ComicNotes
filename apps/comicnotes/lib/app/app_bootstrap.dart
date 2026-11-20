import 'dart:async';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import 'library_startup.dart';

/// Paint the startup screen before opening SQLite or checking offline files.
class AppBootstrap extends StatefulWidget {
  const AppBootstrap({
    super.key,
    required this.initialize,
    required this.errorMessage,
  });

  final Future<Widget> Function(ValueChanged<OfflineRecoveryProgress>)
  initialize;
  final String errorMessage;

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  Widget? _app;
  OfflineRecoveryProgress? _progress;
  String? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initialize());
    });
  }

  Future<void> _initialize() async {
    try {
      final app = await widget.initialize((progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (mounted) setState(() => _app = app);
    } catch (error) {
      if (mounted) {
        setState(() {
          _failure = error is LibraryStartupException
              ? error.message
              : widget.errorMessage;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_app case final app?) return app;
    final progress = _progress;
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: windows ? CNTheme.light() : null,
      darkTheme: windows ? CNTheme.dark() : null,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: _failure != null
                  ? SelectableText(_failure!)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('正在打开漫笺'),
                        const SizedBox(height: 20),
                        LinearProgressIndicator(
                          value: progress == null || progress.total == 0
                              ? null
                              : progress.fraction,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          progress == null || progress.total == 0
                              ? '正在准备资料库…'
                              : '正在检查离线文件：${progress.completed} / ${progress.total}',
                        ),
                        if (progress != null && progress.fileBytes > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            '正在校验：${_megabytes(progress.verifiedBytes)} / '
                            '${_megabytes(progress.fileBytes)} MB',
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
