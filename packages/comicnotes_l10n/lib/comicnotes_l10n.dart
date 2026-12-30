/// Interface language for Manjian.
///
/// Simplified Chinese is the source language: every visible string is written
/// in Chinese and passed through [tr] or [trf]. The Chinese text is the lookup
/// key for the Japanese catalogue, so a missing entry falls back to Chinese.
library;

export 'src/app_locale.dart';
export 'src/translate.dart';
export 'src/japanese_search.dart';
