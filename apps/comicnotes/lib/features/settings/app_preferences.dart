import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

enum AppStartupPage { home, library, search, notes }

enum CommunityTagVisibility {
  automatic,
  alwaysShow,
  alwaysHide;

  bool shows({required bool hasPersonalTags}) => switch (this) {
    automatic => !hasPersonalTags,
    alwaysShow => true,
    alwaysHide => false,
  };
}

class AppPreferences {
  const AppPreferences({
    this.theme = ThemeMode.system,
    this.startupPage = AppStartupPage.home,
    this.communityTagVisibility = CommunityTagVisibility.automatic,
  });

  final ThemeMode theme;
  final AppStartupPage startupPage;
  final CommunityTagVisibility communityTagVisibility;

  AppPreferences copyWith({
    ThemeMode? theme,
    AppStartupPage? startupPage,
    CommunityTagVisibility? communityTagVisibility,
  }) => AppPreferences(
    theme: theme ?? this.theme,
    startupPage: startupPage ?? this.startupPage,
    communityTagVisibility:
        communityTagVisibility ?? this.communityTagVisibility,
  );

  factory AppPreferences.fromJson(Map<String, dynamic> json) => AppPreferences(
    theme:
        ThemeMode.values
            .where((value) => value.name == json['theme'])
            .firstOrNull ??
        ThemeMode.system,
    startupPage:
        AppStartupPage.values
            .where((value) => value.name == json['startupPage'])
            .firstOrNull ??
        AppStartupPage.home,
    communityTagVisibility:
        CommunityTagVisibility.values
            .where((value) => value.name == json['communityTagVisibility'])
            .firstOrNull ??
        (json['showCommunityTagsWithPersonal'] == true
            ? CommunityTagVisibility.alwaysShow
            : CommunityTagVisibility.automatic),
  );

  Map<String, Object> toJson() => {
    'theme': theme.name,
    'startupPage': startupPage.name,
    'communityTagVisibility': communityTagVisibility.name,
  };
}

/// App presentation preferences, independent of credentials and reading data.
/// Persistence completes before the new value becomes visible to listeners.
class AppPreferencesStore extends ChangeNotifier {
  AppPreferencesStore({this.file}) {
    if (file?.existsSync() ?? false) {
      try {
        final json =
            jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
        _value = AppPreferences.fromJson(json);
      } on FormatException {
        // Invalid preferences do not prevent the library from opening.
      } on FileSystemException {
        // Keep defaults if the local preferences cannot be read.
      } on TypeError {
        // Incompatible fields do not affect the library database.
      }
    }
  }

  final File? file;
  AppPreferences _value = const AppPreferences();
  AppPreferences get value => _value;

  void setTheme(ThemeMode value) => _save(_value.copyWith(theme: value));
  void setStartupPage(AppStartupPage value) =>
      _save(_value.copyWith(startupPage: value));
  void setCommunityTagVisibility(CommunityTagVisibility value) =>
      _save(_value.copyWith(communityTagVisibility: value));

  void _save(AppPreferences next) {
    if (next.theme == _value.theme &&
        next.startupPage == _value.startupPage &&
        next.communityTagVisibility == _value.communityTagVisibility) {
      return;
    }
    if (file case final target?) {
      target.parent.createSync(recursive: true);
      final temporary = File('${target.path}.tmp');
      try {
        temporary.writeAsStringSync(
          jsonEncode({'version': 1, ...next.toJson()}),
          flush: true,
        );
        temporary.renameSync(target.path);
      } finally {
        if (temporary.existsSync()) temporary.deleteSync();
      }
    }
    _value = next;
    notifyListeners();
  }
}
