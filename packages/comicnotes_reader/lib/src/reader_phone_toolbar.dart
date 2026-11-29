import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The compact touch reader toolbar keeps an independent title above its glass
/// layers, so the compositor can paint the entire title in one Flutter layer.
class ReaderPhoneToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  const ReaderPhoneToolbar({
    super.key,
    required this.title,
    required this.onBack,
    required this.actions,
    required this.height,
    required this.backgroundColor,
    required this.glass,
  });

  final Widget title;
  final VoidCallback onBack;
  final List<Widget> actions;
  final double height;
  final Color backgroundColor;
  final bool glass;

  static const _buttonSize = 44.0;
  static const _titleGap = 8.0;
  static const _compactWidth = 600.0;

  static bool usesCompactLayout(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      return size.shortestSide < _compactWidth;
    }
    if (!CNTheme.usesTouchLayout(context)) return false;
    final insets = MediaQuery.viewPaddingOf(context);
    return size.width - insets.horizontal < _compactWidth;
  }

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: palette.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: ColoredBox(
        color: backgroundColor,
        child: SafeArea(
          bottom: false,
          minimum: const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(
            height: height,
            child: IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(_buttonSize),
                  visualDensity: VisualDensity.standard,
                  padding: EdgeInsets.zero,
                  shape: const CircleBorder(),
                  foregroundColor: palette.textPrimary,
                  disabledForegroundColor: palette.textTertiary,
                ),
              ),
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CNGlassCapsule(
                        enabled: glass,
                        child: IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          onPressed: onBack,
                          icon: const CNSystemSymbol(
                            'chevron.left',
                            fallback: CupertinoIcons.chevron_left,
                            size: 22,
                          ),
                        ),
                      ),
                      if (actions.isNotEmpty)
                        CNGlassCapsule(
                          enabled: glass,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: actions,
                          ),
                        ),
                    ],
                  ),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: _buttonSize + _titleGap,
                      end: actions.isEmpty
                          ? 0
                          : actions.length * _buttonSize + _titleGap,
                    ),
                    child: Semantics(
                      header: true,
                      child: DefaultTextStyle(
                        style: Theme.of(context).textTheme.titleMedium!
                            .copyWith(color: palette.textPrimary, height: 1.15),
                        child: title,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
