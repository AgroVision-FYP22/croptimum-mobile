import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/test_payload.dart';
import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

void main() {
  test('matches its golden fixture', () {
    final json = fixture('task_input');
    expect(wire(ArtifactInput(sampleArtifact()).toJson()), json);
    expect(wire(TaskInput.fromJson(json, testDecoders).toJson()), json);
  });

  test('round trips all three kinds', () {
    final inputs = <TaskInput>[
      TextInput('early blight'),
      ArtifactInput(sampleArtifact()),
      PayloadInput(TestPayload('note', claims: [sampleClaim()])),
    ];
    for (final input in inputs) {
      final json = wire(input.toJson());
      final decoded = TaskInput.fromJson(json, testDecoders);
      expect(decoded.runtimeType, input.runtimeType);
      expect(wire(decoded.toJson()), json);
    }
  });

  test('rejects an unknown kind', () {
    expect(
      () => TaskInput.fromJson({'kind': 'audio', 'value': 'x'}, testDecoders),
      throwsDecodeAt(r'$.kind'),
    );
  });

  test('rejects an unknown payload type', () {
    expect(
      () => TaskInput.fromJson({
        'kind': 'payload',
        'payloadType': 'Soil',
        'value': <String, Object?>{},
      }, testDecoders),
      throwsDecodeAt(r'$.payloadType'),
    );
  });

  test('rejects payloadType on a text input', () {
    expect(
      () => TaskInput.fromJson({
        'kind': 'text',
        'value': 'x',
        'payloadType': 'Test',
      }, testDecoders),
      throwsDecodeAt(r'$.payloadType'),
    );
  });

  test('rejects empty text', () {
    expect(() => TextInput(''), throwsArgumentError);
    expect(
      () => TaskInput.fromJson({'kind': 'text', 'value': ''}, testDecoders),
      throwsDecodeAt(r'$.value'),
    );
  });
}
