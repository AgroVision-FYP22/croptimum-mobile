import 'dart:math';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';

import 'cloud_finalizer.dart';
import 'cloud_first_placement.dart';
import 'placement_observations.dart';
import 'turn_inputs/turn_input_resolver.dart';
import 'turn_inputs/turn_inputs.dart';
import 'turn_timing.dart';

/// Version names recorded in turn and placement requests.
const turnPolicyVersion = 'policy-1';

/// The most data one turn may send over the network. A forecast is a few
/// kilobytes; the limit keeps a faulty agent from sending much more.
const turnTransferBudgetBytes = 5 * 1024 * 1024;

/// How many times a task may be tried in one turn, as the placement budget.
const turnAttemptBudget = 4;

/// Tries of one task in a turn on the phone, the executor's usual number.
const phoneTaskAttempts = 2;

/// Tries of one task in a hybrid turn: one in the cloud, then as many on the
/// phone as a task has without it.
const hybridTaskAttempts = 3;

/// Says why an implementation cannot run right now, or null when it can.
/// Used for things only the device knows, such as a missing model file.
typedef ImplementationReadiness = Future<String?> Function(
  ImplementationDescriptor implementation,
);

/// The durable store, with the value codecs of every registered agent. The
/// store refuses a result whose type has no codec, so an agent added to the
/// registrations is stored with no other change.
Future<DurableWorkflowStateStore> openWorkflowStore({
  required String path,
  required List<AgentRegistration> registrations,
  DateTime Function()? clock,
}) => DurableWorkflowStateStore.open(
  journal: SqliteWorkflowJournal.open(path),
  values: ValueCodecs.standard(extra: codecsFrom(registrations)),
  clock: clock,
);

/// Ends the turns an earlier run of the app left unfinished, and says how many.
///
/// A turn cannot continue after a restart: the values of its inputs (a photo
/// reference, a place) are not kept, only their versions. So each is recorded
/// as cancelled and the farmer asks again.
Future<int> abandonUnfinishedTurns(DurableWorkflowStateStore store) async {
  final turns = await store.unfinishedTurns();
  for (final turn in turns) {
    await store.cancelTurn(
      CancelTurnRequest(
        turnId: turn.snapshot.turnId,
        revision: turn.snapshot.revision,
      ),
    );
  }
  return turns.length;
}

/// Builds the executor for one turn from the registrations. Everything an
/// agent adds (its operations, estimates, runner, wording and Judge view)
/// comes from its registration; nothing here names an agent.
///
/// [turn] and [deadline] belong to the turn. The deadline is also the
/// placement budget's, so a task is not placed that cannot finish in time.
///
/// With [answeredQuestion] and [inference], the model answers that question
/// above the checked facts instead of rewording them. [wrapFinalizer] may put
/// another finalizer around the phone's, and is also given the check of the
/// facts. [placementPolicy] replaces the cloud-first rule. [overEvidenceGate] replaces both: it
/// gets only the check of the facts, which no model takes part in.
WorkflowExecutor buildWorkflowExecutor({
  required List<AgentRegistration> registrations,
  required WorkflowStateStore store,
  required TurnInputs inputs,
  required ResolvedTurn turn,
  required DateTime deadline,
  String locale = 'en-LK',
  PlacementObservationSource observations = const FixedPlacementObservations(),
  ImplementationReadiness? readiness,
  RequestIdentityGenerator? identities,
  DateTime Function()? clock,
  Duration retryDelay = const Duration(seconds: 1),
  SlmInference? inference,
  FinalizerPrompts finalizerPrompts = const FinalizerPrompts(),
  AnsweringPrompts answeringPrompts = const AnsweringPrompts(),
  String? answeredQuestion,
  void Function(OperationId, Object, StackTrace)? onRunnerError,
  WorkflowFinalizer Function(WorkflowFinalizer phone, WorkflowFinalizer gate)?
  wrapFinalizer,
  TaskPlacementPolicy? placementPolicy,
  WorkflowFinalizer Function(WorkflowFinalizer gate)? overEvidenceGate,
}) {
  final now = clock ?? DateTime.now;
  final context = _RegistrationPlacementContext(
    registrations: registrations,
    turn: turn,
    deadline: deadline,
    locale: locale,
    observations: observations,
    readiness: readiness,
    clock: now,
  );
  final gate = DeterministicFinalizer(
    synthesizer: TemplateSynthesizer(renderers: renderersFrom(registrations)),
    judgeConfig: JudgeConfig(payloadViews: payloadViewsFrom(registrations)),
    clock: now,
  );
  final phoneFinalizer = _finalizer(
    gate,
    inference,
    finalizerPrompts,
    answeringPrompts,
    answeredQuestion,
  );
  return WorkflowExecutor(
    stateStore: store,
    catalogProvider: (plan) => _catalogFor(registrations, plan),
    placement: PolicyTaskPlacementCoordinator(
      policy: placementPolicy ?? CloudFirstPlacementPolicy(),
      requestProvider: CatalogPlacementRequestProvider(context),
      implementationResolver: context,
    ),
    inputResolver: TurnInputResolver(inputs),
    taskRunner: OperationRouter.fromEntries(
      [
        for (final registration in registrations)
          for (final spec in registration.specs)
            MapEntry(
              spec.id,
              traceTurnTiming
                  ? TimedTaskRunner(registration.runner)
                  : registration.runner,
            ),
      ],
      clock: now,
      onRunnerError: onRunnerError,
    ),
    identityGenerator: identities ?? RandomIdentityGenerator(),
    finalizer:
        overEvidenceGate?.call(gate) ??
        wrapFinalizer?.call(phoneFinalizer, gate) ??
        phoneFinalizer,
    maxJudgeRevisions: judgeRevisions,
    retryDelay: retryDelay,
    maxTaskAttempts: turn.mode == ExecutionMode.hybrid
        ? hybridTaskAttempts
        : phoneTaskAttempts,
  );
}

WorkflowFinalizer _finalizer(
  WorkflowFinalizer gate,
  SlmInference? inference,
  FinalizerPrompts prompts,
  AnsweringPrompts answeringPrompts,
  String? answeredQuestion,
) {
  if (inference == null) return gate;
  return answeredQuestion == null
      ? SlmFinalizer(inference: inference, evidenceGate: gate, prompts: prompts)
      : AnsweringFinalizer(
          question: answeredQuestion,
          inference: inference,
          evidenceGate: gate,
          prompts: answeringPrompts,
        );
}

OperationCatalog _catalogFor(
  List<AgentRegistration> registrations,
  ValidatedPlan plan,
) => catalogFrom(
  registrations,
  turnId: plan.turn.turnId,
  revision: plan.turn.revision,
  mode: plan.turn.mode,
  policyVersion: plan.turn.policyVersion,
  version: plan.catalogVersion,
);

/// The catalog the Planner and the validator work from, for [turn].
OperationCatalog catalogForTurn(
  List<AgentRegistration> registrations,
  ResolvedTurn turn, {
  int version = 1,
}) => catalogFrom(
  registrations,
  turnId: turn.turnId,
  revision: turn.revision,
  mode: turn.mode,
  policyVersion: turn.policyVersion,
  version: version,
);

/// Placement context from the registrations: the implementations that serve
/// a task's operation, their starting estimates, and what the device reports.
final class _RegistrationPlacementContext
    implements PlacementRuntimeContextSource, PlacementImplementationResolver {
  _RegistrationPlacementContext({
    required this.registrations,
    required this.turn,
    required this.deadline,
    required this.locale,
    required this.observations,
    required this.readiness,
    required this.clock,
  });

  final List<AgentRegistration> registrations;
  final ResolvedTurn turn;
  final DateTime deadline;
  final String locale;
  final PlacementObservationSource observations;
  final ImplementationReadiness? readiness;
  final DateTime Function() clock;

  @override
  Future<PlacementRuntimeContext> read(
    ValidatedTask task,
    WorkflowSnapshot snapshot,
  ) async {
    final now = clock();
    final seen = await observations.read(now);
    final candidates = [
      for (final descriptor in descriptorsFrom(registrations))
        if (descriptor.operationId == task.operationId) descriptor,
    ];
    final availability = <String, ImplementationAvailability>{};
    for (final descriptor in candidates) {
      final reason = await readiness?.call(descriptor);
      availability[descriptor.implementationId] = ImplementationAvailability(
        implementationId: descriptor.implementationId,
        generation: 1,
        ready: reason == null,
        reason: reason,
        observedAt: now,
      );
    }
    return PlacementRuntimeContext(
      turn: ResolvedTurn(
        turnId: turn.turnId,
        revision: snapshot.revision,
        mode: turn.mode,
        coordinator: turn.coordinator,
        allowedSites: turn.allowedSites,
        permissions: turn.permissions,
        policyVersion: turn.policyVersion,
      ),
      catalog: catalogFrom(
        registrations,
        turnId: turn.turnId,
        revision: snapshot.revision,
        mode: turn.mode,
        policyVersion: turn.policyVersion,
      ),
      candidates: candidates,
      availability: availability,
      inputDigest: _digest(task, snapshot),
      resources: seen.resources,
      network: seen.network,
      budget: ExecutionBudget(
        deadline: deadline,
        remainingMemoryBytes: seen.availableMemoryBytes,
        remainingTransferBytes: turnTransferBudgetBytes,
        remainingAttempts: turnAttemptBudget,
      ),
      now: now,
      locale: locale,
      estimates: estimatesFrom(registrations, now),
    );
  }

  /// A digest of the versions of the inputs the task is bound to.
  String _digest(ValidatedTask task, WorkflowSnapshot snapshot) {
    final versions = <Map<String, Object>>[];
    for (final binding in task.inputs.values) {
      final key = switch (binding.sourceKind) {
        InputSourceKind.turnInput => binding.sourceId,
        InputSourceKind.taskOutput => taskOutputVersionKey(binding.sourceId!),
        InputSourceKind.absentOptional => null,
      };
      final version = key == null ? null : snapshot.currentInputVersions[key];
      if (version != null) {
        versions.add({
          'key': version.key,
          'version': version.version,
          'digest': version.digest,
        });
      }
    }
    return canonicalDigest({'task': task.id, 'inputs': versions});
  }

  @override
  Future<ImplementationDescriptor?> resolve(String implementationId) async {
    for (final descriptor in descriptorsFrom(registrations)) {
      if (descriptor.implementationId == implementationId) return descriptor;
    }
    return null;
  }
}

/// Request and invocation IDs that stay unique across app restarts, as the
/// durable store keeps earlier turns' IDs.
class RandomIdentityGenerator implements RequestIdentityGenerator {
  RandomIdentityGenerator({Random? random, DateTime Function()? clock})
    : _random = random ?? Random.secure(),
      _clock = clock ?? DateTime.now;

  final Random _random;
  final DateTime Function() _clock;
  int _next = 0;

  @override
  String createId() {
    final salt = _random.nextInt(1 << 32).toRadixString(36);
    return 'id-${_clock().microsecondsSinceEpoch.toRadixString(36)}'
        '-$salt-${_next++}';
  }
}
