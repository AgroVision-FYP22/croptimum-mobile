import 'dart:io';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../features/pest/android_pest_services.dart';
import 'android_local_model.dart';
import 'android_photos.dart';
import 'android_residency_backend.dart';
import 'android_slm_backend.dart';
import 'assistant_turn.dart';
import 'disease_files.dart';
import 'local_models.dart';
import 'placement_observations.dart';
import 'role_adapters.dart';
import 'soil_packs.dart';
import 'trained_prompts.dart';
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
/// there, so a photo question is not left waiting for it. The soil agent
/// likewise needs both offline soil packs ([soilPacks]), and the disease agent
/// its guidance ([disease]).
List<AgentRegistration> appRegistrations({
  required AndroidPestServices pestServices,
  required bool pestAvailable,
  SoilPacks? soilPacks,
  DiseaseServices? disease,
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
                    'call': 'dailyForecast',
                    'elapsedUs': timer.elapsedMicroseconds,
                  });
                }
              },
      ),
    ),
    pest: pestAvailable ? PestAgent(pestServices, pestServices) : null,
    soilKnowledge: soilPacks?.knowledge,
    soilMap: soilPacks?.map,
    disease: disease,
  );
}

/// Debug-only role KV policy selected with
/// `--dart-define=CROPTIMUM_KV_MODE=<mode>`. Anything else, an unknown name and
/// every non-debug build keep the unchanged single-sequence production path.
const _kvModeSetting = String.fromEnvironment('CROPTIMUM_KV_MODE');

KvPolicyMode? resolveDebugKvMode(String name, {required bool debug}) {
  if (!debug) return null;
  for (final mode in KvPolicyMode.values) {
    if (mode.name == name) return mode;
  }
  return null;
}

/// Selects the prompt of the older adapter that names operations, with
/// `--dart-define=CROPTIMUM_TRAINED_PLANNER=true`. That adapter is not
/// downloaded, so its hash must be given too. Like the next one, the prompt is
/// used only when its adapter is ready: without it, it performs badly.
const _trainedPlanner = bool.fromEnvironment('CROPTIMUM_TRAINED_PLANNER');

/// Selects the prompt of the adapter that writes whole plans. This is the
/// default; `--dart-define=CROPTIMUM_WHOLE_PLAN_PLANNER=false` turns it off.
const _wholePlanPlanner = bool.fromEnvironment(
  'CROPTIMUM_WHOLE_PLAN_PLANNER',
  defaultValue: !_trainedPlanner,
);

/// Selects the long instructions, for an adapter trained with them. The pinned
/// planner v1 was not, so this needs `CROPTIMUM_PLANNER_ADAPTER_SHA256` too.
const _longPlannerPrompt = bool.fromEnvironment(
  'CROPTIMUM_LONG_PLANNER_PROMPT',
);

/// Which instructions the Planner's adapter gets. Throws [StateError] for the
/// long ones with the downloaded adapter, which would run but plan badly.
WholePlanPromptStyle resolvePlannerPromptStyle({
  required bool long,
  required bool downloadsAdapter,
}) {
  if (!long) return WholePlanPromptStyle.short;
  if (downloadsAdapter) {
    throw StateError('The long Planner prompt needs its own adapter.');
  }
  return WholePlanPromptStyle.long;
}

/// Whether the Planner uses the pinned download, not a file supplied by hand.
const _downloadsPlannerAdapter =
    _wholePlanPlanner && customPlannerAdapter == '';

/// Prints what an agent could not handle. An entry holds no user content.
final class _DebugDiagnostics implements DiagnosticSink {
  const _DebugDiagnostics();

  @override
  void report(DiagnosticEntry entry) =>
      debugPrint('${entry.component}: ${entry.event} (${entry.errorType})');
}

final class _DebugKvEventSink implements KvEventSink {
  @override
  void add(KvEvent event) => debugPrint('KvEvent ${event.toJsonLine()}');
}

/// Builds the assistant for the running app: the durable store in the app's
/// documents folder, the phone's location and the device's resource monitor.
///
/// The Android model is loaded lazily by the shared host after installation.
Future<AssistantTurnService> createAssistantService({
  ResourceMonitor? monitor,
  AndroidPestServices pestServices = const AndroidPestServices(),
  AndroidPhotos? photos,
  DateTime Function()? clock,
}) async {
  if (_trainedPlanner && _wholePlanPlanner) {
    throw StateError('Choose one trained Planner, not both.');
  }
  final promptStyle = resolvePlannerPromptStyle(
    long: _longPlannerPrompt,
    downloadsAdapter: _downloadsPlannerAdapter,
  );
  final directory = await getApplicationDocumentsDirectory();
  final soil = await openSoilPacks(directory.path);
  if (soil.outcome == SoilPacksOutcome.unusable) {
    // Left out rather than read; the reason holds no user content.
    debugPrint('Soil packs not used: ${soil.reason}');
  }
  final disease = await openDiseaseFiles(
    directory.path,
    readPhoto: (photos ?? AndroidPhotos()).bytes,
    diagnostics: const _DebugDiagnostics(),
  );
  for (final problem in disease.problems) {
    debugPrint('Disease files not used: $problem');
  }
  final registrations = appRegistrations(
    pestServices: pestServices,
    pestAvailable: await pestServices.available(),
    soilPacks: soil.packs,
    disease: disease.services,
  );
  final declared = declaredOperationsFor(registrations);
  final store = await openWorkflowStore(
    path: '${directory.path}${Platform.pathSeparator}croptimum_workflow.db',
    registrations: registrations,
    clock: clock,
  );
  await abandonUnfinishedTurns(store);
  String? modelPath;
  if (Platform.isAndroid) {
    try {
      modelPath = await const AndroidSlmBackend().modelPath();
    } on MissingPluginException {
      // A build without the native runtime can still use keyword planning.
    }
  }
  final adapters = modelPath == null
      ? const <SlmRole, RoleAdapter>{}
      : await usableRoleAdapters(
          modelPath,
          trainedPlanner: _trainedPlanner || _wholePlanPlanner,
          plannerSha256: _downloadsPlannerAdapter
              ? plannerAdapter.sha256
              : customPlannerAdapter,
        );
  final hasPlannerAdapter = adapters.containsKey(SlmRole.planner);
  final backend = AndroidSlmBackend(adapters: adapters);
  return AssistantTurnService(
    registrations: registrations,
    store: store,
    inputBuilder: TurnInputBuilder(
      dates: TurnDateReader(clock: clock),
      locations: TurnLocationResolver(
        phone: const GeolocatorPhoneLocation(),
        clock: clock,
      ),
      soil: soil.packs?.knowledge,
    ),
    inference: modelPath == null ? null : _createHost(backend, monitor),
    localModel: modelPath == null
        ? null
        : AndroidLocalModel(
            modelPath,
            adapter: _downloadsPlannerAdapter ? plannerAdapter : null,
          ),
    observations: monitor == null
        ? const FixedPlacementObservations()
        : ResourceMonitorObservations(monitor),
    planningTimeout: const Duration(
      seconds: int.fromEnvironment(
        'CROPTIMUM_PLANNER_TIMEOUT_SECONDS',
        defaultValue: 60,
      ),
    ),
    // Each prompt works only with its adapter, so without one neither is used.
    trainedPrompt: hasPlannerAdapter && _trainedPlanner
        ? TrainedPlannerPrompt(trainedPlannerChoices(declared))
        : null,
    wholePlanPrompt: hasPlannerAdapter && _wholePlanPlanner
        ? WholePlanPrompt(declared, style: promptStyle)
        : null,
    finalizerPrompts: trainedFinalizerPrompts(adapters.keys.toSet()),
    clock: clock,
  );
}

/// The shared host. A debug-selected KV mode wires the single device resource
/// monitor into the controller; otherwise the original backend runs unchanged.
LocalSlmHost _createHost(AndroidSlmBackend backend, ResourceMonitor? monitor) {
  void Function(Object, StackTrace)? onError = kDebugMode
      ? (error, _) => debugPrint('Local Planner runtime: $error')
      : null;
  final mode = resolveDebugKvMode(_kvModeSetting, debug: kDebugMode);
  if (mode == null || monitor == null) {
    return LocalSlmHost(backend, onBackendError: onError);
  }
  final residency = AndroidResidencyBackend(
    inner: backend,
    persistCheckpoints: mode != KvPolicyMode.fullPrefill,
  );
  final controller = RoleKvController(
    mode: mode,
    backend: residency,
    monitor: monitor,
    sink: _DebugKvEventSink(),
  )..start();
  return LocalSlmHost(residency, onBackendError: onError, kv: controller);
}
