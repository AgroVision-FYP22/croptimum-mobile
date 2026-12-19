import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('artifact_ref');
    expect(wire(sampleArtifact().toJson()), json);
    expect(wire(ArtifactRef.fromJson(json).toJson()), json);
  });

  test('decoder rejects a bad hash, type or size', () {
    final cases = <String, Object>{
      'sha256': 'A' * 64,
      'mime': 'image/gif',
      'bytes': 0,
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      final json = fixture('artifact_ref')..[key] = value;
      expect(
        () => ArtifactRef.fromJson(json),
        throwsDecodeAt('\$.$key'),
        reason: key,
      );
    }
  });

  test('constructor rejects a bad hash, type or size', () {
    expect(
      () => ArtifactRef(id: 'p', sha256: 'a' * 63, mime: 'image/png', bytes: 1),
      throwsArgumentError,
    );
    expect(
      () => ArtifactRef(id: 'p', sha256: 'a' * 64, mime: 'image/gif', bytes: 1),
      throwsArgumentError,
    );
    expect(
      () => ArtifactRef(id: 'p', sha256: 'a' * 64, mime: 'image/png', bytes: 0),
      throwsArgumentError,
    );
  });
}
