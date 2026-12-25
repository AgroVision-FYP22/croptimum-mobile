import 'dart:io';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'android_local_model.dart';
import 'android_photos.dart';
import 'android_residency_backend.dart';
import 'android_slm_backend.dart';
import 'assistant_turn.dart';
import 'cloud_access.dart';
import 'cost_placement.dart';
import 'disease_files.dart';
import 'link_history_store.dart';
import 'local_models.dart';
import 'placement_observations.dart';
import 'role_adapters.dart';
import 'trained_prompts.dart';
import 'turn_composition.dart';
import 'turn_inputs/crop_reader.dart';
import 'turn_inputs/geolocator_phone_location.dart';
import 'turn_inputs/turn_date_reader.dart';
import 'turn_inputs/turn_input_builder.dart';
import 'turn_inputs/turn_location.dart';
import 'turn_timing.dart';

/// The agents the app registers. This is the one place an agent is added to
/// the running app; see `docs/guides/adding-an-agent.md`.
///
/// The app uses the weather and disease agents. The pest and soil agents are
/// still in `croptimum_agents` but are not registered (since 24 December 2026).
/// The disease agent is registered only when its guidance is installed
/// ([disease]).
List<AgentRegistration> appRegistrations({
  DiseaseServices? disease,
  HttpGet? httpGet,
  DateTime Function()? clock,
}) {
  final get = httpGet ?? DartIoHttpClient().get;
  return defaultRegistrations(
    weather: WeatherForecastWorker(
      clock: clock,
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
    disease: disease,
  );
}

/// The operations the Planner chooses from: those of the agents the app uses,
/// installed or not, so that a missing disease pack does not change the prompt.
///
/// Planner v5 was trained with the disease operations and measured with the pest
/// and soil ones in this list as well. Its accuracy with this list is not known.
final appOperations = List<OperationSpec>.unmodifiable([
  ...weatherSpecs,
  ...diseaseSpecs,
]);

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

/// Says that the adapter named by `CROPTIMUM_PLANNER_ADAPTER_SHA256` was trained
/// with the long instructions. The pinned one was, and always gets them.
const _longPlannerPrompt = bool.fromEnvironment(
  'CROPTIMUM_LONG_PLANNER_PROMPT',
);

/// Which instructions the Planner's adapter gets: those it was trained with.
/// With the others it would run but plan badly.
WholePlanPromptStyle resolvePlannerPromptStyle({
  required bool long,
  required bool pinnedAdapter,
}) => long || pinnedAdapter
    ? WholePlanPromptStyle.long
    : WholePlanPromptStyle.short;

/// Turns the pinned Synthesizer and Judge adapters off, for comparisons, with
/// `--dart-define=CROPTIMUM_FINALIZER_ADAPTERS=false`.
const _finalizerAdapters = bool.fromEnvironment(
  'CROPTIMUM_FINALIZER_ADAPTERS',
  defaultValue: true,
);

/// Lets the model answer the farmer's question above the checked facts (ADR
/// 0020). The default; `--dart-define=CROPTIMUM_ANSWERING=false` rewords the
/// facts instead, with other adapters that must be copied by hand. The Judge
/// lets most wrong answers through, so the facts must stay below the answer.
const _answersQuestion = bool.fromEnvironment(
  'CROPTIMUM_ANSWERING',
  defaultValue: true,
);

/// The pinned adapters this build uses. A role is left out when its adapter is
/// off or supplied by hand.
const pinnedAdapters = <SlmRole, PinnedFile>{
  if (_wholePlanPlanner && customPlannerAdapter == '')
    SlmRole.planner: plannerAdapter,
  if (_finalizerAdapters && _answersQuestion)
    SlmRole.synthesizer: answeringSynthesizerAdapter
  else if (_finalizerAdapters && customSynthesizerAdapter == '')
    SlmRole.synthesizer: synthesizerAdapter,
  if (_finalizerAdapters && _answersQuestion)
    SlmRole.judge: answeringJudgeAdapter
  else if (_finalizerAdapters && customJudgeAdapter == '')
    SlmRole.judge: judgeAdapter,
};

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
///
/// [httpGet], [phone], [readPhoto], [clock] and [observeBackend] are for
/// `query_trial.dart`, which replays recorded weather and photos.
/// [observeBackend] is not used with a debug KV mode.
Future<AssistantTurnService> createAssistantService({
  ResourceMonitor? monitor,
  HttpGet? httpGet,
  PhoneLocationSource phone = const GeolocatorPhoneLocation(),
  SlmBackend Function(SlmBackend backend)? observeBackend,
  PhotoBytes? readPhoto,
  DateTime Function()? clock,
  CloudAccess? cloud,
}) async {
  if (_trainedPlanner && _wholePlanPlanner) {
    throw StateError('Choose one trained Planner, not both.');
  }
  final promptStyle = resolvePlannerPromptStyle(
    long: _longPlannerPrompt,
    pinnedAdapter: pinnedAdapters.containsKey(SlmRole.planner),
  );
  final directory = await getApplicationDocumentsDirectory();
  final disease = await openDiseaseFiles(
    directory.path,
    readPhoto: readPhoto ?? AndroidPhotos().bytes,
    diagnostics: const _DebugDiagnostics(),
  );
  for (final problem in disease.problems) {
    debugPrint('Disease files not used: $problem');
  }
  final registrations = appRegistrations(
    disease: disease.services,
    httpGet: httpGet,
    clock: clock,
  );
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
      ? <SlmRole, RoleAdapter>{}
      : await usableRoleAdapters(
          modelPath,
          trainedPlanner: _trainedPlanner || _wholePlanPlanner,
          plannerSha256:
              pinnedAdapters[SlmRole.planner]?.sha256 ?? customPlannerAdapter,
          synthesizerSha256:
              pinnedAdapters[SlmRole.synthesizer]?.sha256 ??
              (_answersQuestion ? '' : customSynthesizerAdapter),
          judgeSha256:
              pinnedAdapters[SlmRole.judge]?.sha256 ??
              (_answersQuestion ? '' : customJudgeAdapter),
        );
  final hasPlannerAdapter = adapters.containsKey(SlmRole.planner);
  final answers = _answersQuestion && canAnswer(adapters.keys.toSet());
  if (_answersQuestion && !answers) {
    // Adapters trained to answer cannot reword, so neither is used.
    adapters.remove(SlmRole.synthesizer);
    adapters.remove(SlmRole.judge);
  }
  final backend = AndroidSlmBackend(adapters: adapters);
  final placement = costPlacementSwitch && cloud != null
      ? await CostPlacement.load(
          bundle: rootBundle,
          store: FileLinkHistoryStore(() async => directory.path),
        )
      : null;
  return AssistantTurnService(
    placement: placement,
    cloud: cloud,
    cloudPhotos: readPhoto ?? AndroidPhotos().bytes,
    registrations: registrations,
    store: store,
    inputBuilder: TurnInputBuilder(
      dates: TurnDateReader(clock: clock),
      locations: TurnLocationResolver(phone: phone, clock: clock),
      cropNames: diseaseCropNames,
    ),
    inference: modelPath == null
        ? null
        : _createHost(backend, monitor, observeBackend),
    localModel: modelPath == null
        ? null
        : AndroidLocalModel(modelPath, adapters: pinnedAdapters),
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
        ? TrainedPlannerPrompt(trainedPlannerChoices(appOperations))
        : null,
    wholePlanPrompt: hasPlannerAdapter && _wholePlanPlanner
        ? WholePlanPrompt(appOperations, style: promptStyle)
        : null,
    finalizerPrompts: trainedFinalizerPrompts(
      adapters.keys.toSet(),
      pinned: pinnedAdapters.keys.toSet(),
    ),
    answersQuestion: answers,
    answeringPrompts: trainedAnsweringPrompts(adapters.keys.toSet()),
    namesDisease: switch (disease.services) {
      null => null,
      final services => (question, crop) => namesDisease(
        services.knowledge,
        question,
        crop: crop,
      ),
    },
    clock: clock,
  );
}

/// The shared host. A debug-selected KV mode wires the single device resource
/// monitor into the controller; otherwise the original backend runs unchanged.
LocalSlmHost _createHost(
  AndroidSlmBackend backend,
  ResourceMonitor? monitor,
  SlmBackend Function(SlmBackend backend)? observe,
) {
  void Function(Object, StackTrace)? onError = kDebugMode
      ? (error, _) => debugPrint('Local Planner runtime: $error')
      : null;
  final mode = resolveDebugKvMode(_kvModeSetting, debug: kDebugMode);
  if (mode == null || monitor == null) {
    return LocalSlmHost(
      observe?.call(backend) ?? backend,
      onBackendError: onError,
    );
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
