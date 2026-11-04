import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

typedef _Identity = ({String provider, String accountId, String authProfileId});
typedef _SourceConfig = ({_Identity identity, String displayName});

const _fields = {'provider', 'accountId', 'authProfileId', 'displayName'};
final _control = RegExp(r'[\x00-\x1f\x7f]');
final _baiduAccount = RegExp(r'^[1-9][0-9]{0,63}$');
final _baiduProfile = RegExp(r'^development:[A-Za-z0-9_-]{1,128}$');
final _oneDriveAccount = RegExp(r'^[A-Za-z0-9!_.=-]{1,256}$');
final _webDavAccountDelimiters = RegExp(r'[/:?#]');

/// Metadata only. The store's local references and connection state are not
/// part of the wire format, and this code has no access to the Keychain.
List<Map<String, Object?>> exportSourceSyncConfigs(SourceAccountStore store) {
  final configs =
      [
        for (final account in store.all())
          ?_validate(
            account.provider,
            account.accountId,
            account.authProfileId,
            account.displayName,
          ),
      ]..sort((left, right) {
        final a = left.identity;
        final b = right.identity;
        final provider = a.provider.compareTo(b.provider);
        if (provider != 0) return provider;
        final account = a.accountId.compareTo(b.accountId);
        if (account != 0) return account;
        return a.authProfileId.compareTo(b.authProfileId);
      });
  return [
    for (final config in configs)
      {
        'provider': config.identity.provider,
        'accountId': config.identity.accountId,
        'authProfileId': config.identity.authProfileId,
        'displayName': config.displayName,
      },
  ];
}

void validateSourceSyncConfigs(List<Object?> rows) {
  if (rows.any((row) => _decodeRow(row) == null)) {
    throw const FormatException('Invalid source account configuration');
  }
}

/// Adds safe configurations that this device has never seen. Each new row
/// requires normal provider authorization on this device. Malformed rows are
/// ignored without affecting valid entries or existing local accounts.
int mergeSourceSyncConfigs(SourceAccountStore store, Object? incoming) {
  if (incoming is! List<Object?>) return 0;
  final known = <_Identity>{
    for (final account in store.all())
      (
        provider: account.provider,
        accountId: account.accountId,
        authProfileId:
            _profile(account.provider, account.authProfileId) ??
            account.authProfileId,
      ),
  };
  var added = 0;
  for (final row in incoming) {
    final config = _decodeRow(row);
    if (config == null || !known.add(config.identity)) continue;
    final (provider: provider, accountId: account, authProfileId: profile) =
        config.identity;
    final id = SourceId(generateUuidV4());
    final now = DateTime.now().toUtc();
    store.save(
      SourceAccount(
        id: id,
        provider: provider,
        accountId: account,
        authProfileId: profile,
        displayName: config.displayName,
        credentialRef: 'comicnotes/$provider/${id.value}',
        createdAt: now,
        updatedAt: now,
        lifecycle: SourceLifecycle.disconnected,
      ),
    );
    added++;
  }
  return added;
}

_SourceConfig? _decodeRow(Object? row) {
  if (row is! Map<String, Object?> ||
      row.length != _fields.length ||
      !row.keys.every(_fields.contains)) {
    return null;
  }
  return _validate(
    row['provider'],
    row['accountId'],
    row['authProfileId'],
    row['displayName'],
  );
}

_SourceConfig? _validate(
  Object? provider,
  Object? accountId,
  Object? profile,
  Object? displayName,
) {
  if (provider is! String ||
      accountId is! String ||
      profile is! String ||
      displayName is! String ||
      !_plain(accountId, 256) ||
      !_plain(displayName, 256) ||
      displayName.contains('://')) {
    return null;
  }
  final validAccount = switch (provider) {
    'baidu' => _baiduAccount.hasMatch(accountId),
    'onedrive' => _oneDriveAccount.hasMatch(accountId),
    'webdav' || 'nutstore' => !_webDavAccountDelimiters.hasMatch(accountId),
    _ => false,
  };
  final authProfileId = validAccount ? _profile(provider, profile) : null;
  if (authProfileId == null) return null;
  return (
    identity: (
      provider: provider,
      accountId: accountId,
      authProfileId: authProfileId,
    ),
    displayName: displayName,
  );
}

String? _profile(String provider, String value) {
  if (!_plain(value, 2048)) return null;
  return switch (provider) {
    'baidu' => _baiduProfile.hasMatch(value) ? value : null,
    'onedrive' =>
      OneDriveAuth.validClientId(value) ? value.toLowerCase() : null,
    'nutstore' =>
      value == WebDavStorageSource.nutstoreEndpoint.toString() ? value : null,
    'webdav' => _webDavEndpoint(value),
    _ => null,
  };
}

String? _webDavEndpoint(String value) {
  try {
    return WebDavStorageSource.parseEndpoint(value).toString();
  } on FormatException {
    return null;
  }
}

bool _plain(String value, int maxLength) =>
    value.isNotEmpty &&
    value.length <= maxLength &&
    value == value.trim() &&
    !_control.hasMatch(value);
