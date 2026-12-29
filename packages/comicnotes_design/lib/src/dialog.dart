import 'package:flutter/material.dart';

import 'glass.dart';
import 'tokens.dart';

/// A sheet's glass backplate. The original fill and outline are restored in
/// place so editors and scroll views remain mounted while appearance changes.
class CNDialogFrame extends StatelessWidget {
  const CNDialogFrame({
    super.key,
    required this.child,
    required this.backgroundColor,
    this.radius = 22,
    this.shape,
  });

  final Widget child;
  final Color backgroundColor;
  final double radius;
  final ShapeBorder? shape;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final corners = BorderRadius.circular(radius);
    final border = BorderSide(
      color: MediaQuery.highContrastOf(context)
          ? palette.textSecondary
          : palette.separator,
      width: MediaQuery.highContrastOf(context) ? 1 : .5,
    );
    final outline =
        shape ?? RoundedRectangleBorder(borderRadius: corners, side: border);
    return CNLiquidGlass(
      radius: radius,
      fallbackDecoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: corners,
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(shape: outline),
        child: child,
      ),
    );
  }
}

/// Long forms scroll above a persistent action row. Actions wrap in narrow
/// windows.
class CNDialog extends StatelessWidget {
  const CNDialog({
    super.key,
    required this.title,
    this.content,
    this.actions = const [],
    this.maxWidth = _defaultMaxWidth,
    this.scrollable = true,
    this.constraints,
    this.insetPadding = const EdgeInsets.symmetric(
      horizontal: 20,
      vertical: 24,
    ),
    this.titlePadding,
    this.contentPadding,
    this.actionsPadding,
  });
  final Widget title;
  final Widget? content;
  final List<Widget> actions;
  final double maxWidth;
  final bool scrollable;
  final BoxConstraints? constraints;
  final EdgeInsets insetPadding;
  final EdgeInsetsGeometry? titlePadding, contentPadding, actionsPadding;

  static const _defaultMaxWidth = 560.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final desktop = CNTheme.usesDesktopControls(context);
    if (!desktop && !CNTheme.usesTouchLayout(context)) {
      return AlertDialog(
        constraints: constraints ?? BoxConstraints(maxWidth: maxWidth),
        insetPadding: insetPadding,
        scrollable: scrollable,
        titlePadding: titlePadding ?? const EdgeInsets.fromLTRB(24, 24, 24, 16),
        contentPadding:
            contentPadding ?? const EdgeInsets.fromLTRB(24, 0, 24, 8),
        actionsPadding:
            actionsPadding ?? const EdgeInsets.fromLTRB(20, 12, 20, 20),
        actionsOverflowButtonSpacing: 8,
        title: title,
        content: content,
        actions: actions,
      );
    }
    final palette = CNPalette.of(context);
    final classic = palette.skin == CNSkin.classic;
    final dark = palette.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final surface = !classic
        ? palette.surfaceElevated
        : desktop
        ? (dark ? const Color(0xFF252527) : const Color(0xFFF9F9FA))
        : (dark ? const Color(0xFF29292C) : const Color(0xFFF6F6F8));
    final border = highContrast
        ? palette.textSecondary
        : !classic
        ? palette.separator
        : desktop
        ? (dark ? const Color(0xFF49494B) : const Color(0xFFDADADD))
        : theme.colorScheme.outlineVariant;
    final heading = DefaultTextStyle.merge(
      style: theme.textTheme.titleMedium?.copyWith(
        color: desktop ? palette.textPrimary : null,
        fontSize: desktop ? 15 : 16,
        fontWeight: FontWeight.w600,
      ),
      child: title,
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding:
              titlePadding ??
              (desktop
                  ? const EdgeInsets.fromLTRB(20, 18, 20, 14)
                  : const EdgeInsets.fromLTRB(16, 14, 16, 10)),
          child: title is Text
              ? Semantics(header: true, child: heading)
              : heading,
        ),
        if (content case final content?)
          Flexible(
            child: Padding(
              padding:
                  contentPadding ??
                  (desktop
                      ? const EdgeInsets.fromLTRB(20, 0, 20, 16)
                      : const EdgeInsets.fromLTRB(16, 0, 16, 10)),
              child: scrollable
                  ? SingleChildScrollView(child: content)
                  : content,
            ),
          ),
        if (actions.isNotEmpty)
          if (desktop)
            _macFooter(context, palette, border, highContrast)
          else ...[
            Divider(height: .5, thickness: .5, color: border),
            Padding(
              padding:
                  actionsPadding ??
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Theme(
                data: _touchActionTheme(theme),
                child: OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  overflowSpacing: 4,
                  children: actions,
                ),
              ),
            ),
          ],
      ],
    );
    return Dialog(
      constraints:
          constraints ??
          BoxConstraints(
            maxWidth: desktop || maxWidth != _defaultMaxWidth ? maxWidth : 464,
            maxHeight: desktop || !scrollable ? double.infinity : 620,
          ),
      insetPadding: insetPadding,
      backgroundColor: desktop ? Colors.transparent : surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(desktop ? 22 : 16),
        side: desktop
            ? BorderSide.none
            : BorderSide(color: border, width: highContrast ? 1 : .5),
      ),
      clipBehavior: Clip.antiAlias,
      child: desktop
          ? Theme(
              data: _macFormTheme(theme, palette, highContrast),
              child: CNDialogFrame(
                backgroundColor: surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(color: border, width: highContrast ? 1 : .5),
                ),
                child: body,
              ),
            )
          : body,
    );
  }

  Widget _macFooter(
    BuildContext context,
    CNPalette palette,
    Color border,
    bool highContrast,
  ) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: border, width: highContrast ? 1 : .5),
        ),
      ),
      child: Padding(
        padding: actionsPadding ?? const EdgeInsets.fromLTRB(20, 10, 20, 11),
        child: Theme(
          data: _macActionTheme(Theme.of(context), palette, highContrast),
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: actions,
          ),
        ),
      ),
    );
  }
}

ThemeData _touchActionTheme(ThemeData theme) {
  const touchSize = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size.square(CNLayout.minTouchTarget)),
    visualDensity: VisualDensity.standard,
  );
  return theme.copyWith(
    textButtonTheme: TextButtonThemeData(
      style: touchSize.merge(theme.textButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: touchSize.merge(theme.outlinedButtonTheme.style),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: touchSize.merge(theme.filledButtonTheme.style),
    ),
  );
}

ThemeData _macFormTheme(ThemeData theme, CNPalette palette, bool highContrast) {
  OutlineInputBorder outline(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    gapPadding: 6,
    borderSide: BorderSide(color: color, width: width),
  );

  final edge = highContrast ? palette.textSecondary : palette.separator;
  final fillColor = palette.dark
      ? Color.lerp(palette.canvas, Colors.black, .09)!
      : palette.skin == CNSkin.classic
      ? Colors.white
      : palette.canvas;
  return theme.copyWith(
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(
      isDense: false,
      fillColor: fillColor,
      contentPadding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      floatingLabelStyle: theme.inputDecorationTheme.floatingLabelStyle
          ?.copyWith(
            fontSize: 12,
            height: 1.15,
            fontWeight: FontWeight.w500,
            color: palette.accentTextOn(fillColor),
          ),
      enabledBorder: outline(edge, highContrast ? 1 : .75),
      disabledBorder: outline(edge, .5),
      focusedBorder: outline(palette.accent, highContrast ? 2 : 1.25),
      errorBorder: outline(theme.colorScheme.error, 1),
      focusedErrorBorder: outline(theme.colorScheme.error, 1.5),
      alignLabelWithHint: true,
    ),
  );
}

ThemeData _macActionTheme(
  ThemeData theme,
  CNPalette palette,
  bool highContrast,
) {
  final dark = palette.dark;
  final foreground = palette.textPrimary;
  final control = palette.skin == CNSkin.classic
      ? (dark ? const Color(0xFF424244) : Colors.white)
      : palette.surfaceElevated;
  final edge = highContrast
      ? palette.textSecondary
      : foreground.withValues(alpha: dark ? .20 : .15);
  final secondary = TextButton.styleFrom(
    foregroundColor: foreground,
    backgroundColor: control,
    disabledBackgroundColor: control.withValues(alpha: .50),
    disabledForegroundColor: palette.textSecondary.withValues(alpha: .72),
  );
  final buttonText = CNTheme.withSystemFont(
    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
  );
  final common = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(64, 28)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 14, vertical: 5),
    ),
    shape: WidgetStatePropertyAll(StadiumBorder()),
    textStyle: WidgetStatePropertyAll(buttonText),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    splashFactory: NoSplash.splashFactory,
  );
  final secondarySide = WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: palette.accent, width: 1.5)
        : BorderSide(color: edge, width: highContrast ? 1 : .5),
  );
  return theme.copyWith(
    textButtonTheme: TextButtonThemeData(
      style: secondary.merge(common).copyWith(side: secondarySide),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: common.copyWith(side: secondarySide),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: common.copyWith(
        textStyle: WidgetStatePropertyAll(
          buttonText.copyWith(fontWeight: FontWeight.w600),
        ),
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? BorderSide(color: theme.colorScheme.onPrimary, width: 1.5)
              : BorderSide.none,
        ),
      ),
    ),
  );
}

/// A sheet's explicit primary action on macOS. Use autofocus for a safe
/// dismissal action when the sheet has no text input.
class CNDialogAction extends StatelessWidget {
  const CNDialogAction.primary({
    super.key,
    required this.onPressed,
    required this.child,
    this.autofocus = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    if (CNTheme.usesDesktopControls(context)) {
      return FilledButton(
        onPressed: onPressed,
        autofocus: autofocus,
        child: child,
      );
    }
    return TextButton(
      onPressed: onPressed,
      autofocus: CNTheme.usesTouchLayout(context) && autofocus,
      child: child,
    );
  }
}
