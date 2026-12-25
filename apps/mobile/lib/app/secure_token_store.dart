import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the refresh token encrypted by the Android Keystore. Its preference
/// files are left out of backups by `res/xml/backup_rules.xml`.
class SecureTokenStore implements TokenStore {
  const SecureTokenStore([this._storage = const FlutterSecureStorage()]);

  static const _key = 'croptimum_refresh_token';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String refreshToken) =>
      _storage.write(key: _key, value: refreshToken);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
