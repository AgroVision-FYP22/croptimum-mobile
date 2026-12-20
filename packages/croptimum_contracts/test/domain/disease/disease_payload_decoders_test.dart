import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../../support/disease_samples.dart';
import '../../support/fixtures.dart';
import '../../support/matchers.dart';
import '../../support/samples.dart';

TaskResult result(TaskPayload payload, {List<EvidenceReference>? evidence}) =>
    TaskResult.partial(
      correlation: sampleCorrelation(),
      payload: payload,
      evidence: evidence ?? [sampleEvidence()],
      gaps: ['disease.unreviewed_source'],
      producedAt: DateTime.utc(2026, 12, 14, 10),
      implementationVersion: '1.0.0',
    );

TaskResult decode(Map<String, Object?> json) =>
    TaskResult.fromJson(json, diseasePayloadDecoders);

void main() {
  final payloads = <String, TaskPayload>{
    'Disease': sampleDiseasePayload(),
    'Guidance': sampleGuidancePayload(),
  };

  for (final MapEntry(key: type, value: payload) in payloads.entries) {
    group(type, () {
      test('round trips inside a task result', () {
        final json = wire(result(payload).toJson());
        expect(json['payloadType'], type);
        final decoded = decode(json);
        expect(decoded.payload.runtimeType, payload.runtimeType);
        expect(wire(decoded.toJson()), json);
      });

      test('is rejected when a claim cites missing evidence', () {
        expect(() => result(payload, evidence: []), throwsArgumentError);
        final json = wire(result(payload).toJson())..['evidence'] = <Object?>[];
        expect(() => decode(json), throwsDecodeAt(r'$.payload'));
      });
    });
  }

  test('checks the evidence of a discriminator', () {
    final payload = DiseasePayload(
      crop: Crop.tomato,
      candidates: sampleCandidates(),
      gate: DiseaseGate.uncertain,
      discriminator: claimNamed('c1', evidenceId: 'ev-2'),
    );
    expect(() => result(payload), throwsArgumentError);
    result(payload, evidence: [sampleEvidence(id: 'ev-2')]);
  });

  test('reports a bad payload field by its path', () {
    final json = wire(result(sampleGuidancePayload()).toJson());
    child(json, 'payload')['crop'] = 'rice';
    expect(() => decode(json), throwsDecodeAt(r'$.payload.crop'));
  });

  test('decodes a payload bound to an input port', () {
    final json = wire(PayloadInput(sampleDiseasePayload()).toJson());
    final decoded = TaskInput.fromJson(json, diseasePayloadDecoders);
    expect(wire(decoded.toJson()), json);
  });
}
