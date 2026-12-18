import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The turn used throughout the durable-store tests: weather, then soil which
/// needs the forecast, and an independent disease lookup.
ValidatedPlan plan(int revision) {
  final turn = ResolvedTurn(
    turnId: 'turn-1',
    revision: revision,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: 'policy-1',
  );
  InputBinding fromTurn(String key, String type) => InputBinding(
    sourceKind: InputSourceKind.turnInput,
    sourceId: key,
    valueType: ValueType(type),
  );
  return ValidatedPlan(
    turn: turn,
    catalogVersion: 1,
    tasks: [
      ValidatedTask(
        id: 'weather',
        operationId: const OperationId('weather.forecast'),
        inputs: {'date': fromTurn('date', 'Date')},
        dependencies: const [],
        optional: false,
      ),
      ValidatedTask(
        id: 'soil',
        operationId: const OperationId('soil.assess'),
        inputs: {
          'crop': fromTurn('crop', 'Crop'),
          'forecast': InputBinding(
            sourceKind: InputSourceKind.taskOutput,
            sourceId: 'weather',
            valueType: ValueType('Forecast'),
          ),
        },
        dependencies: const ['weather'],
        optional: false,
      ),
      ValidatedTask(
        id: 'disease',
        operationId: const OperationId('disease.lookup'),
        inputs: {
          'crop': fromTurn('crop', 'Crop'),
          'topic': fromTurn('topic', 'Topic'),
        },
        dependencies: const [],
        optional: false,
      ),
    ],
  );
}

Map<String, ConsumedInputVersion> turnVersions() => const {
  'date': ConsumedInputVersion(key: 'date', version: 1, digest: 'date-v1'),
  'crop': ConsumedInputVersion(key: 'crop', version: 1, digest: 'crop-v1'),
  'topic': ConsumedInputVersion(key: 'topic', version: 1, digest: 'topic-v1'),
};

/// The forecast every weather result carries, with a sensor reading.
final forecastFixture = WeatherForecast(
  date: '2026-12-19',
  utcOffsetSeconds: 19800,
  rainTenthsMm: 32,
  minTenthsC: 230,
  maxTenthsC: 304,
  observation: WeatherObservation(
    stationId: 'field-7',
    observedAt: DateTime.utc(2026, 12, 18, 11, 55),
    temperatureTenthsC: 281,
    humidityPercent: 74,
  ),
);

/// The output digest the store records for each task's result. A result's
/// declared digest is what later tasks must read.
String outputDigestOf(String taskId) => taskId == 'weather'
    ? canonicalDigest(forecastFixture.toCanonical())
    : 'sha256:$taskId';

ConsumedInputVersion outputVersion(String taskId) => ConsumedInputVersion(
  key: taskOutputVersionKey(taskId),
  version: 1,
  digest: outputDigestOf(taskId),
);

/// A deadline in local time with microseconds, to prove they survive storage.
final deadline = DateTime(2026, 12, 20, 9, 30, 15, 123, 456);

StartTurnRequest startRequest(
  ValidatedPlan forPlan, {
  Map<String, ConsumedInputVersion>? versions,
  String turnId = 'turn-1',
}) => StartTurnRequest(
  plan: turnId == 'turn-1' ? forPlan : _renamed(forPlan, turnId),
  deadline: deadline,
  locale: 'si-LK',
  initialSnapshotSequence: 0,
  initialInputVersions: versions ?? turnVersions(),
);

ValidatedPlan _renamed(ValidatedPlan source, String turnId) => ValidatedPlan(
  turn: ResolvedTurn(
    turnId: turnId,
    revision: source.turn.revision,
    mode: source.turn.mode,
    coordinator: source.turn.coordinator,
    allowedSites: source.turn.allowedSites,
    permissions: source.turn.permissions,
    policyVersion: source.turn.policyVersion,
  ),
  catalogVersion: source.catalogVersion,
  tasks: source.tasks,
);

TaskCorrelation correlation(
  ValidatedPlan forPlan,
  String taskId, {
  int attempt = 1,
}) => TaskCorrelation(
  turnId: forPlan.turn.turnId,
  revision: forPlan.turn.revision,
  taskId: taskId,
  invocationId: '$taskId-invocation-$attempt',
  requestId: '$taskId-request-$attempt',
  attempt: attempt,
  operationId: forPlan.tasks.firstWhere((t) => t.id == taskId).operationId,
  implementationId: 'local-worker',
  site: ExecutionSite.local,
  inputDigest: 'inputs-$taskId-$attempt',
  contractVersion: 1,
  policyVersion: forPlan.turn.policyVersion,
);

ClaimTaskAttemptRequest claim(
  ValidatedPlan forPlan,
  String taskId, {
  int attempt = 1,
  required int sequence,
  required List<ConsumedInputVersion> reads,
}) => ClaimTaskAttemptRequest(
  expectedRevision: forPlan.turn.revision,
  expectedSnapshotSequence: sequence,
  correlation: correlation(forPlan, taskId, attempt: attempt),
  inputs: reads,
);

/// A weather result with a real forecast, a sensor reading and evidence.
///
/// A [partial] result carries a gap. The dependency engine does not let a
/// partial result unblock a task that needs it, so a full turn uses a complete
/// one.
TaskResult weatherResult(
  ValidatedPlan forPlan, {
  required List<ConsumedInputVersion> reads,
  int attempt = 1,
  bool partial = false,
}) {
  final forecast = forecastFixture;
  return TaskResult(
    correlation: correlation(forPlan, 'weather', attempt: attempt),
    status: partial ? TaskResultStatus.partial : TaskResultStatus.succeeded,
    payload: TypedValue(type: forecastValueType, value: forecast),
    reads: reads,
    evidence: [
      EvidenceReference(
        id: 'E1',
        version: 1,
        taskId: 'weather',
        sourceId: 'open-meteo',
        sourceVersion: 'ecmwf_ifs025',
        kind: EvidenceKind.forecast,
        locator: 'daily/2026-12-19',
        sha256: 'a1' * 32,
        retrievedAt: DateTime.utc(2026, 12, 18, 12),
        freshness: EvidenceFreshness.current,
        issuedAt: DateTime.utc(2026, 12, 18, 9),
        validFrom: DateTime.utc(2026, 12, 18, 18, 30),
        validUntil: DateTime.utc(2026, 12, 19, 18, 30),
        region: '7.0,80.0',
        uncertainty: 'grid_cell',
      ),
    ],
    gaps: partial ? const ['temperature_not_reported'] : const [],
    outputDigest: outputDigestOf('weather'),
    producedAt: DateTime.utc(2026, 12, 18, 12, 0, 1),
    implementationVersion: 'weather-1',
  );
}

TaskResult adviceResult(
  ValidatedPlan forPlan,
  String taskId, {
  required List<ConsumedInputVersion> reads,
}) => TaskResult(
  correlation: correlation(forPlan, taskId),
  status: TaskResultStatus.succeeded,
  payload: TypedValue(type: const ValueType('Advice'), value: 'value-$taskId'),
  reads: reads,
  outputDigest: outputDigestOf(taskId),
  producedAt: DateTime.utc(2026, 12, 18),
  implementationVersion: 'test-1',
);

/// Sinhala text, from code points so no editor can alter it.
final sinhalaAnswer = String.fromCharCodes(const [
  0x0DAD, 0x0D9A, 0x0DCA, 0x0D9A, 0x0DCF, 0x0DBD, 0x0DD2, //
  0x20, 0x0D9A, 0x0DDA,
]);

/// Runs a whole turn and returns every response, encoded, so two stores can be
/// compared.
Future<List<String>> runTurn(
  WorkflowStateStore store,
  WorkflowCodec codec, {
  bool complete = true,
}) async {
  final p = plan(1);
  final v = turnVersions();
  final seen = <String>[];
  String snap(WorkflowSnapshot s) => codec.snapshot(s).toString();

  seen.add(snap(await store.start(startRequest(p))));
  var seq = 0;

  Future<void> run(
    String task,
    List<ConsumedInputVersion> reads,
    TaskResult r,
  ) async {
    final claimed = await store.claimTaskAttempt(
      claim(p, task, sequence: seq, reads: reads),
    );
    seen.add(codec.claimResponse(claimed).toString());
    seq = claimed.snapshotSequence;
    final committed = await store.commitTaskResult(
      CommitTaskResultRequest(
        expectedRevision: 1,
        expectedSnapshotSequence: seq,
        result: r,
      ),
    );
    seen.add(codec.commitResponse(committed).toString());
    seq = committed.snapshotSequence;
  }

  final weatherReads = [v['date']!];
  await run('weather', weatherReads, weatherResult(p, reads: weatherReads));
  final diseaseReads = [v['crop']!, v['topic']!];
  await run(
    'disease',
    diseaseReads,
    adviceResult(p, 'disease', reads: diseaseReads),
  );
  final soilReads = [v['crop']!, outputVersion('weather')];
  await run('soil', soilReads, adviceResult(p, 'soil', reads: soilReads));

  if (complete) {
    final done = await store.completeTurn(
      CompleteTurnRequest(
        expectedRevision: 1,
        expectedSnapshotSequence: seq,
        outcome: TurnOutcome(
          turnId: 'turn-1',
          revision: 1,
          status: TurnOutcomeStatus.completed,
          finalText: sinhalaAnswer,
        ),
      ),
    );
    seen.add(codec.completeResponse(done).toString());
  }
  seen.add(snap(await store.readSnapshot('turn-1', 1)));
  return seen;
}
