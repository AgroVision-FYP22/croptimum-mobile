import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// Reference to a private binary asset; the bytes never travel in JSON.
final class ArtifactRef {
  /// Creates a reference to a supported image.
  ArtifactRef({
    required this.id,
    required this.sha256,
    required this.mime,
    required this.bytes,
  }) {
    checkString(id, 'id');
    checkString(sha256, 'sha256', pattern: sha256Pattern);
    if (!mimeTypes.contains(mime)) {
      throw ArgumentError('mime is not a supported type');
    }
    checkAtLeast(bytes, 1, 'bytes');
  }

  /// Decodes a reference found at [path].
  static ArtifactRef fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final id = r.requireString('id');
    final sha256 = r.requireString('sha256', pattern: sha256Pattern);
    final mime = r.requireString('mime');
    if (!mimeTypes.contains(mime)) r.fail('mime', 'unsupported type');
    final bytes = r.requireInt('bytes', min: 1);
    r.done();
    return ArtifactRef(id: id, sha256: sha256, mime: mime, bytes: bytes);
  }

  /// Accepted media types.
  static const Set<String> mimeTypes = {
    'image/jpeg',
    'image/png',
    'image/webp',
  };

  /// Resolves to the bytes, privately at each site.
  final String id;

  /// Lowercase hexadecimal digest of the bytes.
  final String sha256;

  /// Media type, one of [mimeTypes].
  final String mime;

  /// Size in bytes.
  final int bytes;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'id': id,
    'sha256': sha256,
    'mime': mime,
    'bytes': bytes,
  };
}
