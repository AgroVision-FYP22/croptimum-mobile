import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/test_payload.dart';
import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

TaskRequest build({
  Map<String, TaskInput>? inputs,
  DateTime? deadlineAt,
  String locale = 'si',
}) => TaskRequest(
  correlation: sampleCorrelation(),
  inputs:
      inputs ??
      {
        'topic': TextInput('early blight'),
        'photo': ArtifactInput(sampleArtifact()),
        'history': PayloadInput(TestPayload('earlier answer')),
      },
  deadlineAt: deadlineAt ?? DateTime.utc(2026, 12, 14, 10, 0, 30),
  locale: locale,
);

TaskRequest decode(Map<String, Object?> json) =>
    TaskRequest.fromJson(json, testDecoders);

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('task_request');
    expect(wire(build().toJson()), json);
    expect(wire(decode(json).toJson()), json);
  });

  test('rejects a bad port name', () {
    final json = fixture('task_request');
    child(json, 'inputs')['Bad_port'] = {'kind': 'text', 'value': 'x'};
    expect(() => decode(json), throwsDecodeAt(r'$.inputs.Bad_port'));
    expect(
      () => build(inputs: {'Bad_port': TextInput('x')}),
      throwsArgumentError,
    );
  });

  test('rejects more than eight ports', () {
    const ports = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i'];
    final json = fixture('task_request')
      ..['inputs'] = {
        for (final port in ports) port: {'kind': 'text', 'value': 'x'},
      };
    expect(() => decode(json), throwsDecodeAt(r'$.inputs'));
    expect(
      () => build(inputs: {for (final port in ports) port: TextInput('x')}),
      throwsArgumentError,
    );
  });

  test('reports the path inside a bad input', () {
    final json = fixture('task_request');
    child(child(json, 'inputs'), 'topic')['value'] = 3;
    expect(() => decode(json), throwsDecodeAt(r'$.inputs.topic.value'));
  });

  test('rejects a bad locale', () {
    final json = fixture('task_request')..['locale'] = 'Sinhala';
    expect(() => decode(json), throwsDecodeAt(r'$.locale'));
    expect(() => build(locale: 'en_US'), throwsArgumentError);
    expect(build(locale: 'en-LK').locale, 'en-LK');
  });

  test('rejects a deadline that is not UTC', () {
    final json = fixture('task_request')
      ..['deadlineAt'] = '2026-12-14T15:30:30.000+05:30';
    expect(() => decode(json), throwsDecodeAt(r'$.deadlineAt'));
    expect(
      () => build(deadlineAt: DateTime(2026, 12, 14)),
      throwsArgumentError,
    );
  });

  test('keeps its inputs unmodifiable', () {
    expect(() => build().inputs.clear(), throwsUnsupportedError);
    expect(
      () => decode(fixture('task_request')).inputs.clear(),
      throwsUnsupportedError,
    );
  });

  test('round trips deadlines at both ends of the year range', () {
    for (final at in boundaryTimestamps) {
      final json = wire(build(deadlineAt: at).toJson());
      expect(wire(decode(json).toJson()), json);
    }
  });

  test('rejects a deadline outside the years 0000 to 9999', () {
    for (final at in outOfRangeTimestamps) {
      expect(() => build(deadlineAt: at), throwsArgumentError);
    }
  });
}
