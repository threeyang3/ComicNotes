import 'package:comicnotes_core/comicnotes_core.dart';

import 'library_remote_reference.dart';

/// A user-confirmed replacement for one Baidu file of a verified document.
/// Device SourceIds and physical file deletion are outside this operation.
final class LibraryRemoteRelocation {
  const LibraryRemoteRelocation({
    required this.id,
    required this.documentId,
    required this.accountId,
    required this.previousFileId,
    required this.fileId,
    required this.format,
    required this.fingerprint,
    required this.pageCount,
    required this.updatedAt,
    this.size,
    this.revision,
  });

  final String id, accountId, previousFileId, fileId, fingerprint;
  final DocumentId documentId;
  final DocumentFormat format;
  final int pageCount;
  final DateTime updatedAt;
  final int? size;
  final String? revision;

  LibraryRemoteReference get destination => LibraryRemoteReference(
    documentId: documentId.value,
    provider: 'baidu',
    accountId: accountId,
    fileId: fileId,
    size: size,
    revision: revision,
  );

  static final _operationId = RegExp(r'^[a-zA-Z0-9_.-]{1,128}$');
  static final _hash = RegExp(r'^[a-f0-9]{64}$');

  bool get valid {
    final prefix = switch (format) {
      DocumentFormat.cbz => '',
      DocumentFormat.epub => 'epub-v1:',
      DocumentFormat.mobi => 'mobi-sha256:',
      DocumentFormat.pdf => 'pdf-sha256:',
      _ => null,
    };
    if (prefix == null ||
        !_operationId.hasMatch(id) ||
        pageCount <= 0 ||
        !updatedAt.isUtc ||
        !fingerprint.startsWith(prefix) ||
        !_hash.hasMatch(fingerprint.substring(prefix.length)) ||
        previousFileId == fileId ||
        !LibraryRemoteReference.isFile('baidu', previousFileId)) {
      return false;
    }
    try {
      LibraryRemoteReference.fromJson(destination.toJson());
      return true;
    } on FormatException {
      return false;
    }
  }

  Object toJson() => [
    id,
    documentId.value,
    accountId,
    previousFileId,
    fileId,
    format.name,
    fingerprint,
    pageCount,
    updatedAt.toUtc().toIso8601String(),
    size,
    revision,
  ];

  factory LibraryRemoteRelocation.fromJson(Object? value) {
    if (value case [
      final String id,
      final String documentId,
      final String accountId,
      final String previousFileId,
      final String fileId,
      final String formatName,
      final String fingerprint,
      final int pageCount,
      final String updated,
      final int? size,
      final String? revision,
    ]) {
      final format = DocumentFormat.values
          .where((format) => format.name == formatName)
          .firstOrNull;
      final updatedAt = DateTime.tryParse(updated);
      if (format != null && updatedAt != null) {
        final operation = LibraryRemoteRelocation(
          id: id,
          documentId: DocumentId(documentId),
          accountId: accountId,
          previousFileId: previousFileId,
          fileId: fileId,
          format: format,
          fingerprint: fingerprint,
          pageCount: pageCount,
          updatedAt: updatedAt,
          size: size,
          revision: revision,
        );
        if (operation.valid) return operation;
      }
    }
    throw const FormatException('Invalid Baidu relocation');
  }
}
