import 'package:comicnotes_core/comicnotes_core.dart';

class LibraryEntry {
  const LibraryEntry({
    required this.series,
    required this.publication,
    required this.document,
    this.documentPages = const [],
    this.progress,
    this.readOverride,
    this.replica,
    this.edition,
    this.editionIsManual = false,
    this.editionPublisher,
    this.originLocations = const [],
    this.isSyncedOnly = false,
    this.baiduUpload,
  });

  final String? edition;
  final bool editionIsManual;

  /// The saved publisher of this file's edition, when known.
  final String? editionPublisher;
  final Series series;
  final Publication publication;
  final Document document;
  final List<DocumentPage> documentPages;
  final DocumentReplica? replica;
  final DocumentProgress? progress;

  /// Explicitly marked read or unread. Null follows the actual page progress.
  final bool? readOverride;

  /// Previously registered locations. These are display text, not replicas.
  final List<String> originLocations;

  /// This record arrived from another device and has no readable replica.
  final bool isSyncedOnly;

  final BaiduUploadedReplica? baiduUpload;

  double get progressFraction => progress?.fractionOf(document.pageCount) ?? 0;
  bool get isRead => readOverride ?? (progress?.completed == true);
  bool get isReading => readOverride == null && progress?.completed == false;

  bool get hasResumePosition {
    final position = progress;
    if (position == null) return false;
    final pageCount = document.pageCount;
    if (pageCount <= 0) return !position.completed;
    // The final two-page spread can store its first page as the cursor.
    return position.pageIndex < pageCount - (position.completed ? 2 : 1);
  }
}

/// Identifies an uploaded file without publishing an account ID or credentials.
final class BaiduUploadedReplica {
  const BaiduUploadedReplica({required this.accountKey, required this.fsid});

  final String accountKey;
  final String fsid;

  static final _accountKeyPattern = RegExp(r'^[a-f0-9]{64}$');
  static final _fsidPattern = RegExp(r'^[1-9][0-9]{0,18}$');

  bool get isValid =>
      _accountKeyPattern.hasMatch(accountKey) &&
      _fsidPattern.hasMatch(fsid) &&
      int.tryParse(fsid) != null;

  @override
  bool operator ==(Object other) =>
      other is BaiduUploadedReplica &&
      accountKey == other.accountKey &&
      fsid == other.fsid;

  @override
  int get hashCode => Object.hash(accountKey, fsid);
}
