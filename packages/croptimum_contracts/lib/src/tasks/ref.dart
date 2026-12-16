import '../common/ids.dart';

/// Points to one stored version of an input or a result.
final class Ref {
  /// Throws [FormatException] for an empty key or a version below 1.
  Ref({required this.key, required this.version, required this.sha256}) {
    if (key.isEmpty) throw const FormatException('key must not be empty');
    if (version < 1) throw const FormatException('version must be at least 1');
  }

  final String key;
  final int version;
  final Sha256 sha256;

  @override
  bool operator ==(Object other) =>
      other is Ref &&
      other.key == key &&
      other.version == version &&
      other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(key, version, sha256);

  @override
  String toString() => 'Ref($key@$version)';
}
