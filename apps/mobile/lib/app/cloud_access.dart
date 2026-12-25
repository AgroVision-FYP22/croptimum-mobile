import 'dart:async';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'cloud_finalizer.dart';
import 'cloud_tasks.dart';
import 'execution_settings_store.dart';

/// What the app needs to use the cloud. There is one, and only when the build
/// names a backend.
class CloudAccess {
  CloudAccess({
    required this.session,
    required this.settings,
    required this.transport,
    required this.baseAddress,
    this.attemptLimit = cloudAttemptLimit,
    this.answerLimit = cloudAnswerLimit,
  }) {
    // The next farmer to sign in on this phone starts with everything off.
    session.changes.listen((state) {
      if (state == AccountState.signedOut) {
        unawaited(
          settings.write(UserExecutionSettings()).catchError((Object _) {}),
        );
      }
    });
  }

  final AccountSession session;
  final ExecutionSettingsStore settings;
  final HttpSend transport;
  final Uri baseAddress;
  final Duration attemptLimit;
  final Duration answerLimit;

  /// The settings a new turn follows. They are the defaults, which keep it on
  /// the phone, unless the farmer is signed in, has consented and has switched
  /// the cloud on.
  Future<UserExecutionSettings> settingsForTurn() async {
    if (session.state != AccountState.signedIn) return UserExecutionSettings();
    final chosen = await settings.read();
    return chosen.preference == ModePreference.hybrid
        ? chosen
        : UserExecutionSettings();
  }

  CloudTaskRunner taskRunner({
    required Iterable<ValueCodec> codecs,
    PhotoLoader? photos,
  }) => CloudTaskRunner(
    transport: transport,
    baseAddress: baseAddress,
    tokens: session,
    codecs: codecs,
    implementationVersion: cloudImplementationVersion,
    photos: photos,
    onConsentRequired: session.reportConsentNeeded,
  );

  CloudPlanClient planClient() => CloudPlanClient(
    transport: transport,
    baseAddress: baseAddress,
    tokens: session,
    onConsentRequired: session.reportConsentNeeded,
  );

  CloudFinalizationClient finalizationClient({
    required Iterable<ValueCodec> codecs,
  }) => CloudFinalizationClient(
    transport: transport,
    baseAddress: baseAddress,
    tokens: session,
    codecs: codecs,
    onConsentRequired: session.reportConsentNeeded,
  );
}
