import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum NoteTagOperation { add, remove, replace }

/// Shared note mutations for the reader, workspace, and platform editors.
/// Source anchors are immutable during content edits. Durable image preparation
/// completes before the annotation becomes visible in the store.
class NoteService {
  NoteService(this.store, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AnnotationStore store;
  final DateTime Function() _now;

  Future<Annotation> save(
    Annotation note, {
    Future<void> Function(Annotation)? prepareAttachment,
  }) async {
    _checkNotDeleted(note);
    await prepareAttachment?.call(note);
    _checkNotDeleted(note);
    store.save(note);
    return note;
  }

  Annotation update(
    Annotation note, {
    required String body,
    required Iterable<String> tags,
    String? title,
    AnnotationReviewStatus? reviewStatus,
  }) {
    final current = _reload([note]);
    if (current.isEmpty) throw StateError(tr('笔记已删除或不存在'));
    final edited = Annotation.fromJson({
      ...current.single.toJson(),
      'body': body.trim(),
      'tags': tags.toList(),
      'title': title?.trim() ?? current.single.title,
      'reviewStatus': (reviewStatus ?? current.single.reviewStatus).name,
      'updatedAt': _now().toUtc().toIso8601String(),
    });
    store.save(edited);
    return edited;
  }

  /// Rename the current record without replacing edits made since the capture
  /// prompt or workspace card was opened.
  Annotation rename(Annotation note, String title) {
    final name = title.trim();
    if (name.isEmpty) throw ArgumentError.value(title, 'title');
    final current = _reload([note]);
    if (current.isEmpty) throw StateError(tr('笔记已删除或不存在'));
    if (current.single.title == name) return current.single;
    final renamed = Annotation.fromJson({
      ...current.single.toJson(),
      'title': name,
      'updatedAt': _now().toUtc().toIso8601String(),
    });
    store.save(renamed);
    return renamed;
  }

  void delete(Annotation note) => deleteAll([note]);

  void restore(Annotation note) => restoreAll([note]);

  /// Delete is a durable, recoverable state change. Content timestamps and
  /// source anchors are untouched; repeating a delete does not reset retention.
  List<Annotation> deleteAll(Iterable<Annotation> notes) {
    final deletedAt = _now().toUtc().toIso8601String();
    final changed = _reload(notes)
        .map(
          (note) =>
              Annotation.fromJson({...note.toJson(), 'deletedAt': deletedAt}),
        )
        .toList();
    store.saveAll(changed);
    return changed;
  }

  List<Annotation> restoreAll(Iterable<Annotation> notes) {
    final changed = _reload(notes, deletion: AnnotationDeletion.deleted)
        .map(
          (note) => Annotation.fromJson({...note.toJson(), 'deletedAt': null}),
        )
        .toList();
    store.saveAll(changed);
    return changed;
  }

  /// Permanent deletion is permitted only for records currently in the trash.
  /// Return actual removed records so callers can reclaim unreferenced images
  /// after the database commit, never before it.
  List<Annotation> permanentlyDeleteAll(Iterable<Annotation> notes) {
    final current = _reload(notes, deletion: AnnotationDeletion.deleted);
    store.deleteAll(current.map((note) => note.id));
    return current;
  }

  /// Explicit maintenance operation, not a side effect of viewing the trash.
  List<Annotation> purgeExpiredTrash({
    Duration retention = const Duration(days: 30),
  }) {
    if (retention.isNegative) throw ArgumentError.value(retention, 'retention');
    final cutoff = _now().toUtc().subtract(retention);
    final query = AnnotationQuery(deletion: AnnotationDeletion.deleted);
    final count = store.count(query);
    if (count == 0) return const [];
    final expired = store
        .query(
          AnnotationQuery(deletion: AnnotationDeletion.deleted, limit: count),
        )
        .where((note) => !note.deletedAt!.isAfter(cutoff));
    return permanentlyDeleteAll(expired);
  }

  List<Annotation> changeReviewStatus(
    Iterable<Annotation> notes,
    AnnotationReviewStatus status,
  ) {
    final updatedAt = _now().toUtc().toIso8601String();
    final current = _reload(notes);
    final changed = [
      for (final note in current)
        if (note.reviewStatus != status)
          Annotation.fromJson({
            ...note.toJson(),
            'reviewStatus': status.name,
            'updatedAt': updatedAt,
          }),
    ];
    store.saveAll(changed);
    return changed;
  }

  void _checkNotDeleted(Annotation note) {
    if (note.deletedAt == null &&
        _reload([note], deletion: AnnotationDeletion.deleted).isNotEmpty) {
      throw StateError(tr('笔记已移入回收站，请先恢复'));
    }
  }

  List<Annotation> _reload(
    Iterable<Annotation> notes, {
    AnnotationDeletion deletion = AnnotationDeletion.active,
  }) {
    final selected = notes.map((note) => note.id).toSet();
    if (selected.isEmpty) return const [];
    return store.query(
      AnnotationQuery(
        annotationIds: selected,
        deletion: deletion,
        limit: selected.length,
      ),
    );
  }

  /// Validate every result before committing the selection as one operation.
  /// Reload selected IDs so a later batch does not overwrite intervening edits.
  List<Annotation> changeTags(
    Iterable<Annotation> notes,
    Iterable<String> tags, {
    required NoteTagOperation operation,
  }) {
    final current = _reload(notes);
    final changes = tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet();
    final updatedAt = _now().toUtc().toIso8601String();
    final changed = <Annotation>[];
    final result = <Annotation>[];
    for (final note in current) {
      final nextTags = switch (operation) {
        NoteTagOperation.add => {...note.tags, ...changes},
        NoteTagOperation.remove => note.tags.toSet().difference(changes),
        NoteTagOperation.replace => changes,
      };
      final unchanged =
          nextTags.length == note.tags.length &&
          nextTags.every(note.tags.contains);
      if (unchanged) {
        result.add(note);
      } else {
        final updated = Annotation.fromJson({
          ...note.toJson(),
          'tags': nextTags.toList(),
          'updatedAt': updatedAt,
        });
        changed.add(updated);
        result.add(updated);
      }
    }
    store.saveAll(changed);
    return result;
  }

  /// Counts refer to active notes. Recycled notes retain their own labels until
  /// restored, and never contribute to normal organization or suggestions.
  Map<String, int> tagCounts({
    Iterable<AnnotationKind> kinds = const [],
    AnnotationVisibility visibility = const AnnotationVisibility(),
  }) {
    final count = store.count(
      AnnotationQuery(kinds: kinds, visibility: visibility),
    );
    if (count == 0) return const {};
    final result = <String, int>{};
    for (final note in store.query(
      AnnotationQuery(kinds: kinds, limit: count, visibility: visibility),
    )) {
      for (final tag in note.tags) {
        result.update(tag, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return Map.unmodifiable(result);
  }

  List<Annotation> renameTag(String source, String target) =>
      mergeTags([source], target);

  /// Validate all resulting annotations before the store's atomic saveAll.
  List<Annotation> mergeTags(
    Iterable<String> sources,
    String target, {
    Iterable<AnnotationKind> kinds = const [],
    AnnotationVisibility visibility = const AnnotationVisibility(),
  }) {
    final from = sources
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet();
    final to = target.trim();
    if (to.isEmpty || to.runes.length > 64) {
      throw ArgumentError.value(target, 'target', tr('标签须为 1 至 64 字'));
    }
    if (from.isEmpty) return const [];
    final query = AnnotationQuery(
      kinds: kinds,
      tags: from,
      tagMatch: AnnotationTagMatch.any,
      visibility: visibility,
    );
    final count = store.count(query);
    if (count == 0) return const [];
    final current = store.query(
      AnnotationQuery(
        kinds: kinds,
        tags: from,
        tagMatch: AnnotationTagMatch.any,
        visibility: visibility,
        limit: count,
      ),
    );
    final updatedAt = _now().toUtc().toIso8601String();
    final changed = <Annotation>[];
    for (final note in current) {
      final tags = note.tags.toSet().difference(from)..add(to);
      if (tags.length == note.tags.length && tags.every(note.tags.contains))
        continue;
      changed.add(
        Annotation.fromJson({
          ...note.toJson(),
          'tags': tags.toList(),
          'updatedAt': updatedAt,
        }),
      );
    }
    store.saveAll(changed);
    return changed;
  }
}
