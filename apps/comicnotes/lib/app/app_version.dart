import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Single source of truth for the user-facing application version.
/// Keep in sync with `apps/comicnotes/pubspec.yaml`.
const manjianVersion = '1.0.3';
const manjianBuildNumber = '61';
const manjianVersionDisplay = '$manjianVersion ($manjianBuildNumber)';

String manjianDiagnosticVersionSummary() =>
    trf('漫笺 {version} · {os} {osVersion}', {
      'version': manjianVersionDisplay,
      'os': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
    });
