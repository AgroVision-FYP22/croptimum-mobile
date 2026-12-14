import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../../support/disease_samples.dart';
import '../../support/fixtures.dart';
import '../../support/matchers.dart';

DiseasePayload payload({
  List<Candidate>? candidates,
  DiseaseGate gate = DiseaseGate.accepted,
  List<String> symptomIds = const [],
  List<Claim> findings = const [],
  NeedsInput? needsInput,
  bool pestSuspected = false,
  Claim? discriminator,
}) => DiseasePayload(
  crop: Crop.tomato,
  candidates: candidates ?? sampleCandidates(),
  gate: gate,
  symptomIds: symptomIds,
  findings: findings,
  needsInput: needsInput,
  pestSuspected: pestSuspected,
  discriminator: discriminator,
);

Map<String, Object?> golden() => fixture('disease_payload');

Map<String, Object?> outOfScope() =>
    wire(payload(gate: DiseaseGate.outOfScope, candidates: []).toJson());

List<Object?> claimsJson() => [claimNamed('c1').toJson()];

void rejects(Map<String, Object?> json, String path) =>
    expect(() => DiseasePayload.fromJson(json), throwsDecodeAt(path));

void main() {
  test('matches its golden fixture and round trips', () {
    final json = golden();
    expect(wire(sampleDiseasePayload().toJson()), json);
    expect(wire(DiseasePayload.fromJson(json).toJson()), json);
  });

  test('round trips a request for another photo', () {
    final json = wire(
      payload(
        gate: DiseaseGate.outOfScope,
        candidates: [],
        needsInput: NeedsInput.photo,
      ).toJson(),
    );
    expect(json['needsInput'], 'photo');
    expect(wire(DiseasePayload.fromJson(json).toJson()), json);
  });

  test('omits absent optionals and a false pestSuspected', () {
    final json = payload().toJson();
    expect(json.keys, ['crop', 'candidates', 'gate', 'symptomIds', 'findings']);
  });

  test('accepts an explicit false pestSuspected and drops it', () {
    final json = golden()..['pestSuspected'] = false;
    final decoded = DiseasePayload.fromJson(json);
    expect(decoded.pestSuspected, isFalse);
    expect(decoded.toJson().keys, isNot(contains('pestSuspected')));
  });

  test('claims are the findings and the discriminator', () {
    expect(sampleDiseasePayload().claims.map((c) => c.id), ['c1', 'c2']);
    expect(payload(findings: [claimNamed('c1')]).claims.map((c) => c.id), [
      'c1',
    ]);
    expect(payload().claims, isEmpty);
  });

  test('keeps its lists unchangeable', () {
    final candidates = sampleCandidates();
    final built = payload(candidates: candidates);
    candidates.clear();
    expect(built.candidates, hasLength(2));
    expect(() => built.candidates.clear(), throwsUnsupportedError);
    expect(() => built.symptomIds.add('s'), throwsUnsupportedError);
    expect(() => built.findings.add(claimNamed('c1')), throwsUnsupportedError);
    expect(() => built.claims.clear(), throwsUnsupportedError);
  });

  test('rejects a fourth candidate', () {
    final four = List.filled(4, sampleCandidate());
    expect(() => payload(candidates: four), throwsArgumentError);
    rejects(
      golden()..['candidates'] = [for (final item in four) item.toJson()],
      r'$.candidates',
    );
  });

  test('accepts tied scores and rejects rising ones', () {
    payload(candidates: [sampleCandidate(), sampleCandidate()]);
    final rising = sampleCandidates().reversed.toList();
    expect(() => payload(candidates: rising), throwsArgumentError);
    rejects(
      golden()..['candidates'] = [for (final item in rising) item.toJson()],
      r'$.candidates[1].score',
    );
  });

  test('rejects more than six findings', () {
    final seven = [for (var i = 0; i < 7; i++) claimNamed('c$i')];
    expect(() => payload(findings: seven), throwsArgumentError);
    rejects(
      golden()..['findings'] = [for (final item in seven) item.toJson()],
      r'$.findings',
    );
  });

  test('rejects an empty symptom id and more than 32', () {
    expect(() => payload(symptomIds: ['']), throwsArgumentError);
    expect(
      () => payload(symptomIds: List.filled(33, 's')),
      throwsArgumentError,
    );
    rejects(golden()..['symptomIds'] = [''], r'$.symptomIds[0]');
  });

  group('out of scope', () {
    test('may keep the candidates that were too weak', () {
      payload(gate: DiseaseGate.outOfScope);
    });

    test('rejects findings', () {
      expect(
        () =>
            payload(gate: DiseaseGate.outOfScope, findings: [claimNamed('c1')]),
        throwsArgumentError,
      );
      rejects(outOfScope()..['findings'] = claimsJson(), r'$.findings');
    });

    test('rejects a discriminator', () {
      expect(
        () => payload(
          gate: DiseaseGate.outOfScope,
          discriminator: claimNamed('c2'),
        ),
        throwsArgumentError,
      );
      rejects(
        outOfScope()..['discriminator'] = claimNamed('c2').toJson(),
        r'$.discriminator',
      );
    });
  });

  group('needsInput', () {
    test('rejects a gate other than out of scope', () {
      for (final gate in [DiseaseGate.accepted, DiseaseGate.uncertain]) {
        expect(
          () =>
              payload(gate: gate, candidates: [], needsInput: NeedsInput.crop),
          throwsArgumentError,
        );
        rejects(
          outOfScope()
            ..['gate'] = gate.wireName
            ..['needsInput'] = 'crop',
          r'$.needsInput',
        );
      }
    });

    test('rejects candidates', () {
      expect(
        () =>
            payload(gate: DiseaseGate.outOfScope, needsInput: NeedsInput.photo),
        throwsArgumentError,
      );
      rejects(
        outOfScope()
          ..['needsInput'] = 'photo'
          ..['candidates'] = [sampleCandidate().toJson()],
        r'$.candidates',
      );
    });

    test('rejects an unknown value', () {
      rejects(outOfScope()..['needsInput'] = 'topic', r'$.needsInput');
    });
  });

  test('needs a candidate when accepted or uncertain', () {
    for (final gate in [DiseaseGate.accepted, DiseaseGate.uncertain]) {
      expect(() => payload(gate: gate, candidates: []), throwsArgumentError);
      rejects(outOfScope()..['gate'] = gate.wireName, r'$.candidates');
    }
  });

  group('discriminator', () {
    test('rejects an accepted gate', () {
      expect(
        () => payload(discriminator: claimNamed('c2')),
        throwsArgumentError,
      );
      rejects(golden()..['gate'] = 'accepted', r'$.discriminator');
    });

    test('rejects a single candidate', () {
      expect(
        () => payload(
          gate: DiseaseGate.uncertain,
          candidates: [sampleCandidate()],
          discriminator: claimNamed('c2'),
        ),
        throwsArgumentError,
      );
      rejects(
        golden()..['candidates'] = [sampleCandidate().toJson()],
        r'$.discriminator',
      );
    });
  });

  test('rejects values of the wrong type', () {
    final wrong = <String, (Object, String)>{
      'crop': (5, r'$.crop'),
      'candidates': (<String, Object?>{}, r'$.candidates'),
      'gate': (true, r'$.gate'),
      'symptomIds': ('spots', r'$.symptomIds'),
      'findings': (<String, Object?>{}, r'$.findings'),
      'needsInput': (5, r'$.needsInput'),
      'pestSuspected': (1, r'$.pestSuspected'),
      'discriminator': (<Object?>[], r'$.discriminator'),
    };
    for (final MapEntry(:key, value: (value, path)) in wrong.entries) {
      rejects(golden()..[key] = value, path);
    }
    rejects(golden()..['candidates'] = [5], r'$.candidates[0]');
    rejects(golden()..['symptomIds'] = [5], r'$.symptomIds[0]');
    rejects(golden()..['findings'] = ['c1'], r'$.findings[0]');
    expect(() => DiseasePayload.fromJson(<Object?>[]), throwsDecodeAt(r'$'));
  });

  test('rejects an unknown gate', () {
    for (final gate in ['maybe', 'outOfScope', 'ACCEPTED']) {
      rejects(golden()..['gate'] = gate, r'$.gate');
    }
  });

  test('rejects missing fields, null and unknown fields', () {
    for (final key in [
      'crop',
      'candidates',
      'gate',
      'symptomIds',
      'findings',
    ]) {
      rejects(golden()..remove(key), '\$.$key');
    }
    for (final key in ['needsInput', 'pestSuspected', 'discriminator']) {
      rejects(golden()..[key] = null, '\$.$key');
    }
    rejects(golden()..['pestSuspected'] = 'yes', r'$.pestSuspected');
    rejects(golden()..['dose'] = '2 g/L', r'$.dose');
  });
}
