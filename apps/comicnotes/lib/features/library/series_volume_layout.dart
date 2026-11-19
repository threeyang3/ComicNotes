import 'dart:math' as math;
import 'package:flutter/material.dart';

double volumeGalleryTagHeight(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10.5) * 1.2 + 9;

double cinematicGalleryCaptionHeight(BuildContext context) =>
    volumeGalleryTagHeight(context) +
    MediaQuery.textScalerOf(context).scale(12) * 1.3 * 2 +
    MediaQuery.textScalerOf(context).scale(11) * 1.3 +
    9;

double iPadGalleryCaptionHeight(BuildContext context) => math.max(
  44,
  volumeGalleryTagHeight(context) +
      MediaQuery.textScalerOf(context).scale(13) * 1.2 +
      5,
);
