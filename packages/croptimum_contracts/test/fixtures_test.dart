import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

/// Decodes a document and encodes it again.
typedef RoundTrip = Object? Function(Object? json);

RoundTrip roundTrip<T>(
  T Function(JsonReader) read,
  Object? Function(T) toJson,
) =>
    (json) => toJson(JsonReader.read(json, read));

void main() {
  final payloads = PayloadRegistry(PayloadRegistry.builtIn);
  final requests = TaskRequestCodec(payloads);
  final results = TaskResultCodec(payloads);

  // One entry for each folder under contract-fixtures/v1.
  final codecs = <String, RoundTrip>{
    'correlation': roundTrip(CorrelationCodec.read, CorrelationCodec.toJson),
    'evidence_reference': roundTrip(
      EvidenceReferenceCodec.read,
      EvidenceReferenceCodec.toJson,
    ),
    'gap': roundTrip(GapCodec.read, GapCodec.toJson),
    'task_error': roundTrip(TaskErrorCodec.read, TaskErrorCodec.toJson),
    'task_request': roundTrip(requests.read, requests.toJson),
    'task_result': roundTrip(results.read, results.toJson),
  };

  final root = Directory('../../contract-fixtures/v1');
  final folders = root.listSync().whereType<Directory>().toList();
  String nameOf(FileSystemEntity entity) =>
      entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);

  test('every fixture folder has a codec and every codec a folder', () {
    expect(folders.map(nameOf).toSet(), codecs.keys.toSet());
  });

  for (final folder in folders) {
    test('${nameOf(folder)} fixtures', () {
      final files = folder.listSync().whereType<File>().toList();
      final rewrite = codecs[nameOf(folder)]!;
      var valid = 0;

      for (final file in files) {
        // The final newline is not part of the document.
        final text = file.readAsStringSync().trimRight();
        final json = decodeCanonicalJson(text);
        if (nameOf(file).startsWith('invalid_')) {
          expect(() => rewrite(json), throwsFormatException, reason: file.path);
        } else {
          expect(canonicalJson(rewrite(json)), text, reason: file.path);
          valid++;
        }
      }

      expect(valid, greaterThan(0), reason: 'needs a valid example');
      expect(files.length, greaterThan(valid), reason: 'needs an invalid one');
    });
  }
}
