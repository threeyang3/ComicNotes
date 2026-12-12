import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Keep these defaults in sync with pubspec.yaml. Release tools can override
/// the bundle version and build independently of the working tree.
const manjianVersion = String.fromEnvironment(
  'MANJIAN_VERSION',
  defaultValue: '1.0.3',
);
const manjianBuildNumber = String.fromEnvironment(
  'MANJIAN_BUILD',
  defaultValue: '61',
);
const manjianVersionDisplay = '$manjianVersion ($manjianBuildNumber)';

/// Only a validated commit prefix can reach the settings pane or clipboard.
/// Plain Flutter development builds without a stamp keep the old label.
String manjianVersionInfo({
  String revision = const String.fromEnvironment('MANJIAN_REVISION'),
}) {
  final match = RegExp(r'^([0-9a-f]{7,64})(-dirty)?$').firstMatch(revision);
  if (match == null) return manjianVersionDisplay;
  final hash = match[1]!;
  final short = hash.length > 10 ? hash.substring(0, 10) : hash;
  if (match[2] == null) return '$manjianVersionDisplay · Git $short';
  final modified = tr('本地修改');
  return '$manjianVersionDisplay · Git $short · $modified';
}

String manjianDiagnosticVersionSummary() =>
    trf('漫笺 {version} · {os} {osVersion}', {
      'version': manjianVersionInfo(),
      'os': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
    });
