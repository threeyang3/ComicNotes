import 'package:flutter/widgets.dart';

import '../../platform/keychain_credential_store.dart';
import 'deepl_settings_dialog.dart';
import 'translation_configuration.dart';
import 'translation_settings.dart';
import 'translation_settings_dialog.dart';

Future<void> editAiTranslationSettings(
  BuildContext context,
  TranslationSettingsStore settings, {
  KeychainCredentialStore credentials = const KeychainCredentialStore(),
  bool Function()? isCurrent,
}) => showOnlineTranslationSettingsDialog(
  context,
  initialSettings: settings.value,
  loadWarning: settings.loadWarning,
  hasSavedKey: () => hasTranslationCredential(settings.value, credentials),
  onSave: (edit) => configureTranslationService(
    settings: settings,
    credentials: credentials,
    edit: edit,
    isCurrent: isCurrent,
  ),
);

Future<void> editDeepLTranslationSettings(
  BuildContext context,
  TranslationSettingsStore settings, {
  KeychainCredentialStore credentials = const KeychainCredentialStore(),
  bool Function()? isCurrent,
}) => showDeepLSettingsDialog(
  context,
  initialSettings: settings.value,
  loadWarning: settings.loadWarning,
  hasSavedKey: (endpoint) => hasDeepLCredential(
    settings.value.copyWith(deeplEndpoint: endpoint),
    credentials,
  ),
  onSave: (edit) => configureDeepLService(
    settings: settings,
    credentials: credentials,
    edit: edit,
    isCurrent: isCurrent,
  ),
);
