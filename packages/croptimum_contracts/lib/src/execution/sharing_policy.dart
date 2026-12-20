import '../json/json_reader.dart';

/// What the user lets leave the phone. Each default keeps the data on the phone.
final class SharingPolicy {
  /// Creates a policy; nothing is shared unless allowed.
  const SharingPolicy({
    this.allowPhotoUpload = false,
    this.allowLocation = false,
    this.allowHistory = false,
  });

  /// Decodes a policy found at [path].
  static SharingPolicy fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = SharingPolicy(
      allowPhotoUpload: r.requireBool('allowPhotoUpload'),
      allowLocation: r.requireBool('allowLocation'),
      allowHistory: r.requireBool('allowHistory'),
    );
    r.done();
    return value;
  }

  /// Whether a photo may be uploaded.
  final bool allowPhotoUpload;

  /// Whether a field location may be sent.
  final bool allowLocation;

  /// Whether earlier analyses may be sent.
  final bool allowHistory;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'allowPhotoUpload': allowPhotoUpload,
    'allowLocation': allowLocation,
    'allowHistory': allowHistory,
  };
}
