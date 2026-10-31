import 'dart:math';

import 'package:meta/meta.dart';

@immutable
abstract base class ValueId {
  const ValueId(this.value) : assert(value != '', 'IDs cannot be empty');
  final String value;

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is ValueId &&
      other.value == value;
  @override
  int get hashCode => Object.hash(runtimeType, value);
  @override
  String toString() => value;
}

@immutable
final class SeriesId extends ValueId {
  const SeriesId(super.value);
}

@immutable
final class PublicationId extends ValueId {
  const PublicationId(super.value);
}

@immutable
final class DocumentId extends ValueId {
  const DocumentId(super.value);
}

@immutable
final class DocumentReplicaId extends ValueId {
  const DocumentReplicaId(super.value);
}

@immutable
final class PageId extends ValueId {
  const PageId(super.value);
}

@immutable
final class ShelfId extends ValueId {
  const ShelfId(super.value);
}

@immutable
final class SourceId extends ValueId {
  const SourceId(super.value);
}

@immutable
final class AnnotationId extends ValueId {
  const AnnotationId(super.value);
}

@Deprecated('Use a domain-specific ID')
@immutable
final class EntityId extends ValueId {
  const EntityId(super.value);
}

SeriesId asSeriesId(Object id) => id is SeriesId ? id : SeriesId(_idValue(id));
PublicationId asPublicationId(Object id) =>
    id is PublicationId ? id : PublicationId(_idValue(id));
DocumentId asDocumentId(Object id) =>
    id is DocumentId ? id : DocumentId(_idValue(id));
DocumentReplicaId asDocumentReplicaId(Object id) =>
    id is DocumentReplicaId ? id : DocumentReplicaId(_idValue(id));
PageId asPageId(Object id) => id is PageId ? id : PageId(_idValue(id));
ShelfId asShelfId(Object id) => id is ShelfId ? id : ShelfId(_idValue(id));
SourceId asSourceId(Object id) => id is SourceId ? id : SourceId(_idValue(id));
AnnotationId asAnnotationId(Object id) =>
    id is AnnotationId ? id : AnnotationId(_idValue(id));

String _idValue(Object id) => id is ValueId ? id.value : id.toString();

String generateUuidV4() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0'));
  final value = hex.join();
  return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
      '${value.substring(12, 16)}-${value.substring(16, 20)}-'
      '${value.substring(20)}';
}
