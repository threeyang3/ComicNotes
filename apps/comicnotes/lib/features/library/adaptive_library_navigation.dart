import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

/// Presentation only: LibraryScreen still owns destinations, shelf selection,
/// draft confirmation and preferences. The drawer renders its existing rail.
class AdaptiveLibraryNavigation extends InheritedWidget {
  const AdaptiveLibraryNavigation({
    super.key,
    required this.controller,
    required this.compact,
    required super.child,
  });
  final LibraryNavigationController controller;
  final bool compact;

  static AdaptiveLibraryNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdaptiveLibraryNavigation>();

  @override
  bool updateShouldNotify(AdaptiveLibraryNavigation oldWidget) =>
      oldWidget.compact != compact || oldWidget.controller != controller;
}

class LibraryNavigationController extends ChangeNotifier {
  final scaffoldKey = GlobalKey<ScaffoldState>();
  Object? _owner;
  Widget Function(double, bool)? _sidebar;
  bool _disposed = false;

  void install(Object owner, Widget Function(double, bool) builder) {
    if (_disposed) return;
    _owner = owner;
    _sidebar = builder;
    notifyListeners();
  }

  void uninstall(Object owner) {
    if (_disposed || !identical(owner, _owner)) return;
    _owner = null;
    _sidebar = null;
    // Unmount can happen inside a frame; never rebuild the parent then.
  }

  Widget sidebar(double width) =>
      _sidebar?.call(width, false) ?? Center(child: Text(tr('正在准备导航…')));

  void toggle() {
    final scaffold = scaffoldKey.currentState;
    if (_disposed || scaffold == null) return;
    scaffold.isDrawerOpen ? scaffold.closeDrawer() : scaffold.openDrawer();
  }

  void close() {
    if (!_disposed) scaffoldKey.currentState?.closeDrawer();
  }

  @override
  void dispose() {
    _disposed = true;
    _owner = null;
    _sidebar = null;
    super.dispose();
  }
}

/// One stable child element across portrait, landscape and split-window widths.
class AdaptiveLibraryFrame extends StatefulWidget {
  const AdaptiveLibraryFrame({
    super.key,
    this.phone = false,
    required this.child,
  });
  final bool phone;
  final Widget child;
  static const compactBreakpoint = CNBreakpoints.twoColumn;
  @override
  State<AdaptiveLibraryFrame> createState() => _AdaptiveLibraryFrameState();
}

class _AdaptiveLibraryFrameState extends State<AdaptiveLibraryFrame> {
  final _navigation = LibraryNavigationController();
  bool? _usesDrawer;
  @override
  void dispose() {
    _navigation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!CNTheme.usesTouchLayout(context)) return widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth < AdaptiveLibraryFrame.compactBreakpoint;
        final usesDrawer = compact && !widget.phone;
        if (_usesDrawer != usesDrawer) {
          _usesDrawer = usesDrawer;
          if (!usesDrawer) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _usesDrawer == false) _navigation.close();
            });
          }
        }
        final drawerWidth = math.min(
          310.0,
          math.max(0.0, constraints.maxWidth - 48),
        );
        return AdaptiveLibraryNavigation(
          controller: _navigation,
          compact: compact,
          child: Scaffold(
            key: _navigation.scaffoldKey,
            // The workspace Scaffold owns keyboard avoidance. Resizing both
            // scaffolds would subtract the keyboard twice in a split window.
            resizeToAvoidBottomInset: false,
            drawerEnableOpenDragGesture: usesDrawer,
            drawer: widget.phone
                ? null
                : Drawer(
                    width: drawerWidth,
                    child: SafeArea(
                      child: ListenableBuilder(
                        listenable: _navigation,
                        builder: (context, _) => Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      tr('漫笺'),
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: tr('收起导航'),
                                    onPressed: _navigation.close,
                                    icon: const Icon(
                                      CupertinoIcons.xmark,
                                      size: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(child: _navigation.sidebar(drawerWidth)),
                          ],
                        ),
                      ),
                    ),
                  ),
            body: SafeArea(
              top: false,
              left: !widget.phone,
              right: !widget.phone,
              bottom: !widget.phone,
              child: widget.child,
            ),
          ),
        );
      },
    );
  }
}
