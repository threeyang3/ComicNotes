import 'dart:io';
import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'adaptive_library_navigation.dart';

typedef ResizableSidebarBuilder = Widget Function(double width, bool iconsOnly);

/// Keeps the expanded width while collapse hides the complete navigation pane.
/// An external toolbar owns the toggle; no hidden rail intercepts input/focus.
class ResizableSidebar extends StatefulWidget {
  const ResizableSidebar({
    super.key,
    required this.builder,
    this.preferencesFile,
    this.collapsed = false,
    this.iconsOnly = false,
  });
  final ResizableSidebarBuilder builder;
  final File? preferencesFile;
  final bool collapsed;
  final bool iconsOnly;
  @override
  State<ResizableSidebar> createState() => _ResizableSidebarState();
}

class _ResizableSidebarState extends State<ResizableSidebar> {
  static const _minimumWidth = 136.0;
  static const _maximumWidth = 360.0;
  static const _iconsOnlyWidth = 64.0;
  double _width = CNLayout.sidebarWidth;
  bool _hovering = false, _dragging = false;
  LibraryNavigationController? _navigation;
  int _registration = 0;

  @override
  void initState() {
    super.initState();
    try {
      final file = widget.preferencesFile;
      if (file != null && file.existsSync()) {
        final value = double.tryParse(file.readAsStringSync());
        if (value != null && value.isFinite) {
          _width = value.clamp(_minimumWidth, _maximumWidth);
        }
      }
    } on FileSystemException {
      /* Navigation remains available. */
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = AdaptiveLibraryNavigation.maybeOf(context)?.controller;
    if (!identical(_navigation, next)) {
      _navigation?.uninstall(this);
      _navigation = next;
    }
    _registerSidebar();
  }

  void _registerSidebar() {
    if (_navigation == null) return;
    final generation = ++_registration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _registration) {
        _navigation?.install(this, widget.builder);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ResizableSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.collapsed || widget.iconsOnly) {
      _hovering = false;
      _dragging = false;
    }
    _registerSidebar();
  }

  @override
  void dispose() {
    _navigation?.uninstall(this);
    super.dispose();
  }

  void _save() {
    final file = widget.preferencesFile;
    if (file == null) return;
    try {
      file.parent.createSync(recursive: true);
      final temporary = File('${file.path}.tmp');
      temporary.writeAsStringSync('$_width');
      temporary.renameSync(file.path);
    } on FileSystemException {
      /* Keep this session's width. */
    }
  }

  @override
  Widget build(BuildContext context) {
    if (AdaptiveLibraryNavigation.maybeOf(context)?.compact == true) {
      // The drawer owns the visible sidebar while the workspace is narrow.
      return const SizedBox(key: ValueKey('sidebar-adaptive-hidden'), width: 0);
    }
    final maximum = math.max(
      _minimumWidth,
      math.min(_maximumWidth, MediaQuery.sizeOf(context).width - 320),
    );
    final width = widget.iconsOnly
        ? _iconsOnlyWidth
        : _width.clamp(_minimumWidth, maximum);
    final reducedMotion =
        MediaQuery.disableAnimationsOf(context) ||
        WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .reduceMotion;
    final duration = _dragging || reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: widget.collapsed ? 0 : width + 8),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, extent, _) {
        if (extent <= .01) {
          return const SizedBox(key: ValueKey('sidebar-hidden'), width: 0);
        }
        return ExcludeFocus(
          excluding: widget.collapsed,
          child: ExcludeSemantics(
            excluding: widget.collapsed,
            child: IgnorePointer(
              ignoring: widget.collapsed,
              child: ClipRect(
                child: SizedBox(
                  key: const ValueKey('sidebar-visible-extent'),
                  width: extent,
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: width + 8,
                    maxWidth: width + 8,
                    child: Row(
                      children: [
                        SizedBox(
                          width: width,
                          child: widget.builder(width, widget.iconsOnly),
                        ),
                        if (widget.iconsOnly)
                          const SizedBox(width: 8)
                        else
                          Semantics(
                            label: tr('侧栏宽度'),
                            value: '${width.round()}',
                            increasedValue:
                                '${(width + 20).clamp(_minimumWidth, maximum).round()}',
                            decreasedValue:
                                '${(width - 20).clamp(_minimumWidth, maximum).round()}',
                            onIncrease: () {
                              setState(
                                () => _width = (width + 20).clamp(
                                  _minimumWidth,
                                  maximum,
                                ),
                              );
                              _save();
                            },
                            onDecrease: () {
                              setState(
                                () => _width = (width - 20).clamp(
                                  _minimumWidth,
                                  maximum,
                                ),
                              );
                              _save();
                            },
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeLeftRight,
                              onEnter: (_) => setState(() => _hovering = true),
                              onExit: (_) => setState(() => _hovering = false),
                              child: GestureDetector(
                                key: const ValueKey('sidebar-resize-handle'),
                                behavior: HitTestBehavior.opaque,
                                onDoubleTap: () {
                                  setState(
                                    () => _width = CNLayout.sidebarWidth,
                                  );
                                  _save();
                                },
                                onHorizontalDragStart: (_) =>
                                    setState(() => _dragging = true),
                                onHorizontalDragUpdate: (event) => setState(
                                  () => _width = (width + event.delta.dx).clamp(
                                    _minimumWidth,
                                    maximum,
                                  ),
                                ),
                                onHorizontalDragEnd: (_) {
                                  setState(() => _dragging = false);
                                  _save();
                                },
                                onHorizontalDragCancel: () =>
                                    setState(() => _dragging = false),
                                child: SizedBox(
                                  width: 8,
                                  height: double.infinity,
                                  child: Center(
                                    child: AnimatedContainer(
                                      duration: duration,
                                      width: 2,
                                      margin: const EdgeInsets.symmetric(
                                        vertical: 20,
                                      ),
                                      color: _hovering || _dragging
                                          ? Theme.of(context)
                                                .colorScheme
                                                .primary
                                                .withValues(alpha: .4)
                                          : Colors.transparent,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
