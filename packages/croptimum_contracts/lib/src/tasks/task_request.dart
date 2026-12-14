import '../json/field_rules.dart';
import '../json/json_reader.dart';
import 'correlation.dart';
import 'task_input.dart';
import 'task_payload.dart';

/// What a worker is asked to do.
final class TaskRequest {
  /// Creates a validated request.
  TaskRequest({
    required this.correlation,
    required Map<String, TaskInput> inputs,
    required this.deadlineAt,
    required this.locale,
  }) : inputs = Map.unmodifiable(inputs) {
    checkSize(this.inputs.length, 'inputs', max: maxInputs);
    for (final port in this.inputs.keys) {
      checkString(port, 'inputs port', pattern: portPattern);
    }
    checkTimestamp(deadlineAt, 'deadlineAt');
    checkString(locale, 'locale', pattern: localePattern);
  }

  /// Decodes a request found at [path].
  static TaskRequest fromJson(
    Object? json,
    PayloadDecoders decoders, [
    String path = r'$',
  ]) {
    final r = JsonReader(json, path);
    final value = TaskRequest(
      correlation: Correlation.fromJson(
        r.requireValue('correlation'),
        r.pathOf('correlation'),
      ),
      inputs: r.requireMap(
        'inputs',
        (value, path) => TaskInput.fromJson(value, decoders, path),
        keyPattern: portPattern,
        maxEntries: maxInputs,
      ),
      deadlineAt: r.requireTimestamp('deadlineAt'),
      locale: r.requireString('locale', pattern: localePattern),
    );
    r.done();
    return value;
  }

  /// Most input ports one request may bind.
  static const int maxInputs = 8;

  /// Identifies this attempt.
  final Correlation correlation;

  /// Port name to value.
  final Map<String, TaskInput> inputs;

  /// Wall-clock limit in UTC.
  final DateTime deadlineAt;

  /// BCP 47 tag, e.g. `si`.
  final String locale;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'correlation': correlation.toJson(),
    'inputs': {
      for (final MapEntry(:key, :value) in inputs.entries) key: value.toJson(),
    },
    'deadlineAt': JsonWrite.toUtcIso(deadlineAt),
    'locale': locale,
  };
}
