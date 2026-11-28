import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

bool usesDesktopLibraryChrome(BuildContext context) =>
    CNTheme.usesDesktopControls(context);

double mediaLibraryContentInset(double width) => width < 520 ? 18 : 32;

double libraryBrowseSymbolSize(BuildContext context) =>
    CNTheme.usesTouchLayout(context)
    ? 22
    : usesDesktopLibraryChrome(context)
    ? 19
    : 18;

const macLibraryControlRadius = BorderRadius.all(Radius.circular(9));
const macLibraryControlShape = RoundedRectangleBorder(
  borderRadius: macLibraryControlRadius,
);

/// Keeps the standard Flutter button and menu focus behavior on macOS.
ButtonStyle macLibraryIconStyle(
  BuildContext context, {
  Size size = const Size.square(30),
  bool active = false,
}) {
  final palette = CNPalette.of(context);
  return IconButton.styleFrom(
    fixedSize: size,
    minimumSize: size,
    visualDensity: VisualDensity.standard,
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const StadiumBorder(),
    foregroundColor: active ? palette.accent : palette.textSecondary,
    disabledForegroundColor: palette.textSecondary.withValues(alpha: .5),
    backgroundColor: active ? palette.selected : Colors.transparent,
    splashFactory: NoSplash.splashFactory,
  ).copyWith(
    side: macLibraryFocusSide(context),
    overlayColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.pressed)
          ? palette.textPrimary.withValues(alpha: .14)
          : states.contains(WidgetState.hovered)
          ? palette.textPrimary.withValues(alpha: .08)
          : Colors.transparent,
    ),
  );
}

WidgetStateProperty<BorderSide> macLibraryFocusSide(
  BuildContext context, {
  BorderSide idle = BorderSide.none,
  bool accented = false,
}) {
  final theme = Theme.of(context);
  final contrast = MediaQuery.highContrastOf(context);
  final focusColor = accented
      ? theme.colorScheme.onPrimary
      : CNPalette.of(context).accent;
  return WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: focusColor, width: contrast ? 2 : 1.5)
        : idle,
  );
}

const macLibraryGroupRadius = 14.0;

/// The opaque treatment for related controls, including the fallback for glass.
BoxDecoration macLibraryControlGroup(BuildContext context) =>
    CNMacControlGroup.decoration(context, radius: macLibraryGroupRadius);
