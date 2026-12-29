import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'reader_phone_toolbar.dart';

/// Layout only. Actions and route lifetimes belong to the reader. Keep the
/// native title bar fixed, but let app-owned bars accommodate larger text.
PreferredSizeWidget buildReaderToolbar(
  BuildContext context, {
  required String title,
  required String? subtitle,
  required bool compact,
  required bool phone,
  required bool liveGlass,
  required bool continuous,
  required VoidCallback onBack,
  required List<Widget> actions,
}) {
  final palette = CNPalette.of(context);
  final touch = CNTheme.usesTouchLayout(context);
  final scaler = MediaQuery.textScalerOf(context);
  final headingSize = touch ? 15.0 : 13.0;
  // Text scaling can be nonlinear, so measure each line at its own size.
  final lines =
      scaler.scale(headingSize) +
      (subtitle?.isNotEmpty == true ? scaler.scale(11) : 0);
  final height = math.max(touch ? 52.0 : kToolbarHeight, lines * 1.15 + 10);
  final heading = Text(
    title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: headingSize,
      height: 1.15,
      fontWeight: FontWeight.w600,
      color: palette.textPrimary,
    ),
  );
  final titleWithSubtitle = Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: touch
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center,
    children: [
      heading,
      if (subtitle case final String subtitle when subtitle.isNotEmpty) ...[
        SizedBox(height: touch ? 1 : 3),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            height: 1.15,
            color: palette.textSecondary,
          ),
        ),
      ],
    ],
  );
  final PreferredSizeWidget toolbar;
  if (phone) {
    toolbar = ReaderPhoneToolbar(
      title: titleWithSubtitle,
      onBack: onBack,
      actions: actions,
      height: height,
      backgroundColor: Colors.transparent,
      glass: liveGlass,
    );
  } else if (compact) {
    final highContrast = MediaQuery.highContrastOf(context);
    final compactTitle = DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceElevated.withValues(
          alpha: highContrast ? .98 : .86,
        ),
        borderRadius: CNRadius.pill,
        border: Border.all(
          color: highContrast
              ? palette.textSecondary
              : palette.separator.withValues(alpha: .7),
          width: highContrast ? 1 : .5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.15,
          child: titleWithSubtitle,
        ),
      ),
    );
    toolbar = CNCompactWindowToolbar(
      onBack: onBack,
      reserveWindowButtons: CNCompactWindowToolbar.available,
      title: compactTitle,
      actions: actions,
      foregroundColor: palette.textPrimary,
      // Paged reading reserves its live material for the scrubber.
      glassActionsEnabled: liveGlass,
      liveGlassActions: continuous,
    );
  } else {
    final bar = AppBar(
      leading: BackButton(onPressed: onBack),
      toolbarHeight: height,
      leadingWidth: touch ? 48 : null,
      backgroundColor: Colors.transparent,
      surfaceTintColor: touch ? Colors.transparent : null,
      flexibleSpace: touch
          ? CNLiquidGlass(
              radius: 0,
              enabled: liveGlass,
              fallbackDecoration: BoxDecoration(color: palette.surfaceElevated),
              child: const SizedBox.expand(),
            )
          : null,
      systemOverlayStyle: touch
          ? (palette.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark)
          : null,
      foregroundColor: palette.textPrimary,
      titleSpacing: touch ? 6 : 20,
      centerTitle: !touch,
      title: titleWithSubtitle,
      actions: actions,
    );
    toolbar = touch
        ? PreferredSize(
            preferredSize: bar.preferredSize,
            child: IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  iconSize: 20,
                  minimumSize: const Size.square(44),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              child: bar,
            ),
          )
        : CNGlassAppBar(leadingBackground: false, child: bar);
  }
  return toolbar;
}
