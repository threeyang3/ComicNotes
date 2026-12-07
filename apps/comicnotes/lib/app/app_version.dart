import 'dart:io';

/// Single source of truth for the user-facing application version.
/// Keep in sync with `apps/comicnotes/pubspec.yaml`.
const manjianVersion = '1.0.0';
const manjianBuildNumber = '58';
const manjianVersionDisplay = '$manjianVersion ($manjianBuildNumber)';

String manjianDiagnosticVersionSummary() =>
    '漫笺 $manjianVersionDisplay · ${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
