import 'package:comicnotes_annotations/comicnotes_annotations.dart';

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
    await prepareAttachment?.call(note);
    store.save(note);
    return note;
  }

  Annotation update(
    Annotation note, {
    required String body,
    required Iterable<String> tags,
  }) {
    final edited = Annotation.fromJson({
      ...note.toJson(),
      'body': body.trim(),
      'tags': tags.toList(),
      'updatedAt': _now().toUtc().toIso8601String(),
    });
    store.save(edited);
    return edited;
  }

  void delete(Annotation note) => store.delete(note.id);

  void restore(Annotation note) => store.save(note);

  /// Validate every result before committing the selection as one operation.
  /// Reload selected IDs so a later batch does not overwrite intervening edits.
  List<Annotation> changeTags(
    Iterable<Annotation> notes,
    Iterable<String> tags, {
    required NoteTagOperation operation,
  }) {
    final selected = notes.map((note) => note.id).toSet();
    if (selected.isEmpty) return const [];
    final current = store.query(
      AnnotationQuery(annotationIds: selected, limit: selected.length),
    );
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
}
