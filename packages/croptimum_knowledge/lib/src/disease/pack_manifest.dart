import 'package:croptimum_contracts/croptimum_contracts.dart';

/// One file a manifest describes.
typedef PackFile = ({String path, int bytes, String sha256});

/// What the reader needs from a disease pack's `manifest.json`.
final class PackManifest {
  PackManifest._(this.files);

  /// The pack this reader accepts.
  static const String packId = 'croptimum.disease';

  /// The schema this reader accepts.
  static const int schemaVersion = 1;

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  /// The files the manifest describes.
  final List<PackFile> files;

  /// Decodes a manifest; throws [DecodeException] if it is not for a disease
  /// pack this reader can use.
  static PackManifest fromJson(Object? json) {
    final r = JsonReader(json, r'$');
    if (r.requireString('packId') != packId) {
      r.fail('packId', 'not a disease pack');
    }
    if (r.requireInt('schemaVersion') != schemaVersion) {
      r.fail('schemaVersion', 'unsupported schema version');
    }
    final files = r.requireList('files', _file, minItems: 1);

    // Written by the build tool for people and later milestones; not used here.
    for (final key in const [
      'packVersion',
      'kbVersion',
      'createdAt',
      'reviewStatus',
      'rightsStatus',
    ]) {
      r.optionalString(key);
    }
    for (final key in const ['coverage', 'inputs']) {
      final value = r.optionalValue(key);
      if (value != null && value is! Map<String, Object?>) {
        r.fail(key, 'expected an object');
      }
    }
    r.done();
    return PackManifest._(files);
  }

  static PackFile _file(Object? json, String path) {
    final r = JsonReader(json, path);
    final file = (
      path: r.requireString('path'),
      bytes: r.requireInt('bytes', min: 1),
      sha256: r.requireString('sha256', pattern: _sha256Pattern),
    );
    r.done();
    return file;
  }
}
