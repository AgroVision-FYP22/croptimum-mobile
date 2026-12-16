import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  final folder = Directory('../../contract-fixtures/v1/evidence_reference');
  final files = folder.listSync().whereType<File>().toList();

  String textOf(File file) => file.readAsStringSync().trimRight();

  EvidenceReference decode(Object? json) =>
      JsonReader.read(json, EvidenceReferenceCodec.read);

  Map<String, Object?> valid() =>
      decodeCanonicalJson(textOf(File('${folder.path}/forecast.json')))!
          as Map<String, Object?>;

  test('fixtures round-trip byte for byte, and invalid ones are rejected', () {
    expect(files, isNotEmpty);
    for (final file in files) {
      final text = textOf(file);
      final json = decodeCanonicalJson(text);
      if (file.uri.pathSegments.last.startsWith('invalid_')) {
        expect(() => decode(json), throwsFormatException, reason: file.path);
      } else {
        final again = EvidenceReferenceCodec.toJson(decode(json));
        expect(canonicalJson(again), text, reason: file.path);
      }
    }
  });

  test('equal content gives equal objects', () {
    expect(decode(valid()), decode(valid()));
    expect(decode(valid()).hashCode, decode(valid()).hashCode);
    expect(decode(valid()), isNot(decode({...valid(), 'unit': 'cm'})));
  });

  test('rejects values that cannot describe a source', () {
    final bad = <String, Object?>{
      'id': '',
      'version': 0,
      'kind': 'rumour',
      'extract': 'x' * (EvidenceReference.maxExtractLength + 1),
      'validUntil': '2026-12-16T00:00:00.000Z',
      'retrievedAt': 'yesterday',
    };
    for (final MapEntry(:key, :value) in bad.entries) {
      expect(
        () => decode({...valid(), key: value}),
        throwsA(isA<JsonReadException>()),
        reason: key,
      );
    }
  });
}
