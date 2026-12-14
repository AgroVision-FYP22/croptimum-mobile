import '../json/field_rules.dart';

/// How a task attempt ended.
enum TaskStatus {
  ok('ok'),
  partial('partial'),
  failed('failed'),
  cancelled('cancelled');

  const TaskStatus(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static TaskStatus fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
