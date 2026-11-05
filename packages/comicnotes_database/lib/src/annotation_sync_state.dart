import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';

/// A stable head and its ancestors for one independently edited note domain.
/// Unversioned V1 rows have deterministic heads, so a migrated device can
/// recognize its common base even when another peer edited it while offline.
class AnnotationSyncRevision {
  AnnotationSyncRevision._(this.head, Iterable<String> ancestors)
    : ancestors = Set.unmodifiable(ancestors);

  final String head;
  final Set<String> ancestors;

  factory AnnotationSyncRevision.legacy(Object? value) =>
      AnnotationSyncRevision._(_digest(value), const []);

  factory AnnotationSyncRevision.edit(AnnotationSyncRevision previous) =>
      AnnotationSyncRevision._(_digest(generateUuidV4()), {
        previous.head,
        ...previous.ancestors,
      });

  /// Equivalent branches and explicit choices can join their observed heads.
  /// A stable join avoids generating a fresh edit during every remote merge.
  factory AnnotationSyncRevision.join(
    Iterable<AnnotationSyncRevision> revisions, {
    Object? choice,
  }) {
    final byHead = {for (final revision in revisions) revision.head: revision};
    if (byHead.length == 1 && choice == null) return byHead.values.single;
    final heads = byHead.keys.toList()..sort();
    return AnnotationSyncRevision._(_digest([heads, choice]), {
      ...heads,
      for (final revision in byHead.values) ...revision.ancestors,
    });
  }

  factory AnnotationSyncRevision.fromJson(Object? value) {
    if (value case {
      'head': final String head,
      'ancestors': final List<Object?> ancestors,
    } when value.length == 2 && _revisionId.hasMatch(head)) {
      final unique = <String>{};
      for (final ancestor in ancestors) {
        if (ancestor is! String ||
            !_revisionId.hasMatch(ancestor) ||
            ancestor == head ||
            !unique.add(ancestor)) {
          throw const FormatException('Invalid annotation revision ancestry');
        }
      }
      return AnnotationSyncRevision._(head, unique);
    }
    throw const FormatException('Invalid annotation revision');
  }

  Map<String, Object?> toJson() => {
    'head': head,
    'ancestors': ancestors.toList()..sort(),
  };
}

class AnnotationSyncState {
  const AnnotationSyncState(this.note, {this.content, this.trash});

  final Annotation note;
  final AnnotationSyncRevision? content;
  final AnnotationSyncRevision? trash;

  AnnotationSyncRevision get contentRevision =>
      content ?? AnnotationSyncRevision.legacy(contentSnapshot(note));

  AnnotationSyncRevision get trashRevision =>
      trash ?? AnnotationSyncRevision.legacy(trashSnapshot(note));

  static Map<String, Object?> contentSnapshot(
    Annotation note, {
    bool includeTimestamp = true,
  }) => {
    'body': note.body,
    'title': note.title,
    'tags': note.tags,
    'reviewStatus': note.reviewStatus.name,
    'style': note.style.toJson(),
    if (includeTimestamp) 'updatedAt': note.updatedAt.toUtc().toIso8601String(),
  };

  static String? trashSnapshot(Annotation note) =>
      note.deletedAt?.toUtc().toIso8601String();

  Map<String, Object?> toJson() => {
    'note': note.toJson(),
    if (content case final revision?) 'content': revision.toJson(),
    if (trash case final revision?) 'trash': revision.toJson(),
  };
}

final _revisionId = RegExp(r'^[0-9a-f]{64}$');

String _digest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();
