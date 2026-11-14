import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'glass.dart';
import 'tokens.dart';

bool _usesMacNotices(BuildContext context) =>
    !kIsWeb && Theme.of(context).platform == TargetPlatform.macOS;

/// Shows brief feedback in the window. Prompts and notices with buttons still
/// use their own dialog or SnackBar so their actions retain their lifecycle.
void cnShowNotice(
  BuildContext context,
  CNNotice notice, {
  bool replaceCurrent = false,
  Duration fallbackDuration = const Duration(seconds: 4),
}) {
  final host = context.getInheritedWidgetOfExactType<_NoticeScope>()?.host;
  if (_usesMacNotices(context) && host != null) {
    host.show(notice);
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (replaceCurrent) messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(
    SnackBar(content: notice, duration: fallbackDuration),
  );
}

class CNNoticeTheme extends StatefulWidget {
  const CNNoticeTheme({super.key, required this.child});

  final Widget child;

  @override
  State<CNNoticeTheme> createState() => _CNNoticeThemeState();
}

class _CNNoticeThemeState extends State<CNNoticeTheme> {
  final _visible = ValueNotifier<CNNotice?>(null);
  Timer? _dismiss;

  void show(CNNotice notice) {
    _dismiss?.cancel();
    _visible.value = notice;
    final accessible = MediaQuery.accessibleNavigationOf(context);
    final seconds = switch ((accessible, notice.detail, notice.kind)) {
      (true, _, _) => 10,
      (_, _, CNNoticeKind.warning || CNNoticeKind.error) => 6,
      (_, String(), _) => 5,
      _ => 3,
    };
    _dismiss = Timer(Duration(seconds: seconds), () => _visible.value = null);
  }

  @override
  void dispose() {
    _dismiss?.cancel();
    _visible.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_usesMacNotices(context)) return widget.child;
    final palette = CNPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final surface = palette.skin != CNSkin.classic
        ? palette.surfaceElevated
        : palette.dark
        ? const Color(0xFF303033)
        : const Color(0xFFF9F9FA);
    return LayoutBuilder(
      builder: (context, constraints) => SnackBarTheme(
        data: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          width: (constraints.maxWidth - 32).clamp(1.0, 380.0),
          insetPadding: const EdgeInsets.only(bottom: 18),
          backgroundColor: surface,
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
            side: BorderSide(
              color: highContrast ? palette.textSecondary : palette.separator,
              width: highContrast ? 1.0 : .75,
            ),
          ),
          contentTextStyle: TextStyle(
            fontFamily: '.AppleSystemUIFont',
            color: palette.textPrimary,
            fontSize: 13,
            height: 1.3,
          ),
          actionTextColor: palette.dark
              ? const Color(0xFF85C1FF)
              : const Color(0xFF0059B3),
          closeIconColor: palette.textSecondary,
        ),
        child: _NoticeScope(
          host: this,
          child: Stack(
            children: [
              Positioned.fill(child: widget.child),
              PositionedDirectional(
                top: MediaQuery.paddingOf(context).top + 50,
                start: 16,
                end: 16,
                child: ValueListenableBuilder<CNNotice?>(
                  valueListenable: _visible,
                  builder: (context, notice, _) {
                    if (notice == null) return const SizedBox.shrink();
                    return IgnorePointer(
                      child: Align(
                        alignment: AlignmentDirectional.topEnd,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 318),
                          child: Semantics(
                            container: true,
                            liveRegion: true,
                            child: CNLiquidGlass(
                              radius: 13,
                              fallbackDecoration: BoxDecoration(
                                color: surface,
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: highContrast
                                      ? palette.textSecondary
                                      : palette.separator,
                                  width: highContrast ? 1 : .65,
                                ),
                                boxShadow: [
                                  if (!highContrast)
                                    const BoxShadow(
                                      color: Color(0x22000000),
                                      blurRadius: 9,
                                      offset: Offset(0, 2),
                                    ),
                                ],
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: _NoticeContent(
                                  notice: notice,
                                  compact: true,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoticeScope extends InheritedWidget {
  const _NoticeScope({required this.host, required super.child});

  final _CNNoticeThemeState host;

  @override
  bool updateShouldNotify(_NoticeScope oldWidget) => host != oldWidget.host;
}

enum CNNoticeKind { info, success, warning, error, download }

/// Optional status and second line for a snack bar's content.
class CNNotice extends StatelessWidget {
  const CNNotice({
    super.key,
    required this.title,
    this.detail,
    this.kind = CNNoticeKind.info,
  });

  final String title;
  final String? detail;
  final CNNoticeKind kind;

  @override
  Widget build(BuildContext context) {
    final detail = this.detail;
    if (!_usesMacNotices(context)) {
      return Text(detail == null ? title : '$title\n$detail');
    }
    return _NoticeContent(notice: this);
  }
}

class _NoticeContent extends StatelessWidget {
  const _NoticeContent({required this.notice, this.compact = false});

  final CNNotice notice;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final detail = notice.detail;
    final (symbol, color) = switch (notice.kind) {
      CNNoticeKind.success => (
        CupertinoIcons.check_mark,
        palette.dark ? const Color(0xFF71DB90) : const Color(0xFF226C3C),
      ),
      CNNoticeKind.warning => (
        CupertinoIcons.exclamationmark_triangle,
        palette.dark ? const Color(0xFFFFCC80) : const Color(0xFF865014),
      ),
      CNNoticeKind.error => (
        CupertinoIcons.exclamationmark_circle,
        palette.dark ? const Color(0xFFFF9F98) : const Color(0xFFAE312A),
      ),
      CNNoticeKind.download => (
        CupertinoIcons.arrow_down_to_line,
        palette.accent,
      ),
      CNNoticeKind.info => (CupertinoIcons.info, palette.accent),
    };
    return Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        ExcludeSemantics(
          child: Icon(symbol, size: compact ? 16 : 17, color: color),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                notice.title,
                style: TextStyle(
                  fontFamily: '.AppleSystemUIFont',
                  decoration: TextDecoration.none,
                  color: palette.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
              if (detail != null) ...[
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(
                    fontFamily: '.AppleSystemUIFont',
                    decoration: TextDecoration.none,
                    color: palette.textSecondary,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
