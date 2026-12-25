import 'dart:async';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:flutter/foundation.dart';

import 'android_local_model.dart';
import 'answer_sites.dart';
import 'assistant_text.dart';
import 'cloud_access.dart';
import 'cloud_finalizer.dart';
import 'cloud_planner.dart';
import 'cloud_tasks.dart';
import 'cost_placement.dart';
import 'cost_task_placement.dart';
import 'fallback_plan.dart';
import 'named_disease_plan.dart';
import 'placed_finalizer.dart';
import 'placed_runner.dart';
import 'placed_turn.dart';
import 'placement_observations.dart';
import 'turn_composition.dart';
import 'turn_inputs/message_text.dart';
import 'turn_inputs/turn_input_builder.dart';
import 'turn_inputs/turn_inputs.dart';
import 'turn_inputs/turn_location.dart';
import 'turn_timing.dart';

/// What the farmer asked for in one turn.
class AssistantRequest {
  const AssistantRequest({
    required this.question,
    this.locale = 'en-LK',
    this.pickedDate,
    this.pickedCrop,
    this.photoReference,
    this.sites,
  });

  final String question;
  final String locale;

  /// A day chosen on a date picker, `YYYY-MM-DD`.
  final String? pickedDate;

  /// The crop given with the question, such as `tomato`. It is used instead of
  /// any crop the question names.
  final String? pickedCrop;

  /// The stored reference of an attached photo.
  final String? photoReference;

  /// For development: where the answer must be written and judged. Null, the
  /// default, leaves that to the app. It is ignored unless the service
  /// [AssistantTurnService.choosesSites].
  final AnswerSites? sites;
}

enum AssistantStatus {
  /// The answer passed the Judge.
  answered,

  /// Only part of the question could be answered.
  partial,

  /// An input is missing; [AssistantAnswer.notice] asks for it.
  needsInput,

  /// Nothing reliable could be said; [AssistantAnswer.notice] says why.
  abstained,
  failed,
  timedOut,
  cancelled,
}

/// Which planner made the plan.
enum PlanSource { languageModel, cloudModel, keywords }

/// A plan, or none when [result] is null, the names of the Planner choices it
/// does not cover, and the inputs it binds to.
typedef _Planned = ({
  PlanValidationResult? result,
  PlanSource source,
  List<String> notCovered,
  TurnInputs inputs,
});

/// Builds an answer that ends the turn before any task runs.
typedef _Stop = AssistantAnswer Function(
  AssistantStatus status,
  String notice, {
  String? slot,
  PlanSource? source,
  String? detail,
});

/// A task as shown on screen.
class AssistantTask {
  const AssistantTask({
    required this.id,
    required this.operation,
    required this.label,
    required this.state,
    required this.summary,
    this.findings = const [],
    this.site,
  });

  final String id;

  /// The operation, such as `weather.forecast`.
  final String operation;

  /// The agent's name in the farmer's language.
  final String label;
  final TaskState state;
  final String summary;

  /// The lines of the answer this task produced.
  final List<String> findings;

  /// Where the task ran or is running. Null when the app has no cloud, or
  /// before the task has started.
  final ExecutionSite? site;
}

/// One checked line of the answer, with what it is.
class AnswerLine {
  const AnswerLine({
    required this.taskId,
    required this.text,
    required this.key,
    this.isNote = false,
  });

  /// The task it is from, or the name of a note about the turn's inputs.
  final String taskId;
  final String text;

  /// The catalog message it was worded from, such as `disease.product`.
  final String key;

  /// Whether it says how good or complete the rest is, and is not itself an
  /// answer.
  final bool isNote;
}

/// An answer in its parts: what the model wrote, if anything, and the checked
/// lines below it. Together they are exactly [AssistantAnswer.text].
class AnswerParts {
  const AnswerParts({required this.direct, required this.lines});

  final String? direct;
  final List<AnswerLine> lines;

  /// Null when [text] does not end with exactly the text of [draft], as for an
  /// answer the cloud wrote. The screen then shows the text as it is.
  static AnswerParts? of(String? text, Draft draft) {
    if (text == null) return null;
    final String? direct;
    if (text == draft.text) {
      direct = null;
    } else if (text.endsWith('\n\n${draft.text}')) {
      direct = text.substring(0, text.length - draft.text.length).trim();
    } else {
      return null;
    }
    return AnswerParts(
      direct: direct,
      lines: [
        for (final claim in draft.claims)
          AnswerLine(
            taskId: claim.taskIds.first,
            text: draft.textOf(claim),
            key: claim.messageKey ?? '',
            isNote:
                claim.kind == ClaimKind.caveat ||
                claim.kind == ClaimKind.limitation,
          ),
      ],
    );
  }
}

class AssistantAnswer {
  const AssistantAnswer({
    required this.turnId,
    required this.status,
    required this.tasks,
    required this.inputs,
    this.text,
    this.notice,
    this.missingSlot,
    this.planSource,
    this.detail,
    this.answeredBy,
    this.parts,
    this.siteTest,
    this.placement,
  });

  final String turnId;
  final AssistantStatus status;

  /// The answer, when one passed the Judge.
  final String? text;

  /// [text] in its parts, when it was written on this phone.
  final AnswerParts? parts;

  /// A prompt or reason, when there is no answer or the answer is partial.
  final String? notice;

  /// The input a prompt asks for.
  final String? missingSlot;
  final PlanSource? planSource;

  /// Technical detail for logs and tests, such as why a plan was rejected.
  /// Not for the farmer.
  final String? detail;
  final List<AssistantTask> tasks;
  final TurnInputs inputs;

  /// Where the answer, or the reason for none, was written after the tasks
  /// ran. Null before that point, and when the farmer has not switched the
  /// cloud on.
  final ExecutionSite? answeredBy;

  /// What happened when the sites were chosen by a developer, or null.
  final AnswerTest? siteTest;

  /// The record of cost placement, as JSON values, or null when it is off.
  final Map<String, Object?>? placement;

  AssistantAnswer withPlacement(Map<String, Object?> record) => AssistantAnswer(
    turnId: turnId,
    status: status,
    tasks: tasks,
    inputs: inputs,
    text: text,
    notice: notice,
    missingSlot: missingSlot,
    planSource: planSource,
    detail: detail,
    answeredBy: answeredBy,
    parts: parts,
    siteTest: siteTest,
    placement: record,
  );
}

/// Runs one question end to end from the phone: builds the inputs, resolves the
/// mode, plans, validates, executes and finalizes.
///
/// The Planner is used when a language model is supplied. When it is absent,
/// fails, or proposes a plan that does not validate, the keyword plan is used
/// instead. When a model is supplied, finalization also uses it for synthesis
/// and semantic judging after the deterministic evidence gate.
class AssistantTurnService {
  AssistantTurnService({
    required this.registrations,
    required this.store,
    required this.inputBuilder,
    this.inference,
    this.localModel,
    this.observations = const FixedPlacementObservations(),
    this.readiness,
    this.identities,
    DateTime Function()? clock,
    this.retryDelay = const Duration(seconds: 1),
    this.pollInterval = const Duration(milliseconds: 250),
    this.turnTimeout = const Duration(minutes: 2),
    this.planningTimeout = const Duration(seconds: 30),
    this.onRunnerError,
    this.trainedPrompt,
    this.wholePlanPrompt,
    this.finalizerPrompts = const FinalizerPrompts(),
    this.answersQuestion = false,
    this.answeringPrompts = const AnsweringPrompts(),
    this.namesDisease,
    this.cloud,
    this.cloudPhotos,
    this.placement,
    bool choosesSites = answerSitesSwitch,
  }) : choosesSites = !kReleaseMode && choosesSites,
       assert(
         trainedPrompt == null || wholePlanPrompt == null,
         'One adapter, one prompt.',
       ),
       _clock = clock ?? DateTime.now;

  final List<AgentRegistration> registrations;
  final WorkflowStateStore store;
  final TurnInputBuilder inputBuilder;
  final SlmInference? inference;
  final AndroidLocalModel? localModel;
  final PlacementObservationSource observations;
  final ImplementationReadiness? readiness;
  final RequestIdentityGenerator? identities;
  final Duration retryDelay;

  /// How long to sleep between passes while the executor is waiting.
  final Duration pollInterval;
  final Duration turnTimeout;
  final Duration planningTimeout;
  final void Function(OperationId, Object, StackTrace)? onRunnerError;

  /// When given, plans with the prompt of the Planner's LoRA adapter. Pass it
  /// only when [inference] applies that adapter to Planner calls.
  final TrainedPlannerPrompt? trainedPrompt;

  /// The same for the adapter that writes whole plans. Give at most one.
  final WholePlanPrompt? wholePlanPrompt;

  /// Must fit the adapters that [inference] applies to those two roles.
  final FinalizerPrompts finalizerPrompts;

  /// Whether the model answers the question above the checked facts, instead of
  /// rewording them. [finalizerPrompts] is not used then, and [inference] must
  /// not apply the adapters that were trained for rewording.
  final bool answersQuestion;

  /// The prompts for that, which must fit the adapters in use.
  final AnsweringPrompts answeringPrompts;

  /// When given, a named disease is looked up when there is no photo to check.
  final DiseaseNameCheck? namesDisease;

  /// Null when the app has no backend: every turn then stays on the phone.
  final CloudAccess? cloud;

  /// Places the steps of a hybrid turn by cost (ADR 0027). Null, the default,
  /// keeps the cloud-first rule.
  final CostPlacement? placement;

  /// Whether a request may choose its [AssistantRequest.sites]. Never in a
  /// release build.
  final bool choosesSites;

  /// Reads a photo that a cloud task sends.
  final PhotoLoader? cloudPhotos;
  final DateTime Function() _clock;

  /// Kept across turns: it learns how far the server's clock is from ours.
  late final CloudTaskRunner? _cloudRunner = cloud?.taskRunner(
    codecs: codecsFrom(registrations),
    photos: cloudPhotos,
  );

  late final CloudFinalizationClient? _cloudFinalizer = cloud
      ?.finalizationClient(codecs: codecsFrom(registrations));

  late final CloudPlanClient? _cloudPlans = cloud?.planClient();

  late final RequestIdentityGenerator _ids =
      identities ?? RandomIdentityGenerator(clock: _clock);

  WorkflowExecutor? _executor;
  String? _activeTurnId;
  int _activeRevision = 1;
  Completer<void>? _planningCancel;
  bool _chatOpen = false;
  int _activeQuestions = 0;

  void setChatOpen(bool open) {
    _chatOpen = open;
    _updateModelActivity();
  }

  void _updateModelActivity() {
    if (inference case final LocalSlmHost host) {
      host.updateActivity((
        chatOpen: _chatOpen,
        turnActive: _activeQuestions > 0,
      ));
    }
  }

  /// Stops the question being answered. A turn already planned is cancelled
  /// in the store.
  Future<void> cancel() async {
    final planning = _planningCancel;
    if (planning != null && !planning.isCompleted) planning.complete();
    final executor = _executor;
    final turnId = _activeTurnId;
    if (executor != null && turnId != null) {
      await executor.cancel(
        CancelTurnRequest(turnId: turnId, revision: _activeRevision),
      );
    }
  }

  /// [onUpdate] is called with the task list as the turn progresses.
  Future<AssistantAnswer> ask(
    AssistantRequest request, {
    void Function(List<AssistantTask> tasks)? onUpdate,
  }) async {
    final timer = traceTurnTiming ? (Stopwatch()..start()) : null;
    _activeQuestions++;
    _updateModelActivity();
    try {
      final answer = await _ask(request, onUpdate: onUpdate);
      if (timer != null) {
        logTurnTiming('turn', {
          'elapsedUs': timer.elapsedMicroseconds,
          'source': answer.planSource?.name,
          'status': answer.status.name,
        });
      }
      return answer;
    } finally {
      _activeQuestions--;
      _updateModelActivity();
    }
  }

  Future<AssistantAnswer> _ask(
    AssistantRequest request, {
    void Function(List<AssistantTask> tasks)? onUpdate,
  }) async {
    final elapsed = Stopwatch()..start();
    final now = _clock();
    final turnId = 'turn-${_ids.createId()}';
    final inputs = await inputBuilder.build(
      question: request.question,
      pickedDate: request.pickedDate,
      pickedCrop: request.pickedCrop,
      photoReference: request.photoReference,
    );

    AssistantAnswer stop(
      AssistantStatus status,
      String notice, {
      String? slot,
      PlanSource? source,
      String? detail,
    }) => AssistantAnswer(
      turnId: turnId,
      status: status,
      tasks: const [],
      inputs: inputs,
      notice: notice,
      missingSlot: slot,
      planSource: source,
      detail: detail,
    );

    final photo = request.photoReference;
    final imageBytes = photo == null ? 0 : (await FileStat.stat(photo)).size;
    final localPhotoSupport = registrations.any(
      (registration) => registration.specs.any(
        (spec) => spec.inputs.any((port) => port.type == photoValueType),
      ),
    );
    ModeResolutionResult resolve(
      UserExecutionSettings settings,
      PlacementSnapshot snapshot,
    ) {
      // In a hybrid turn, data the farmer does not share stays on the phone
      // task by task, so it is not a reason to refuse the cloud for the turn.
      final hybrid = settings.preference == ModePreference.hybrid;
      final sharing = settings.sharingPolicy;
      final sendsImage =
          imageBytes > 0 && (!hybrid || sharing.allowPhotoUpload);
      // The assistant uses a local keyword fallback even when an injected
      // Planner is unavailable.
      final decision =
          ExecutionModeResolver(ModeConfig(gatewayConfigured: hybrid)).resolve(
            RequestProfile(
              hasImage: sendsImage,
              imageBytes: sendsImage ? imageBytes : 0,
              likelyOps: const {},
              liveDataNeeds: const {},
              cachedDataOps: const {},
              contextComplete: true,
              localCoverage: inputs.has(turnSlotPhoto) && !localPhotoSupport
                  ? 0
                  : 1,
              fastPathEligible: true,
              historyRequested: false,
              hasPoint:
                  inputs.has(turnSlotLocation) &&
                  (!hybrid || sharing.allowLocation),
            ),
            settings,
            snapshot,
            planning: PlanningCapability(
              fastPathEligible: true,
              slmInstalled: inference != null,
            ),
          );
      return const ResolvedTurnBuilder(policyVersion: turnPolicyVersion)
          .build(turnId: turnId, decision: decision, settings: settings);
    }

    final asked = await cloud?.settingsForTurn() ?? UserExecutionSettings();
    final snapshot = asked.preference == ModePreference.hybrid
        ? await _linkSnapshot(now)
        : PlacementSnapshot(takenAt: now.toUtc());
    var mode = resolve(asked, snapshot);
    // When the cloud cannot be used the turn runs on the phone, and the phone
    // never hands the turn itself to the cloud.
    if (asked.preference == ModePreference.hybrid &&
        (mode is! ModeResolved || mode.turn.mode != ExecutionMode.hybrid)) {
      mode = resolve(
        UserExecutionSettings(),
        PlacementSnapshot(takenAt: now.toUtc()),
      );
      if (snapshot.link == LinkState.down) {
        await placement?.startedOffline(await observations.read(now));
      }
    }
    if (mode is! ModeResolved) {
      return stop(
        AssistantStatus.failed,
        AssistantText.couldNotStart(request.locale),
      );
    }
    var turn = mode.turn;

    final costs = placement;
    final access = cloud;
    var cloudTurn = access == null || turn.mode != ExecutionMode.hybrid
        ? null
        : CloudTurn(
            runner: _cloudRunner!,
            signedIn: () => access.session.state == AccountState.signedIn,
            attemptLimit: access.attemptLimit,
          );
    PlacedTurn? placed;
    if (costs != null && cloudTurn != null) {
      final permissions = turn.permissions;
      final measured = placed = await costs.begin(
        observations: observations,
        inference: inference,
        phoneModelInstalled:
            inference != null && (await localModel?.isInstalled() ?? true),
        permissions: permissions,
        question: (
          text: request.question,
          hasPhoto: imageBytes > 0,
          photoBytes: imageBytes,
          placeCount: inputs.location?.source == LocationSource.questionPlace
              ? 1
              : inputs.locationProblem == LocationProblem.ambiguousPlace
              ? 2
              : 0,
        ),
        elapsed: elapsed,
        pollInterval: pollInterval,
        clock: _clock,
      );
      cloudTurn = CloudTurn(
        runner: _cloudRunner!,
        signedIn: cloudTurn.signedIn,
        attemptLimit: cloudTurn.attemptLimit,
        onLostLink: (operation, until, cancellation) =>
            measured.waitForLink(stepOf(operation), until, cancellation),
      );
      measured.cloud = cloudTurn;
      if (await measured.chooseStart() == StartChoice.phoneOnly) {
        // Today's phone turn: nothing of it goes to the cloud.
        final alone = resolve(
          UserExecutionSettings(),
          PlacementSnapshot(takenAt: now.toUtc()),
        );
        if (alone is ModeResolved) turn = alone.turn;
        cloudTurn = measured.cloud = null;
      }
    }
    try {
      final answer = await _run(
        request,
        turn,
        inputs,
        stop,
        cloudTurn: cloudTurn,
        placed: placed,
        onUpdate: onUpdate,
        cloudWanted: asked.preference == ModePreference.hybrid,
      );
      return placed == null
          ? answer
          : answer.withPlacement(await placed.finish());
    } finally {
      await placed?.finish();
    }
  }

  /// Plans [turn], validates the plan and runs it.
  Future<AssistantAnswer> _run(
    AssistantRequest request,
    ResolvedTurn turn,
    TurnInputs inputs,
    _Stop stop, {
    required CloudTurn? cloudTurn,
    required PlacedTurn? placed,
    required void Function(List<AssistantTask> tasks)? onUpdate,
    required bool cloudWanted,
  }) async {
    final catalog = catalogForTurn(registrations, turn);

    final answerable = {
      for (final operation in catalog.operations) _subject(operation),
    };

    final planning = _planningCancel = Completer<void>();
    final planTimer = Stopwatch()..start();
    final planned = await _plan(
      request,
      turn,
      catalog,
      inputs,
      planning,
      placed: placed,
      cloudTurn: cloudTurn,
    );
    _planningCancel = null;
    placed?.planningDone(switch (planned?.source) {
      PlanSource.cloudModel => StepPlace.cloud,
      PlanSource.languageModel => StepPlace.phone,
      PlanSource.keywords || null => null,
    }, planTimer.elapsed);
    if (planning.isCompleted) {
      return stop(AssistantStatus.cancelled, '', source: planned?.source);
    }
    if (planned == null) {
      return stop(
        AssistantStatus.needsInput,
        AssistantText.notUnderstood(answerable, request.locale),
      );
    }
    final notCovered = planned.notCovered.isEmpty
        ? null
        : AssistantText.notCovered(planned.notCovered, request.locale);
    final result = planned.result;
    if (result == null) {
      return stop(
        notCovered == null
            ? AssistantStatus.needsInput
            : AssistantStatus.abstained,
        notCovered ?? AssistantText.notUnderstood(answerable, request.locale),
        source: planned.source,
      );
    }
    if (result.status == PlanValidationStatus.needsInput) {
      final slot = result.missingInputs.first;
      return stop(
        AssistantStatus.needsInput,
        [
          AssistantText.clarification(
            slot,
            request.locale,
            dateProblem: inputs.dateProblem,
            locationProblem: inputs.locationProblem,
          ),
          ?notCovered,
        ].join(' '),
        slot: slot,
        source: planned.source,
      );
    }
    if (result.status != PlanValidationStatus.valid) {
      return stop(
        AssistantStatus.failed,
        AssistantText.couldNotStart(request.locale),
        source: planned.source,
        detail: result.issues
            .map(
              (issue) =>
                  '${issue.code.name} at ${issue.path}'
                  '${issue.detail == null ? '' : ': ${issue.detail}'}',
            )
            .join('; '),
      );
    }

    await placed?.placeWorkers(result.plan!);
    return _execute(
      request,
      result.plan!,
      catalog,
      planned.inputs,
      planned.source,
      notCovered,
      onUpdate,
      cloudWanted: cloudWanted,
      cloudTurn: cloudTurn,
      placed: placed,
    );
  }

  /// Whether there is a network is observed. Nothing measures the server
  /// before a turn, so its speed and failures are assumed to be acceptable:
  /// the first cloud task is the test, and a failure sends the rest back to the
  /// phone.
  Future<PlacementSnapshot> _linkSnapshot(DateTime now) async {
    final seen = await observations.read(now);
    return PlacementSnapshot(
      takenAt: now.toUtc(),
      link: seen.networkConnected ? LinkState.up : LinkState.down,
      metered: seen.metered,
      rttMsEwma: seen.roundTripTime?.inMilliseconds.toDouble() ?? _assumedRttMs,
      failureRateEwma: 0,
    );
  }

  static const _assumedRttMs = 500.0;

  /// The name the 'not covered' notice knows an operation by. One without a
  /// Planner label goes by its agent.
  /// Words for a plant disease, in English.
  static final _aboutDisease = wholeWords(
    'diseas(?:es?|ed)|blights?|blast|mildew|rusts?|rot(?:s|ting)?|wilt(?:s|ing)?'
    '|mosaic|canker|anthracnose|scab|smut|damping[\\s-]+off|leaf[\\s-]+spots?'
    '|fung(?:us|al|i)|virus(?:es)?|viral|bacteri(?:a|al|um)|infect(?:ed|ion)',
  );

  static String _subject(OperationSpec spec) =>
      spec.plannerLabel?.name ?? spec.id.value.split('.').first;

  /// One local planning call when a model is available, then the keyword
  /// plan if the model is absent, fails or is rejected by validation. When
  /// [placed] chose a cloud plan, the cloud is asked first.
  ///
  /// The trained Planner may also decline. That is its answer, so the keyword
  /// rules do not overrule it. Only an attached photo is still looked at,
  /// because the Planner also declines a vague "what is this?". A photo sent to
  /// ask about a disease is not: the pest model would name a pest.
  Future<_Planned?> _plan(
    AssistantRequest request,
    ResolvedTurn turn,
    OperationCatalog catalog,
    TurnInputs inputs,
    Completer<void> cancellation, {
    required PlacedTurn? placed,
    required CloudTurn? cloudTurn,
  }) async {
    final slots = inputs.planningInputs;
    Future<PlanValidationResult> validate(
      PlannerProposal proposal, [
      TurnInputs? extended,
    ]) async {
      final known = extended ?? inputs;
      return PlanValidator().validate(
        ValidatePlanRequest(
          proposal: await _withNamedDisease(
            proposal,
            request.question,
            catalog,
            known,
          ),
          turn: turn,
          catalog: catalog,
          inputs: known.planningInputs,
        ),
      );
    }

    PlanningRequest ask(DateTime deadline) => PlanningRequest(
      turn: turn,
      question: request.question.trim(),
      catalog: catalog,
      inputs: slots,
      locale: request.locale,
      deadline: deadline,
      cancellation: cancellation.future,
    );

    var declined = false;
    var declinedBy = PlanSource.languageModel;
    var notCovered = const <String>[];
    // The cloud and the phone share one planning time.
    final planningEnd = placed == null
        ? null
        : DateTime.now().add(planningTimeout);
    if (placed != null &&
        cloudTurn != null &&
        placed.choice == StartChoice.cloudPlan) {
      final planner = CloudPlanner(
        client: _cloudPlans!,
        inputs: inputs,
        today: _date(_clock().toLocal()),
        requestId: _ids.createId(),
        onLostLink: (until, cancelled) =>
            placed.waitForLink(TurnStep.planner, until, cancelled),
      );
      final limit = DateTime.now().add(placed.placement.planLimit);
      try {
        final proposal = await planner.propose(
          ask(limit.isBefore(planningEnd!) ? limit : planningEnd),
        );
        final result = await validate(proposal, planner.inputs);
        placed.cloudPlanReplied(emergency: planner.emergency!);
        if (result.status != PlanValidationStatus.invalid) {
          return (
            result: result,
            source: PlanSource.cloudModel,
            notCovered: notCovered,
            inputs: planner.inputs,
          );
        }
        placed.cloudPlanRejected('invalidPlan');
      } on PlannerException catch (error) {
        if (error.code == PlannerFailureCode.cancelled) return null;
        if (planner.emergency case final emergency?) {
          placed.cloudPlanReplied(emergency: emergency);
        }
        final failure = planner.failure;
        if (failure == null &&
            error.code == PlannerFailureCode.unsupportedRequest) {
          declined = true;
          declinedBy = PlanSource.cloudModel;
        }
        placed.cloudPlanRejected(failure?.name ?? error.code.name);
        switch (failure) {
          case TaskFailureCode.unsupported:
            placed.placement.cloudPlansMissing = true;
          case TaskFailureCode.network ||
              TaskFailureCode.timeout ||
              TaskFailureCode.unavailable ||
              TaskFailureCode.auth ||
              TaskFailureCode.denied:
            cloudTurn.fail(failure!);
          default:
            break;
        }
      }
    }

    final model =
        placed == null || placed.phoneModelAllowed && placed.choice != null
        ? inference
        : null;
    final trained = trainedPrompt;
    final wholePlan = wholePlanPrompt;
    final usesAdapter = trained != null || wholePlan != null;
    // A photo without words leaves a trained Planner nothing to read.
    final readable = !usesAdapter || request.question.trim().isNotEmpty;
    if (!declined &&
        readable &&
        model != null &&
        (await localModel?.isInstalled() ?? true)) {
      final onMetrics = traceTurnTiming ? logPlannerTiming : null;
      final Planner planner = wholePlan != null
          ? WholePlanSlmPlanner(
              inference: model,
              prompt: wholePlan,
              onUnserved: (operations) =>
                  notCovered = {for (final spec in operations) _subject(spec)}
                      .toList(),
              onMetrics: onMetrics,
            )
          : trained != null
          ? TrainedOperationSlmPlanner(
              inference: model,
              prompt: trained,
              onUnserved: (choices) =>
                  notCovered = [for (final choice in choices) choice.name],
              onMetrics: onMetrics,
            )
          : TopicSlmPlanner(
              inference: model,
              topics: plannerTopicsFor(declaredOperationsFor(registrations)),
              onMetrics: onMetrics,
            );
      try {
        // The planner measures its deadline on the real clock.
        final proposal = await planner.propose(
          ask(planningEnd ?? DateTime.now().add(planningTimeout)),
        );
        final result = await validate(proposal);
        if (result.status != PlanValidationStatus.invalid) {
          return (
            result: result,
            source: PlanSource.languageModel,
            notCovered: notCovered,
            inputs: inputs,
          );
        }
        placed?.phonePlanFailed();
        // The keyword plan starts over, so nothing is known to be left out.
        notCovered = const [];
        if (kDebugMode && localModel != null) {
          debugPrint(
            'Local Planner validation: '
            '${result.issues.map((issue) => issue.code.name).join(', ')}',
          );
        }
      } on PlannerException catch (error) {
        if (error.code == PlannerFailureCode.cancelled) return null;
        if (kDebugMode && localModel != null) {
          debugPrint(
            'Local Planner fallback: ${error.code.name} '
            '(${error.inferenceFailureReason?.name ?? 'no inference failure'})',
          );
        }
        declined =
            usesAdapter && error.code == PlannerFailureCode.unsupportedRequest;
        if (!declined) placed?.phonePlanFailed();
        // Any other planner failure falls through to the keyword plan.
      }
    }

    if (declined &&
        request.photoReference != null &&
        _aboutDisease.hasMatch(request.question) &&
        !catalog.operations.any((spec) => _subject(spec) == 'disease')) {
      return (
        result: null,
        source: declinedBy,
        notCovered: notCovered.isEmpty ? const ['disease'] : notCovered,
        inputs: inputs,
      );
    }

    final proposal = fallbackProposal(
      registrations: registrations,
      catalog: catalog,
      question: request.question,
      locale: request.locale,
      inputs: inputs,
      useKeywords: !declined,
    );
    if (proposal == null && !declined) return null;
    return (
      result: proposal == null ? null : await validate(proposal),
      source: declined ? declinedBy : PlanSource.keywords,
      notCovered: notCovered,
      inputs: inputs,
    );
  }

  static String _date(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// See [lookUpNamedDisease]. If the guide cannot be read, [proposal] stays.
  Future<PlannerProposal> _withNamedDisease(
    PlannerProposal proposal,
    String question,
    OperationCatalog catalog,
    TurnInputs inputs,
  ) async {
    final check = namesDisease;
    if (check == null) return proposal;
    try {
      return await lookUpNamedDisease(
        proposal,
        catalog: catalog,
        inputs: inputs,
        question: question,
        namesDisease: check,
      );
    } on PortException catch (error) {
      debugPrint('Disease names not read: ${error.code.name}');
      return proposal;
    }
  }

  Future<AssistantAnswer> _execute(
    AssistantRequest request,
    ValidatedPlan plan,
    OperationCatalog catalog,
    TurnInputs inputs,
    PlanSource source,
    String? notCovered,
    void Function(List<AssistantTask> tasks)? onUpdate, {
    required bool cloudWanted,
    required CloudTurn? cloudTurn,
    required PlacedTurn? placed,
  }) async {
    // The executor measures deadlines on the real clock. [_clock] is for
    // what the answer says about time, such as the age of a forecast.
    final deadline = DateTime.now().add(turnTimeout);
    final access = cloud;
    final model = placed == null || placed.phoneModelAllowed ? inference : null;
    CloudFirstFinalizer? finalizer;
    PlacedFinalizer? placedFinalizer;
    ChosenSitesFinalizer? chosen;
    final sites = choosesSites ? request.sites : null;
    final phoneModel =
        sites != null &&
            answersQuestion &&
            (await localModel?.isInstalled() ?? true)
        ? model
        : null;
    CloudFirstFinalizer cloudFinalizer(WorkflowFinalizer otherwise) =>
        finalizer = CloudFirstFinalizer(
          phone: otherwise,
          client: _cloudFinalizer!,
          cloud: cloudTurn!,
          plan: plan,
          inputs: inputs,
          question: request.question.trim(),
          identities: _ids,
          answerLimit: access!.answerLimit,
          onLostLink: placed == null
              ? null
              : (until, cancellation) => placed.waitForLink(
                  TurnStep.synthesizer,
                  until,
                  cancellation,
                ),
          onFailure: placed?.cloudAnswerFailed,
        );
    var agents = cloudTurn?.extend(registrations) ?? registrations;
    if (placed != null) {
      agents = [for (final agent in agents) placedRegistration(agent, placed)];
    }
    final executor = buildWorkflowExecutor(
      registrations: agents,
      store: store,
      inputs: inputs,
      turn: plan.turn,
      deadline: deadline,
      locale: request.locale,
      observations: observations,
      readiness: cloudTurn == null
          ? readiness
          : (implementation) async => implementation.site == ExecutionSite.cloud
                ? cloudTurn.unready
                : await readiness?.call(implementation),
      identities: _ids,
      clock: _clock,
      retryDelay: retryDelay,
      inference: model,
      placementPolicy: placed == null ? null : CostTaskPlacementPolicy(placed),
      finalizerPrompts: finalizerPrompts,
      answeredQuestion: answersQuestion ? request.question : null,
      answeringPrompts: answeringPrompts,
      onRunnerError: onRunnerError,
      wrapFinalizer: placed != null
          ? (phone, gate) => placedFinalizer = PlacedFinalizer(
              turn: placed,
              phone: phone,
              gate: gate,
              plan: plan,
              question: request.question.trim(),
              inCloud: cloudTurn == null ? null : cloudFinalizer,
            )
          : cloudTurn == null
          ? null
          : (phone, _) => cloudFinalizer(phone),
      overEvidenceGate: sites == null
          ? null
          : (gate) => chosen = ChosenSitesFinalizer(
              sites: sites,
              evidenceGate: gate,
              question: request.question.trim(),
              plan: plan,
              inputs: inputs,
              identities: _ids,
              synthesizer: phoneModel == null
                  ? null
                  : LocalAnswerSynthesizer(
                      phoneModel,
                      prompts: answeringPrompts,
                    ),
              judge: phoneModel == null
                  ? null
                  : LocalAnswerJudge(phoneModel, prompts: answeringPrompts),
              client: cloudTurn == null ? null : _cloudFinalizer,
              cloud: cloudTurn,
              answerLimit: access?.answerLimit ?? cloudAnswerLimit,
            ),
    );
    _executor = executor;
    _activeTurnId = plan.turn.turnId;
    _activeRevision = plan.turn.revision;
    try {
      var report = await executor.start(
        StartTurnRequest(
          plan: plan,
          deadline: deadline,
          locale: request.locale,
          initialSnapshotSequence: 0,
          initialInputVersions: inputs.versions,
        ),
      );
      onUpdate?.call(_tasks(report.snapshot, plan, request.locale));
      // The executor does one pass per call and says whether more is to do.
      // While it waits (for a retry, or for an implementation to be ready) the
      // loop sleeps between passes. At the deadline the executor itself ends
      // the turn as timed out.
      while (report.status == WorkflowAdvanceStatus.progressed ||
          report.status == WorkflowAdvanceStatus.waiting) {
        if (report.status == WorkflowAdvanceStatus.waiting) {
          await Future<void>.delayed(pollInterval);
        }
        report = await executor.advance(plan, deadline, locale: request.locale);
        onUpdate?.call(_tasks(report.snapshot, plan, request.locale));
      }
      return _answer(
        report,
        plan,
        inputs,
        source,
        notCovered,
        request.locale,
        siteTest: chosen?.test,
        answeredBy: chosen?.test?.end == AnswerTestEnd.passed
            ? chosen!.sites.writer
            : !cloudWanted
            ? null
            : (placed == null
                      ? finalizer?.writtenBy
                      : placedFinalizer?.writtenBy) ??
                  (report.outcome?.finalText == null
                      ? null
                      : ExecutionSite.local),
      );
    } finally {
      _executor = null;
      _activeTurnId = null;
    }
  }

  AssistantAnswer _answer(
    WorkflowAdvanceReport report,
    ValidatedPlan plan,
    TurnInputs inputs,
    PlanSource source,
    String? notCovered,
    String locale, {
    ExecutionSite? answeredBy,
    AnswerTest? siteTest,
  }) {
    final outcome = report.outcome;
    final tasks = _tasks(report.snapshot, plan, locale);
    final text = outcome?.finalText;
    final reasons = [?outcome?.safeReason, ?notCovered];
    final reason = reasons.isEmpty ? null : reasons.join(' ');
    final status = switch (report.status) {
      WorkflowAdvanceStatus.completed =>
        notCovered == null ? AssistantStatus.answered : AssistantStatus.partial,
      WorkflowAdvanceStatus.partial => AssistantStatus.partial,
      WorkflowAdvanceStatus.needsInput => AssistantStatus.needsInput,
      WorkflowAdvanceStatus.abstained => AssistantStatus.abstained,
      WorkflowAdvanceStatus.timedOut => AssistantStatus.timedOut,
      WorkflowAdvanceStatus.cancelled => AssistantStatus.cancelled,
      // A turn still running at the deadline is reported as timed out.
      WorkflowAdvanceStatus.progressed ||
      WorkflowAdvanceStatus.waiting ||
      WorkflowAdvanceStatus.readyToFinalize => AssistantStatus.timedOut,
      WorkflowAdvanceStatus.failed => AssistantStatus.failed,
    };
    return AssistantAnswer(
      turnId: plan.turn.turnId,
      status: status,
      tasks: tasks,
      inputs: inputs,
      text: text,
      parts: AnswerParts.of(text, _draft(report.snapshot, locale)),
      notice: text == null ? (reason ?? '') : reason,
      planSource: source,
      answeredBy: answeredBy,
      siteTest: siteTest,
    );
  }

  /// The checked lines, as the finalizer writes them.
  Draft _draft(WorkflowSnapshot snapshot, String locale) =>
      TemplateSynthesizer(renderers: renderersFrom(registrations)).compose(
        snapshot: snapshot,
        gaps: const [],
        locale: locale,
        now: _clock().toUtc(),
      );

  /// The tasks as shown on screen. The lines under each task come from the
  /// same template writer the answer uses, so the two never disagree.
  List<AssistantTask> _tasks(
    WorkflowSnapshot snapshot,
    ValidatedPlan plan,
    String locale,
  ) {
    final operations = {
      for (final task in plan.tasks) task.id: task.operationId,
    };
    final language = languageOf(locale).language;
    final draft = _draft(snapshot, locale);
    return [
      for (final record in snapshot.tasks)
        () {
          final operation = operations[record.taskId];
          final result = snapshot.acceptedResults[record.taskId];
          return AssistantTask(
            id: record.taskId,
            operation: operation?.value ?? '',
            label: _label(operation, language),
            state: record.state,
            summary: _summary(record, result),
            site: cloud == null
                ? null
                : result?.correlation.site ?? record.activeAttempt?.site,
            findings: [
              for (final claim in draft.claims)
                if (claim.taskIds.length == 1 &&
                    claim.taskIds.single == record.taskId &&
                    claim.kind != ClaimKind.limitation)
                  draft.textOf(claim),
            ],
          );
        }(),
    ];
  }

  String _label(OperationId? operation, String language) {
    if (operation == null) return '';
    for (final registration in registrations) {
      if (registration.specs.any((spec) => spec.id == operation)) {
        return registration.roster[language]?.displayName ??
            registration.roster['en']?.displayName ??
            operation.value;
      }
    }
    return operation.value;
  }

  String _summary(TaskRecordSnapshot record, TaskOutcome? result) {
    final failure = result?.failure;
    return switch (record.state) {
      TaskState.succeeded => 'Done',
      TaskState.partial => 'Partly done: ${result?.gaps.join(', ') ?? ''}',
      TaskState.failed =>
        failure?.safeDetail ?? record.blockedReason ?? 'Failed',
      TaskState.waiting => record.blockedReason ?? 'Waiting',
      TaskState.running => 'Running',
      _ => record.state.name,
    };
  }
}
