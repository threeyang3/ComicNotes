import 'package:comicnotes_annotations/comicnotes_annotations.dart';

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
}
