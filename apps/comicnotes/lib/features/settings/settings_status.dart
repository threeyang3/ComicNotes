enum SettingsStatusTone { good, caution, neutral, busy }

/// A short, safe summary of an existing account or sync state.
class SettingsStatus {
  const SettingsStatus({
    required this.text,
    required this.tone,
    this.label,
    this.providerId,
    this.accountNames = const [],
    this.details = const [],
  });

  final String text;
  final SettingsStatusTone tone;
  final String? label, providerId;
  final List<String> accountNames;
  final List<String> details;

  Map<String, Object?> toMessage() => {
    'text': text,
    'tone': tone.name,
    'label': ?label,
    'providerId': ?providerId,
    if (accountNames.isNotEmpty) 'accountNames': accountNames,
    if (details.isNotEmpty) 'details': details,
  };
}

typedef ReadSettingsStatuses = Map<String, List<SettingsStatus>> Function();
