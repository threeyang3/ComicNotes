import 'dart:math' as math;
import 'package:flutter/material.dart';

double volumeGalleryTagHeight(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10.5) * 1.2 + 9;

const cinematicGalleryTitleStyle = TextStyle(fontSize: 12, height: 1.3);

double cinematicGalleryCaptionHeight(
  BuildContext context, {
  int titleLines = 2,
}) =>
    volumeGalleryTagHeight(context) +
    MediaQuery.textScalerOf(context).scale(12) * 1.3 * titleLines +
    MediaQuery.textScalerOf(context).scale(11) * 1.3 +
    9;

double adaptiveCinematicGalleryCaptionHeight(
  BuildContext context,
  double width,
  Iterable<String> titles,
) {
  final defaults = DefaultTextStyle.of(context);
  final style = defaults.style.merge(cinematicGalleryTitleStyle);
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    textWidthBasis: defaults.textWidthBasis,
    textHeightBehavior:
        defaults.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context),
    maxLines: 1,
    ellipsis: '…',
  );
  final effectiveStyle = MediaQuery.boldTextOf(context)
      ? style.merge(const TextStyle(fontWeight: FontWeight.bold))
      : style;
  try {
    for (final title in titles) {
      painter.text = TextSpan(text: title, style: effectiveStyle);
      painter.layout(maxWidth: width);
      if (painter.didExceedMaxLines) {
        return cinematicGalleryCaptionHeight(context);
      }
    }
    return cinematicGalleryCaptionHeight(context, titleLines: 1);
  } finally {
    painter.dispose();
  }
}

double iPadGalleryCaptionHeight(BuildContext context) => math.max(
  44,
  volumeGalleryTagHeight(context) +
      MediaQuery.textScalerOf(context).scale(13) * 1.2 +
      5,
);
