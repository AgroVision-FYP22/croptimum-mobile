import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'value_codecs.dart';

typedef Json = Map<String, Object?>;

/// Turns the store's requests and snapshots into JSON and back.
///
/// Encoding is deterministic: the same object always gives the same text, so
/// a digest of an encoded snapshot can prove that a replay reproduced it.
/// Decoding throws [FormatException] or [TypeError] for damaged data.
class WorkflowCodec {
  WorkflowCodec(this.values);

  final ValueCodecs values;

  // ---- requests ----------------------------------------------------------

  Json startTurn(StartTurnRequest r) => {
    'plan': plan(r.plan),
    'deadline': time(r.deadline),
    'locale': r.locale,
    'initialSnapshotSequence': r.initialSnapshotSequence,
    'initialInputVersions': _versions(r.initialInputVersions),
  };

  StartTurnRequest readStartTurn(Json j) => StartTurnRequest(
    plan: readPlan(_obj(j['plan'])),
    deadline: readTime(_obj(j['deadline'])),
    locale: j['locale'] as String,
    initialSnapshotSequence: j['initialSnapshotSequence'] as int,
    initialInputVersions: _readVersions(_obj(j['initialInputVersions'])),
  );

  Json startRevision(StartRevisionRequest r) => {
    'nextTurn': startTurn(r.nextTurn),
    'expectedTurnId': r.expectedTurnId,
    'expectedPreviousRevision': r.expectedPreviousRevision,
    'currentInputVersions': _versions(r.currentInputVersions),
    'affectedTaskIds': r.affectedTaskIds.toList()..sort(),
    'reusableResults': {
      for (final e in r.reusableResults.entries) e.key: result(e.value),
    },
    'invalidatedResultReasons': r.invalidatedResultReasons,
  };

  StartRevisionRequest readStartRevision(Json j) => StartRevisionRequest(
    nextTurn: readStartTurn(_obj(j['nextTurn'])),
    expectedTurnId: j['expectedTurnId'] as String,
    expectedPreviousRevision: j['expectedPreviousRevision'] as int,
    currentInputVersions: _readVersions(_obj(j['currentInputVersions'])),
    affectedTaskIds: (j['affectedTaskIds'] as List).cast<String>().toSet(),
    reusableResults: {
      for (final e in _obj(j['reusableResults']).entries)
        e.key: readResult(_obj(e.value)),
    },
    invalidatedResultReasons: _obj(j['invalidatedResultReasons'])
        .cast<String, String>(),
  );

  Json claim(ClaimTaskAttemptRequest r) => {
    'expectedRevision': r.expectedRevision,
    'expectedSnapshotSequence': r.expectedSnapshotSequence,
    'correlation': correlation(r.correlation),
    'inputs': [for (final v in r.inputs) _version(v)],
  };

  ClaimTaskAttemptRequest readClaim(Json j) => ClaimTaskAttemptRequest(
    expectedRevision: j['expectedRevision'] as int,
    expectedSnapshotSequence: j['expectedSnapshotSequence'] as int,
    correlation: readCorrelation(_obj(j['correlation'])),
    inputs: [for (final v in j['inputs'] as List) _readVersion(_obj(v))],
  );

  Json defer(DeferTaskRequest r) => {
    'turnId': r.turnId,
    'expectedRevision': r.expectedRevision,
    'expectedSnapshotSequence': r.expectedSnapshotSequence,
    'taskId': r.taskId,
    'state': r.state.name,
    'reason': r.reason,
  };

  DeferTaskRequest readDefer(Json j) => DeferTaskRequest(
    turnId: j['turnId'] as String,
    expectedRevision: j['expectedRevision'] as int,
    expectedSnapshotSequence: j['expectedSnapshotSequence'] as int,
    taskId: j['taskId'] as String,
    state: TaskState.values.byName(j['state'] as String),
    reason: j['reason'] as String,
  );

  Json recordFailure(RecordTaskFailureRequest r) => {
    'expectedRevision': r.expectedRevision,
    'expectedSnapshotSequence': r.expectedSnapshotSequence,
    'correlation': correlation(r.correlation),
    'failure': failure(r.failure),
    'retryAt': r.retryAt == null ? null : time(r.retryAt!),
  };

  RecordTaskFailureRequest readRecordFailure(Json j) =>
      RecordTaskFailureRequest(
        expectedRevision: j['expectedRevision'] as int,
        expectedSnapshotSequence: j['expectedSnapshotSequence'] as int,
        correlation: readCorrelation(_obj(j['correlation'])),
        failure: readFailure(_obj(j['failure'])),
        retryAt: j['retryAt'] == null ? null : readTime(_obj(j['retryAt'])),
      );

  Json commit(CommitTaskResultRequest r) => {
    'expectedRevision': r.expectedRevision,
    'expectedSnapshotSequence': r.expectedSnapshotSequence,
    'result': result(r.result),
  };

  CommitTaskResultRequest readCommit(Json j) => CommitTaskResultRequest(
    expectedRevision: j['expectedRevision'] as int,
    expectedSnapshotSequence: j['expectedSnapshotSequence'] as int,
    result: readResult(_obj(j['result'])),
  );

  Json complete(CompleteTurnRequest r) => {
    'expectedRevision': r.expectedRevision,
    'expectedSnapshotSequence': r.expectedSnapshotSequence,
    'outcome': outcome(r.outcome),
  };

  CompleteTurnRequest readComplete(Json j) => CompleteTurnRequest(
    expectedRevision: j['expectedRevision'] as int,
    expectedSnapshotSequence: j['expectedSnapshotSequence'] as int,
    outcome: readOutcome(_obj(j['outcome'])),
  );

  Json cancel(CancelTurnRequest r) => {
    'turnId': r.turnId,
    'revision': r.revision,
  };

  CancelTurnRequest readCancel(Json j) => CancelTurnRequest(
    turnId: j['turnId'] as String,
    revision: j['revision'] as int,
  );

  // ---- responses and snapshots (encoded to verify a replay) --------------

  Json claimResponse(ClaimTaskAttemptResponse r) => {
    'status': r.status.name,
    'sequence': r.snapshotSequence,
    'reason': r.reason,
  };

  Json commitResponse(CommitTaskResultResponse r) => {
    'status': r.status.name,
    'sequence': r.snapshotSequence,
    'reason': r.reason,
  };

  Json completeResponse(CompleteTurnResponse r) => {
    'status': r.status.name,
    'sequence': r.snapshotSequence,
    'reason': r.reason,
  };

  Json snapshot(WorkflowSnapshot s) => {
    'turnId': s.turnId,
    'revision': s.revision,
    'sequence': s.sequence,
    'tasks': [for (final t in s.tasks) _record(t)],
    'acceptedResults': {
      for (final e in s.acceptedResults.entries) e.key: result(e.value),
    },
    'currentInputVersions': _versions(s.currentInputVersions),
    'outcome': s.outcome == null ? null : outcome(s.outcome!),
  };

  Json _record(TaskRecordSnapshot t) => {
    'taskId': t.taskId,
    'state': t.state.name,
    'dependencies': t.dependencies,
    'consumedInputs': [for (final v in t.consumedInputs) _version(v)],
    'attemptCount': t.attemptCount,
    'activeResultRevision': t.activeResultRevision,
    'activeAttempt': t.activeAttempt == null
        ? null
        : correlation(t.activeAttempt!),
    'blockedReason': t.blockedReason,
  };

  // ---- plan --------------------------------------------------------------

  Json plan(ValidatedPlan p) => {
    'turn': turn(p.turn),
    'catalogVersion': p.catalogVersion,
    'tasks': [for (final t in p.tasks) _task(t)],
  };

  ValidatedPlan readPlan(Json j) => ValidatedPlan(
    turn: readTurn(_obj(j['turn'])),
    catalogVersion: j['catalogVersion'] as int,
    tasks: [for (final t in j['tasks'] as List) _readTask(_obj(t))],
  );

  Json turn(ResolvedTurn t) => {
    'turnId': t.turnId,
    'revision': t.revision,
    'mode': t.mode.name,
    'coordinator': t.coordinator.name,
    'allowedSites': [for (final s in t.allowedSites) s.name]..sort(),
    'permissions': {
      'allowCloudDelegation': t.permissions.allowCloudDelegation,
      'shareLocation': t.permissions.shareLocation,
      'shareCropContext': t.permissions.shareCropContext,
      'shareImage': t.permissions.shareImage,
    },
    'policyVersion': t.policyVersion,
  };

  ResolvedTurn readTurn(Json j) {
    final p = _obj(j['permissions']);
    return ResolvedTurn(
      turnId: j['turnId'] as String,
      revision: j['revision'] as int,
      mode: ExecutionMode.values.byName(j['mode'] as String),
      coordinator: TurnCoordinator.values.byName(j['coordinator'] as String),
      allowedSites: {
        for (final s in j['allowedSites'] as List)
          ExecutionSite.values.byName(s as String),
      },
      permissions: ExecutionPermissions(
        allowCloudDelegation: p['allowCloudDelegation'] as bool,
        shareLocation: p['shareLocation'] as bool,
        shareCropContext: p['shareCropContext'] as bool,
        shareImage: p['shareImage'] as bool,
      ),
      policyVersion: j['policyVersion'] as String,
    );
  }

  Json _task(ValidatedTask t) => {
    'id': t.id,
    'operationId': t.operationId.value,
    'inputs': {
      for (final e in t.inputs.entries)
        e.key: {
          'sourceKind': e.value.sourceKind.name,
          'sourceId': e.value.sourceId,
          'valueType': e.value.valueType.value,
        },
    },
    'dependencies': t.dependencies,
    'optional': t.optional,
  };

  ValidatedTask _readTask(Json j) => ValidatedTask(
    id: j['id'] as String,
    operationId: OperationId(j['operationId'] as String),
    inputs: {
      for (final e in _obj(j['inputs']).entries)
        e.key: InputBinding(
          sourceKind: InputSourceKind.values.byName(
            _obj(e.value)['sourceKind'] as String,
          ),
          sourceId: _obj(e.value)['sourceId'] as String?,
          valueType: ValueType(_obj(e.value)['valueType'] as String),
        ),
    },
    dependencies: (j['dependencies'] as List).cast<String>(),
    optional: j['optional'] as bool,
  );

  // ---- tasks and results -------------------------------------------------

  Json correlation(TaskCorrelation c) => {
    'turnId': c.turnId,
    'revision': c.revision,
    'taskId': c.taskId,
    'invocationId': c.invocationId,
    'requestId': c.requestId,
    'attempt': c.attempt,
    'operationId': c.operationId.value,
    'implementationId': c.implementationId,
    'site': c.site.name,
    'inputDigest': c.inputDigest,
    'contractVersion': c.contractVersion,
    'policyVersion': c.policyVersion,
  };

  TaskCorrelation readCorrelation(Json j) => TaskCorrelation(
    turnId: j['turnId'] as String,
    revision: j['revision'] as int,
    taskId: j['taskId'] as String,
    invocationId: j['invocationId'] as String,
    requestId: j['requestId'] as String,
    attempt: j['attempt'] as int,
    operationId: OperationId(j['operationId'] as String),
    implementationId: j['implementationId'] as String,
    site: ExecutionSite.values.byName(j['site'] as String),
    inputDigest: j['inputDigest'] as String,
    contractVersion: j['contractVersion'] as int,
    policyVersion: j['policyVersion'] as String,
  );

  Json failure(TaskFailure f) => {
    'code': f.code.name,
    'retryable': f.retryable,
    'retryAfterUs': f.retryAfter?.inMicroseconds,
    'safeDetail': f.safeDetail,
  };

  TaskFailure readFailure(Json j) => TaskFailure(
    code: TaskFailureCode.values.byName(j['code'] as String),
    retryable: j['retryable'] as bool,
    retryAfter: j['retryAfterUs'] == null
        ? null
        : Duration(microseconds: j['retryAfterUs'] as int),
    safeDetail: j['safeDetail'] as String?,
  );

  Json result(TaskOutcome r) => {
    'correlation': correlation(r.correlation),
    'status': r.status.name,
    'payload': r.payload == null ? null : values.encode(r.payload!),
    // Written only when there are some, so older stored turns look the same.
    if (r.findings.isNotEmpty)
      'findings': [for (final f in r.findings) f.toJson()],
    'reads': [for (final v in r.reads) _version(v)],
    'evidence': [for (final e in r.evidence) _evidence(e)],
    'gaps': r.gaps,
    'failure': r.failure == null ? null : failure(r.failure!),
    'outputDigest': r.outputDigest,
    'producedAt': time(r.producedAt),
    'implementationVersion': r.implementationVersion,
  };

  TaskOutcome readResult(Json j) => TaskOutcome(
    correlation: readCorrelation(_obj(j['correlation'])),
    status: TaskResultStatus.values.byName(j['status'] as String),
    payload: j['payload'] == null ? null : values.decode(_obj(j['payload'])),
    findings: [
      for (final f in j['findings'] as List? ?? const [])
        Finding.fromJson(_obj(f)),
    ],
    reads: [for (final v in j['reads'] as List) _readVersion(_obj(v))],
    evidence: [for (final e in j['evidence'] as List) _readEvidence(_obj(e))],
    gaps: (j['gaps'] as List).cast<String>(),
    failure: j['failure'] == null ? null : readFailure(_obj(j['failure'])),
    outputDigest: j['outputDigest'] as String?,
    producedAt: readTime(_obj(j['producedAt'])),
    implementationVersion: j['implementationVersion'] as String,
  );

  Json _evidence(EvidenceReference e) => {
    'id': e.id,
    'version': e.version,
    'taskId': e.taskId,
    'sourceId': e.sourceId,
    'sourceVersion': e.sourceVersion,
    'kind': e.kind.name,
    'locator': e.locator,
    'sha256': e.sha256,
    'retrievedAt': time(e.retrievedAt),
    'freshness': e.freshness.name,
    'issuedAt': e.issuedAt == null ? null : time(e.issuedAt!),
    'validFrom': e.validFrom == null ? null : time(e.validFrom!),
    'validUntil': e.validUntil == null ? null : time(e.validUntil!),
    'region': e.region,
    'unit': e.unit,
    'uncertainty': e.uncertainty,
    'extract': ?e.extract,
  };

  EvidenceReference _readEvidence(Json j) => EvidenceReference(
    id: j['id'] as String,
    version: j['version'] as int,
    taskId: j['taskId'] as String?,
    sourceId: j['sourceId'] as String,
    sourceVersion: j['sourceVersion'] as String,
    kind: EvidenceKind.values.byName(j['kind'] as String),
    locator: j['locator'] as String,
    sha256: j['sha256'] as String?,
    retrievedAt: readTime(_obj(j['retrievedAt'])),
    freshness: Freshness.values.byName(j['freshness'] as String),
    issuedAt: j['issuedAt'] == null ? null : readTime(_obj(j['issuedAt'])),
    validFrom: j['validFrom'] == null ? null : readTime(_obj(j['validFrom'])),
    validUntil: j['validUntil'] == null
        ? null
        : readTime(_obj(j['validUntil'])),
    region: j['region'] as String?,
    unit: j['unit'] as String?,
    uncertainty: j['uncertainty'] as String?,
    extract: j['extract'] as String?,
  );

  Json outcome(TurnOutcome o) => {
    'turnId': o.turnId,
    'revision': o.revision,
    'status': o.status.name,
    'finalText': o.finalText,
    'safeReason': o.safeReason,
  };

  TurnOutcome readOutcome(Json j) => TurnOutcome(
    turnId: j['turnId'] as String,
    revision: j['revision'] as int,
    status: TurnOutcomeStatus.values.byName(j['status'] as String),
    finalText: j['finalText'] as String?,
    safeReason: j['safeReason'] as String?,
  );

  // ---- small values ------------------------------------------------------

  /// A time with its zone kind kept, so a replayed time compares equal.
  Json time(DateTime t) => {'us': t.microsecondsSinceEpoch, 'utc': t.isUtc};

  DateTime readTime(Json j) => DateTime.fromMicrosecondsSinceEpoch(
    j['us'] as int,
    isUtc: j['utc'] as bool,
  );

  Json _version(ConsumedInputVersion v) => {
    'key': v.key,
    'version': v.version,
    'digest': v.digest,
  };

  ConsumedInputVersion _readVersion(Json j) => ConsumedInputVersion(
    key: j['key'] as String,
    version: j['version'] as int,
    digest: j['digest'] as String,
  );

  Json _versions(Map<String, ConsumedInputVersion> m) => {
    for (final e in m.entries) e.key: _version(e.value),
  };

  Map<String, ConsumedInputVersion> _readVersions(Json j) => {
    for (final e in j.entries) e.key: _readVersion(_obj(e.value)),
  };

  Json _obj(Object? value) => (value as Map).cast<String, Object?>();
}
