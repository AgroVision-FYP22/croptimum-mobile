import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/src/disease/pack_manifest.dart';
import 'package:test/test.dart';

Map<String, Object?> _file() => {
  'path': 'disease_pack.sqlite',
  'bytes': 10,
  'sha256': 'a' * 64,
};

Map<String, Object?> _manifest() => {
  'packId': 'croptimum.disease',
  'schemaVersion': 1,
  'packVersion': '0.1.0',
  'kbVersion': '2026-08-25-a',
  'reviewStatus': 'unreviewed',
  'files': [_file()],
};

Matcher _rejectsAt(String path) =>
    throwsA(isA<DecodeException>().having((e) => e.path, 'path', path));

void main() {
  test('reads a manifest', () {
    final manifest = PackManifest.fromJson(_manifest());

    expect(manifest.files.single, (
      path: 'disease_pack.sqlite',
      bytes: 10,
      sha256: 'a' * 64,
    ));
    expect(manifest.packVersion, '0.1.0');
    expect(manifest.kbVersion, '2026-08-25-a');
    expect(manifest.reviewStatus, ReviewStatus.unreviewed);
  });

  test('accepts the extra fields the build tool writes', () {
    final json = {
      ..._manifest(),
      'createdAt': '2026-12-14T00:00:00.000Z',
      'rightsStatus': 'unconfirmed',
      'coverage': {'subjects': 37},
      'inputs': {'commit': 'abc'},
    };

    expect(PackManifest.fromJson(json).files, hasLength(1));
  });

  test('rejects something that is not an object', () {
    expect(() => PackManifest.fromJson(<Object?>[]), _rejectsAt(r'$'));
  });

  for (final field in [
    'packId',
    'schemaVersion',
    'packVersion',
    'kbVersion',
    'reviewStatus',
    'files',
  ]) {
    test('rejects a manifest without $field', () {
      final json = _manifest()..remove(field);

      expect(() => PackManifest.fromJson(json), _rejectsAt('\$.$field'));
    });
  }

  final badValues = <String, Object?>{
    'packId': 'croptimum.other',
    'schemaVersion': 2,
    'files': <Object?>[],
    'packVersion': 1,
    'kbVersion': '',
    'reviewStatus': 'maybe',
    'coverage': 'all',
    'signature': 'unknown field',
  };
  for (final MapEntry(key: field, :value) in badValues.entries) {
    test('rejects a bad value for $field', () {
      final json = _manifest()..[field] = value;

      expect(() => PackManifest.fromJson(json), _rejectsAt('\$.$field'));
    });
  }

  final badFileValues = <String, Object?>{
    'path': '',
    'bytes': 0,
    'sha256': 'A' * 64,
    'extra': true,
  };
  for (final MapEntry(key: field, :value) in badFileValues.entries) {
    test('rejects a bad value for a file\'s $field', () {
      final json = _manifest()..['files'] = [_file()..[field] = value];

      expect(
        () => PackManifest.fromJson(json),
        _rejectsAt('\$.files[0].$field'),
      );
    });
  }
}
