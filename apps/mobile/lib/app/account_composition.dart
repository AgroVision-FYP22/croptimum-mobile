import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:path_provider/path_provider.dart';

import 'cloud_access.dart';
import 'execution_settings_store.dart';
import 'secure_token_store.dart';

/// The sign-in for the backend at [address], or null when [address] is empty
/// or not safe to send a password to. Creating it reads and sends nothing.
AccountSession? createAccountSession(
  String address, {
  TokenStore store = const SecureTokenStore(),
  HttpSend? transport,
}) {
  final base = parseBackendAddress(address);
  if (base == null) return null;
  return AccountSession(
    auth: AuthClient(
      transport: transport ?? DartIoHttpTransport().send,
      baseAddress: base,
    ),
    store: store,
  );
}

/// The cloud at [address], with one transport for sign-in and tasks, or null
/// when [createAccountSession] would be. Creating it reads and sends nothing.
CloudAccess? createCloudAccess(
  String address, {
  TokenStore store = const SecureTokenStore(),
  ExecutionSettingsStore settings = const FileExecutionSettingsStore(
    _documents,
  ),
  HttpSend? transport,
}) {
  final base = parseBackendAddress(address);
  if (base == null) return null;
  final send = transport ?? DartIoHttpTransport().send;
  return CloudAccess(
    session: createAccountSession(address, store: store, transport: send)!,
    settings: settings,
    transport: send,
    baseAddress: base,
  );
}

Future<String> _documents() async =>
    (await getApplicationDocumentsDirectory()).path;
