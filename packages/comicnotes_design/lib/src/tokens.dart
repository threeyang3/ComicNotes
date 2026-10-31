import 'package:flutter/material.dart';

abstract final class CNColors {
  static const canvas = Color(0xFF101314);
  static const surface = Color(0xFF171A1C);
  static const surfaceRaised = Color(0xFF202527);
  static const text = Color(0xFFE8ECE9);
  static const textMuted = Color(0xFF9DA7A6);
  static const accent = Color(0xFF63B69D);
  static const error = Color(0xFFE7A094);
}

abstract final class CNSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 20.0;
  static const xl = 28.0;
}

abstract final class CNRadius {
  static const card = BorderRadius.all(Radius.circular(6));
  static const control = BorderRadius.all(Radius.circular(4));
}

abstract final class CNTypography {
  static const title = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
    color: CNColors.text,
  );
  static const body = TextStyle(fontSize: 14, color: CNColors.text);
  static const caption = TextStyle(fontSize: 11, color: CNColors.textMuted);
}
