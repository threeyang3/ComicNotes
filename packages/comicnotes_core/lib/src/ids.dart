import 'package:meta/meta.dart';

@immutable
class EntityId {
  const EntityId(this.value)
    : assert(value != '', 'Entity IDs cannot be empty');

  final String value;

  @override
  bool operator ==(Object other) => other is EntityId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}
