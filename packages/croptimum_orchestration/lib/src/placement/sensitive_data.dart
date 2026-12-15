import 'package:croptimum_contracts/croptimum_contracts.dart';

/// A kind of user data that leaving the phone needs the user's permission for.
enum SensitiveData {
  /// A photo.
  photo('photo'),

  /// The field location.
  location('location'),

  /// Earlier analyses.
  history('history');

  const SensitiveData(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static SensitiveData fromWire(String wire, String path) {
    for (final value in values) {
      if (value.wireName == wire) return value;
    }
    throw DecodeException(path, 'unknown value');
  }

  /// Whether [policy] lets this kind of data leave the phone.
  bool allowedBy(SharingPolicy policy) => switch (this) {
    SensitiveData.photo => policy.allowPhotoUpload,
    SensitiveData.location => policy.allowLocation,
    SensitiveData.history => policy.allowHistory,
  };
}
