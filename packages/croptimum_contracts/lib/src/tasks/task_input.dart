import '../json/field_rules.dart';
import '../json/json_reader.dart';
import 'artifact_ref.dart';
import 'task_payload.dart';

/// Value bound to one input port of a task.
sealed class TaskInput {
  const TaskInput();

  /// Decodes an input found at [path].
  static TaskInput fromJson(
    Object? json,
    PayloadDecoders decoders, [
    String path = r'$',
  ]) {
    final r = JsonReader(json, path);
    final TaskInput value;
    switch (r.requireString('kind')) {
      case 'text':
        value = TextInput(r.requireString('value'));
      case 'artifact':
        value = ArtifactInput(
          ArtifactRef.fromJson(r.requireValue('value'), r.pathOf('value')),
        );
      case 'payload':
        value = PayloadInput(
          decoders.decode(
            r.requireString('payloadType'),
            r.requireValue('value'),
            typePath: r.pathOf('payloadType'),
            payloadPath: r.pathOf('value'),
          ),
        );
      default:
        r.fail('kind', 'unknown value');
    }
    r.done();
    return value;
  }

  /// JSON form, tagged with `kind`.
  Map<String, Object?> toJson();
}

/// Plain text, such as a topic.
final class TextInput extends TaskInput {
  /// Wraps non-empty text.
  TextInput(this.value) {
    checkString(value, 'value');
  }

  /// The text.
  final String value;

  @override
  Map<String, Object?> toJson() => {'kind': 'text', 'value': value};
}

/// A reference to a binary asset, such as a photo.
final class ArtifactInput extends TaskInput {
  /// Wraps a reference.
  const ArtifactInput(this.artifact);

  /// The referenced asset.
  final ArtifactRef artifact;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'artifact',
    'value': artifact.toJson(),
  };
}

/// The typed output of an earlier task.
final class PayloadInput extends TaskInput {
  /// Wraps a typed payload.
  const PayloadInput(this.payload);

  /// The earlier output.
  final TaskPayload payload;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'payload',
    'payloadType': payload.payloadType,
    'value': payload.toJson(),
  };
}
