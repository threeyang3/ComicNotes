import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

class LibraryCardHover extends StatefulWidget {
  const LibraryCardHover({super.key, required this.builder});
  final Widget Function(BuildContext context, bool showDetails) builder;
  @override
  State<LibraryCardHover> createState() => _LibraryCardHoverState();
}

class _LibraryCardHoverState extends State<LibraryCardHover> {
  bool _hovered = false;
  bool _focused = false;
  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) => setState(() => _focused = focused),
    child: MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.builder(
        context,
        _hovered || _focused || CNTheme.usesTouchLayout(context),
      ),
    ),
  );
}
