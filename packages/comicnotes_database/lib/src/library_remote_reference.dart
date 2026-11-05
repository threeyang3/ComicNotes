import 'dart:convert';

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

  Object toJson() => [documentId, provider, accountId, fileId, size, revision];

  factory LibraryRemoteReference.fromJson(Object? value) {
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
            isFile(provider, file)) {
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
  static final _baidu = RegExp(r'^[1-9][0-9]{0,18}$');
  static final _oneDrive = RegExp(
    r"^onedrive:item:[A-Za-z0-9_.~%!'()*-]+:[A-Za-z0-9_.~%!'()*-]+$",
  );

  static bool isFile(String provider, String file) => switch (provider) {
    'baidu' => _baidu.hasMatch(file) && int.tryParse(file) != null,
    'onedrive' => file.length <= 1024 && _oneDrive.hasMatch(file),
    _ => false,
  };

  String get locator => provider == 'baidu' ? 'file:$fileId' : fileId;

  String get boundId =>
      'sync-remote-${base64Url.encode(utf8.encode(jsonEncode([documentId, provider, accountId, fileId])))}';
}
