import 'dart:convert';

import 'package:comicnotes_sources/comicnotes_sources.dart'
    show isQuarkLocalAccountId;

/// Stable provider references. The provider session, local SourceId and
/// credential are only used by the device which authorizes this reference.
final class LibraryRemoteReference {
  const LibraryRemoteReference({
    required this.documentId,
    required this.provider,
    required this.accountId,
    required this.fileId,
    this.size,
    this.revision,
  });
  final String documentId, provider, accountId, fileId;
  final int? size;
  final String? revision;

  bool get isQuarkLocal =>
      provider == 'quark' && isQuarkLocalAccountId(accountId);

  Object toJson() => [documentId, provider, accountId, fileId, size, revision];

  factory LibraryRemoteReference.fromJson(
    Object? value, {
    bool allowQuarkLocal = false,
  }) {
    if (value
        case [
          final String document,
          final String provider,
          final String account,
          final String file,
          final int? size,
          final String? revision,
        ]
        when _identifier(document) &&
            _identifier(account) &&
            (size == null || size >= 0) &&
            (revision == null || _revision.hasMatch(revision)) &&
            isFile(provider, file) &&
            hasPortableAccount(
              provider,
              account,
              allowQuarkLocal: allowQuarkLocal,
            ) &&
            (provider != 'quark' ||
                revision == null ||
                _quarkRevision.hasMatch(revision)) &&
            (provider != '115' ||
                (size != null &&
                    revision != null &&
                    _pan115Revision.hasMatch(revision) &&
                    revision.endsWith(':$size')))) {
      return LibraryRemoteReference(
        documentId: document,
        provider: provider,
        accountId: account,
        fileId: file,
        size: size,
        revision: revision,
      );
    }
    throw const FormatException('Invalid portable remote replica');
  }

  static bool _identifier(String value) =>
      value.isNotEmpty && value.length <= 512 && !value.contains('\u0000');
  static final _revision = RegExp(r'^[A-Za-z0-9._,;: +\-{}"=]{1,256}$');
  static final _quarkAccount = RegExp(r'^uid-sha256:[a-f0-9]{64}$');
  static final _quarkRevision = RegExp(r'^mtime:[1-9][0-9]*$');
  static final _control = RegExp(r'[\x00-\x1f\x7f]');
  static const _quarkFilePrefix = 'quark:file/';
  static final _baidu = RegExp(r'^[1-9][0-9]{0,18}$');
  static final _pan115Id = RegExp(r'^[1-9][0-9]{0,19}$');
  static final _pan115Revision = RegExp(r'^sha1:[a-f0-9]{40}:(0|[1-9][0-9]*)$');
  static const _pan115FilePrefix = '115:file/';
  static final _oneDrive = RegExp(
    r"^onedrive:item:[A-Za-z0-9_.~%!'()*-]+:[A-Za-z0-9_.~%!'()*-]+$",
  );

  static bool hasPortableAccount(
    String provider,
    String accountId, {
    bool allowQuarkLocal = false,
  }) => switch (provider) {
    '115' => _pan115Id.hasMatch(accountId),
    'quark' =>
      _quarkAccount.hasMatch(accountId) ||
          (allowQuarkLocal && isQuarkLocalAccountId(accountId)),
    _ => true,
  };

  static bool isFile(String provider, String file) => switch (provider) {
    'baidu' => _baidu.hasMatch(file) && int.tryParse(file) != null,
    '115' => _pan115Id.hasMatch(file),
    'onedrive' => file.length <= 1024 && _oneDrive.hasMatch(file),
    'quark' => file.trim().isNotEmpty && !_control.hasMatch(file),
    _ => false,
  };

  static String? fileIdForLocator(String provider, String locator) {
    final String file;
    switch (provider) {
      case 'baidu':
        if (!locator.startsWith('file:')) return null;
        file = locator.substring(5);
      case '115':
        if (!locator.startsWith(_pan115FilePrefix)) return null;
        file = locator.substring(_pan115FilePrefix.length);
      case 'quark':
        if (!locator.startsWith(_quarkFilePrefix)) return null;
        final encoded = locator.substring(_quarkFilePrefix.length);
        try {
          file = Uri.decodeComponent(encoded);
          if (Uri.encodeComponent(file) != encoded) return null;
        } on FormatException {
          return null;
        } on ArgumentError {
          return null;
        }
      default:
        file = locator;
    }
    return isFile(provider, file) ? file : null;
  }

  String get locator => switch (provider) {
    'baidu' => 'file:$fileId',
    '115' => '$_pan115FilePrefix$fileId',
    'quark' => '$_quarkFilePrefix${Uri.encodeComponent(fileId)}',
    _ => fileId,
  };

  String get boundId =>
      'sync-remote-${base64Url.encode(utf8.encode(jsonEncode([documentId, provider, accountId, fileId])))}';
}
