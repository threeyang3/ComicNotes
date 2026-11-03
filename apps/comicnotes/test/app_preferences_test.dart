import 'dart:io';

import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('appearance and startup page survive restart', () {
    final directory = Directory.systemTemp.createTempSync('app-preferences-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/app-preferences.json');
    final preferences = AppPreferencesStore(file: file);
    addTearDown(preferences.dispose);
    preferences.setTheme(ThemeMode.dark);
    preferences.setStartupPage(AppStartupPage.search);
    final reopened = AppPreferencesStore(file: file);
    addTearDown(reopened.dispose);
    expect(reopened.value.theme, ThemeMode.dark);
    expect(reopened.value.startupPage, AppStartupPage.search);
  });

  test('invalid and unfamiliar app preferences use safe defaults', () {
    final directory = Directory.systemTemp.createTempSync('app-preferences-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/app-preferences.json');
    for (final text in [
      '{',
      '[]',
      '{"theme":"unknown","startupPage":"unknown"}',
    ]) {
      file.writeAsStringSync(text);
      final preferences = AppPreferencesStore(file: file);
      expect(preferences.value.theme, ThemeMode.system);
      expect(preferences.value.startupPage, AppStartupPage.home);
      preferences.dispose();
    }
  });

  test(
    'failed app preference write keeps the previous value and sends no notification',
    () {
      final directory = Directory.systemTemp.createTempSync('app-preferences-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/app-preferences.json');
      final preferences = AppPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      preferences.setTheme(ThemeMode.light);
      file.deleteSync();
      Directory(file.path).createSync();
      var notifications = 0;
      preferences.addListener(() => notifications++);
      expect(
        () => preferences.setTheme(ThemeMode.dark),
        throwsA(isA<FileSystemException>()),
      );
      expect(preferences.value.theme, ThemeMode.light);
      expect(preferences.value.startupPage, AppStartupPage.home);
      expect(notifications, 0);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    },
  );
}
