/// [address] parsed, when the bridge may send a token or password to it: https,
/// or http to this device or the Android emulator's host. Null otherwise.
Uri? parseBackendAddress(String address) {
  final uri = Uri.tryParse(address);
  return uri != null && _isSafe(uri) ? uri : null;
}

/// The address of the route [path] under [base].
///
/// Throws [ArgumentError] when [base] is not safe to send secrets to.
Uri backendEndpoint(Uri base, List<String> path) {
  // Without the address, which could carry a password.
  if (!_isSafe(base)) throw ArgumentError('The base address must be https.');
  return base.replace(
    pathSegments: [...base.pathSegments.where((p) => p.isNotEmpty), ...path],
  );
}

bool _isSafe(Uri uri) {
  const local = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
  final secure = uri.scheme == 'https' && uri.host.isNotEmpty;
  final onDevice = uri.scheme == 'http' && local.contains(uri.host);
  return (secure || onDevice) &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment;
}
