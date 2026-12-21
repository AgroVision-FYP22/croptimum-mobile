import 'package:croptimum_contracts/croptimum_contracts.dart';

/// One file a manifest describes.
typedef PackFile = ({String path, int bytes, String sha256});

/// What the reader needs from a disease pack's `manifest.json`.
final class PackManifest {
  PackManifest._({
    required this.files,
    required this.packVersion,
    required this.kbVersion,
    required this.reviewStatus,
  });

  /// The pack this reader accepts.
  static const String packId = 'croptimum.disease';

  /// The schema this reader accepts.
  static const int schemaVersion = 1;

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  /// The files the manifest describes.
  final List<PackFile> files;

  /// Version of the pack build.
  final String packVersion;

  /// Version of the knowledge the pack was built from.
  final String kbVersion;

  /// Whether the text has been checked.
  final ReviewStatus reviewStatus;

  /// Decodes a manifest; throws [DecodeException] if it is not for a disease
  /// pack this reader can use.
  static PackManifest fromJson(Object? json) => fromJsonFor(
    json,
    packId: packId,
    schemaVersion: schemaVersion,
    kind: 'disease',
  );

  /// Decodes the manifest of any pack this repository builds; throws
  /// [DecodeException] unless it names [packId] and [schemaVersion]. [kind]
  /// names the pack in the error.
  static PackManifest fromJsonFor(
    Object? json, {
    required String packId,
    required int schemaVersion,
    required String kind,
  }) {
    final r = JsonReader(json, r'$');
    if (r.requireString('packId') != packId) {
      r.fail('packId', 'not a $kind pack');
    }
    if (r.requireInt('schemaVersion') != schemaVersion) {
      r.fail('schemaVersion', 'unsupported schema version');
    }
    final manifest = PackManifest._(
      files: r.requireList('files', _file, minItems: 1),
      packVersion: r.requireString('packVersion'),
      kbVersion: r.requireString('kbVersion'),
      reviewStatus: r.requireEnum('reviewStatus', ReviewStatus.fromWire),
    );

    // Written by the build tool for people and later milestones; not used here.
    for (final key in const ['createdAt', 'rightsStatus']) {
      r.optionalString(key);
    }
    for (final key in const ['coverage', 'inputs']) {
      final value = r.optionalValue(key);
      if (value != null && value is! Map<String, Object?>) {
        r.fail(key, 'expected an object');
      }
    }
    r.done();
    return manifest;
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
