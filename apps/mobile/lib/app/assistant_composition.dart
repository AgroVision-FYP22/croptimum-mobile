import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../features/pest/android_pest_services.dart';
import 'android_local_model.dart';
import 'android_slm_backend.dart';
import 'assistant_turn.dart';
import 'placement_observations.dart';
import 'turn_composition.dart';
import 'turn_inputs/geolocator_phone_location.dart';
import 'turn_inputs/turn_date_reader.dart';
import 'turn_inputs/turn_input_builder.dart';
import 'turn_inputs/turn_location.dart';
import 'turn_timing.dart';

/// The agents the app registers. This is the one place an agent is added to
/// the running app; see `docs/guides/adding-an-agent.md`.
///
/// Pest analysis is registered only when the device has its model and
/// knowledge pack ([pestAvailable]). Without them the agent is simply not
/// there, so a photo question is not left waiting for it.
List<AgentRegistration> appRegistrations({
  required AndroidPestServices pestServices,
  required bool pestAvailable,
  HttpGet? httpGet,
}) {
  final get = httpGet ?? DartIoHttpClient().get;
  return defaultRegistrations(
    weather: WeatherForecastWorker(
      forecastSource: OpenMeteoForecastSource(
        get: !traceTurnTiming
            ? get
            : (uri, {required timeout}) async {
                final timer = Stopwatch()..start();
                try {
                  return await get(uri, timeout: timeout);
                } finally {
                  logTurnTiming('weatherHttp', {
                    'call': uri.path.endsWith('/meta.json')
                        ? 'runMetadata'
                        : 'dailyForecast',
                    'elapsedUs': timer.elapsedMicroseconds,
                  });
                }
              },
      ),
    ),
    pest: pestAvailable ? PestAgent(pestServices, pestServices) : null,
  );
}

/// Builds the assistant for the running app: the durable store in the app's
/// documents folder, the phone's location and the device's resource monitor.
///
/// The Android model is loaded lazily by the shared host after installation.
Future<AssistantTurnService> createAssistantService({
  ResourceMonitor? monitor,
  AndroidPestServices pestServices = const AndroidPestServices(),
  DateTime Function()? clock,
}) async {
  final directory = await getApplicationDocumentsDirectory();
  final registrations = appRegistrations(
    pestServices: pestServices,
    pestAvailable: await pestServices.available(),
  );
  final store = await openWorkflowStore(
    path: '${directory.path}${Platform.pathSeparator}croptimum_workflow.db',
    registrations: registrations,
    clock: clock,
  );
  await abandonUnfinishedTurns(store);
  const backend = AndroidSlmBackend();
  String? modelPath;
  if (Platform.isAndroid) {
    try {
      modelPath = await backend.modelPath();
    } on MissingPluginException {
      // A build without the native runtime can still use keyword planning.
    }
  }
  return AssistantTurnService(
    registrations: registrations,
    store: store,
    inputBuilder: TurnInputBuilder(
      dates: TurnDateReader(clock: clock),
      locations: TurnLocationResolver(
        phone: const GeolocatorPhoneLocation(),
        clock: clock,
      ),
    ),
    inference: modelPath == null
        ? null
        : LocalSlmHost(
            backend,
            onBackendError: kDebugMode
                ? (error, _) => debugPrint('Local Planner runtime: $error')
                : null,
          ),
    localModel: modelPath == null ? null : AndroidLocalModel(modelPath),
    observations: monitor == null
        ? const FixedPlacementObservations()
        : ResourceMonitorObservations(monitor),
    planningTimeout: const Duration(
      seconds: int.fromEnvironment(
        'CROPTIMUM_PLANNER_TIMEOUT_SECONDS',
        defaultValue: 60,
      ),
    ),
    clock: clock,
  );
}
