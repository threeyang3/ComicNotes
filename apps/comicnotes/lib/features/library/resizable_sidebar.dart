import 'dart:io';
import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

typedef ResizableSidebarBuilder = Widget Function(double width, bool collapsed);

/// A window sidebar whose user-selected width survives application updates.
class ResizableSidebar extends StatefulWidget {
  const ResizableSidebar({
    super.key,
    required this.builder,
    this.preferencesFile,
    this.collapsed = false,
  });

  final ResizableSidebarBuilder builder;
  final File? preferencesFile;
  final bool collapsed;

  @override
  State<ResizableSidebar> createState() => _ResizableSidebarState();
}

class _ResizableSidebarState extends State<ResizableSidebar> {
  double _width = CNLayout.sidebarWidth;
  bool _hovering = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    try {
      final file = widget.preferencesFile;
      if (file != null && file.existsSync()) {
        final saved = double.tryParse(file.readAsStringSync());
        if (saved != null && saved.isFinite) {
          _width = saved.clamp(180.0, 360.0);
        }
      }
    } on FileSystemException {
      // An unavailable preference file must not prevent opening the library.
    }
  }

  void _save() {
    final file = widget.preferencesFile;
    if (file == null) return;
    try {
      file.parent.createSync(recursive: true);
      final temporary = File('${file.path}.tmp');
      temporary.writeAsStringSync('$_width', flush: true);
      temporary.renameSync(file.path);
    } on FileSystemException {
      // Keep the selected width for this session if storage is unavailable.
    }
  }

  @override
  Widget build(BuildContext context) {
    final maximum = math.max(
      180.0,
      math.min(360.0, MediaQuery.sizeOf(context).width - 320.0),
    );
    final visibleWidth = _width.clamp(180.0, maximum);
    final targetWidth = widget.collapsed
        ? CNLayout.collapsedSidebarWidth
        : visibleWidth;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: targetWidth),
      duration: _dragging ? Duration.zero : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (context, animatedWidth, _) {
        final compact = animatedWidth < 140;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.builder(animatedWidth, compact),
            if (!widget.collapsed)
              Semantics(
                label: '侧栏宽度',
                value: '${visibleWidth.round()}',
                increasedValue:
                    '${(visibleWidth + 20).clamp(180.0, maximum).round()}',
                decreasedValue:
                    '${(visibleWidth - 20).clamp(180.0, maximum).round()}',
                onIncrease: () {
                  setState(() => _width = (_width + 20).clamp(180.0, maximum));
                  _save();
                },
                onDecrease: () {
                  setState(() => _width = (_width - 20).clamp(180.0, maximum));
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
                      setState(() => _width = CNLayout.sidebarWidth);
                      _save();
                    },
                    onHorizontalDragStart: (_) =>
                        setState(() => _dragging = true),
                    onHorizontalDragUpdate: (event) => setState(
                      () => _width = (_width + event.delta.dx).clamp(
                        180.0,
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
                          duration: const Duration(milliseconds: 120),
                          width: 2,
                          margin: const EdgeInsets.symmetric(vertical: 20),
                          color: _hovering || _dragging
                              ? Theme.of(
                                  context,
                                ).colorScheme.primary.withValues(alpha: .4)
                              : Colors.transparent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
