import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Owns only the presentation of navigation. Bookmarks, shelves, selection and
/// preferences remain in LibraryScreen. A drawer renders the existing rail;
/// there is no second destination list which can drift out of sync.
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
    // Unmount can happen inside a frame; do not rebuild the parent then.
  }

  Widget sidebar(double width) => _sidebar?.call(width, false) ??
      const Center(child: Text('正在准备导航…'));

  void toggle() {
    final scaffold = scaffoldKey.currentState;
    if (scaffold == null) return;
    if (scaffold.isDrawerOpen) {
      scaffold.closeDrawer();
    } else {
      scaffold.openDrawer();
    }
  }

  void close() => scaffoldKey.currentState?.closeDrawer();

  @override
  void dispose() {
    _disposed = true;
    _owner = null;
    _sidebar = null;
    super.dispose();
  }
}

/// iPad wide/portrait/split-window layouts share the same child element.
/// Width changes never rebuild a new library or reset an unsaved note editor.
class AdaptiveLibraryFrame extends StatefulWidget {
  const AdaptiveLibraryFrame({super.key, required this.child});
  final Widget child;
  static const compactBreakpoint = 760.0;

  @override
  State<AdaptiveLibraryFrame> createState() => _AdaptiveLibraryFrameState();
}

class _AdaptiveLibraryFrameState extends State<AdaptiveLibraryFrame> {
  final _navigation = LibraryNavigationController();
  bool? _compact;

  @override
  void dispose() {
    _navigation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform != TargetPlatform.iOS) return widget.child;
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < AdaptiveLibraryFrame.compactBreakpoint;
      if (_compact != compact) {
        _compact = compact;
        if (!compact) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _compact == false) _navigation.close();
          });
        }
      }
      final drawerWidth = math.min(310.0, math.max(180.0, constraints.maxWidth - 48));
      return AdaptiveLibraryNavigation(
        controller: _navigation,
        compact: compact,
        child: Scaffold(
          key: _navigation.scaffoldKey,
          drawerEnableOpenDragGesture: compact,
          // Keep the ancestor structure stable when rotating or resizing.
          drawer: Drawer(
            width: drawerWidth,
            child: SafeArea(child: ListenableBuilder(
              listenable: _navigation,
              builder: (context, _) => Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
                  child: Row(children: [
                    const Expanded(child: Text('漫笺',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
                    IconButton(tooltip: '收起导航', onPressed: _navigation.close,
                        icon: const Icon(Icons.close)),
                  ]),
                ),
                Expanded(child: _navigation.sidebar(drawerWidth)),
              ]),
            )),
          ),
          body: SafeArea(top: false, child: widget.child),
        ),
      );
    });
  }
}
