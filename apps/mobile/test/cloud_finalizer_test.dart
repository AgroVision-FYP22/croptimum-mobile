import 'dart:async';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/cloud_finalizer.dart';
import 'package:croptimum_mobile/app/cloud_tasks.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/cloud_fixtures.dart';

/// What a whole turn does not show about the cloud writing the answer.
void main() {
  Future<CloudTurn> after(String code) async {
    final server = FakeCloud()..onFinalize = (call) => cannotWrite(call, code);
    final turn = CloudTurn(runner: _NoRunner(), signedIn: () => true);
    final finalizer = _finalizer(server, turn);

    final proposal = await _write(finalizer);

    expect(server.finalizations, hasLength(1));
    expect(proposal.finalText, 'Written on the phone.');
    expect(finalizer.writtenBy, ExecutionSite.local);
    return turn;
  }

  test('results that do not go together leave the cloud usable', () async {
    expect((await after('incompatible')).unready, isNull);
  });

  test('a source is added only when the answer does not name it', () async {
    Future<String?> shown(String text) async {
      final server = FakeCloud()
        ..onFinalize = (call) => writes(
          call,
          text,
          citations: const [
            {'subject': 'Mancozeb', 'source': 'DOA 2019', 'page': 50},
          ],
        );
      final proposal = await _write(
        _finalizer(
          server,
          CloudTurn(runner: _NoRunner(), signedIn: () => true),
        ),
      );
      return proposal.finalText;
    }

    const named = 'Use it.\n\nSource: DOA 2019, p. 50';
    expect(await shown(named), named);
    expect(await shown('Use it.'), named);
    expect(
      await shown('See DOA 2019, p. 5.'),
      'See DOA 2019, p. 5.\n\nSource: DOA 2019, p. 50',
    );
  });

  test('any other failure does not', () async {
    expect((await after('unavailable')).unready, isNotNull);
  });
}

CloudFirstFinalizer _finalizer(FakeCloud server, CloudTurn turn) =>
    CloudFirstFinalizer(
      phone: _Phone(),
      client: CloudFinalizationClient(
        transport: server.send,
        baseAddress: Uri.parse(cloudAddress),
        tokens: _Token(),
        codecs: const [],
      ),
      cloud: turn,
      plan: _plan,
      inputs: TurnInputs(values: const {}, versions: const {}),
      question: 'Will it rain?',
      identities: RandomIdentityGenerator(),
    );

Future<FinalizationProposal> _write(CloudFirstFinalizer finalizer) =>
    finalizer.synthesizeAndJudge(
      snapshot: _snapshot,
      gaps: const [],
      locale: 'en-LK',
      deadline: DateTime.now().add(const Duration(minutes: 2)),
      cancellation: Completer<void>().future,
    );

final _plan = ValidatedPlan(
  turn: ResolvedTurn(
    turnId: 'turn-1',
    revision: 1,
    mode: ExecutionMode.hybrid,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local, ExecutionSite.cloud},
    permissions: const ExecutionPermissions(allowCloudDelegation: true),
    policyVersion: 'p1',
  ),
  catalogVersion: 1,
  tasks: [
    ValidatedTask(
      id: 't1',
      operationId: const OperationId('disease.lookup'),
      inputs: const {},
      dependencies: const [],
      optional: false,
    ),
  ],
);

final _snapshot = WorkflowSnapshot(
  turnId: 'turn-1',
  revision: 1,
  sequence: 1,
  tasks: [
    TaskRecordSnapshot(
      taskId: 't1',
      state: TaskState.succeeded,
      dependencies: const [],
      consumedInputs: const [],
    ),
  ],
  acceptedResults: {
    't1': TaskOutcome(
      correlation: TaskCorrelation(
        turnId: 'turn-1',
        revision: 1,
        taskId: 't1',
        invocationId: 'inv-1',
        requestId: 'req-1',
        attempt: 1,
        operationId: const OperationId('disease.lookup'),
        implementationId: 'disease.lookup.cloud',
        site: ExecutionSite.cloud,
        inputDigest: 'digest',
        contractVersion: 1,
        policyVersion: 'p1',
      ),
      status: TaskResultStatus.succeeded,
      findings: [
        Finding(
          id: 'F1',
          kind: 'control',
          subject: 'early blight',
          text: 'Remove the lower leaves.',
          evidenceIds: const ['E1'],
        ),
      ],
      evidence: [
        EvidenceReference(
          id: 'E1',
          sourceId: 'guide',
          sourceVersion: '1',
          kind: EvidenceKind.document,
          locator: 'page',
          retrievedAt: DateTime.utc(2026),
          freshness: Freshness.unknown,
        ),
      ],
      outputDigest: 'digest',
      producedAt: DateTime.utc(2026),
      implementationVersion: 'edge-1',
    ),
  },
);

class _Phone implements WorkflowFinalizer {
  @override
  Future<FinalizationProposal> synthesizeAndJudge({
    required WorkflowSnapshot snapshot,
    required List<SettledGap> gaps,
    required String locale,
    required DateTime deadline,
    required Future<void> cancellation,
  }) async => FinalizationProposal(
    decision: JudgeDecision.pass,
    finalText: 'Written on the phone.',
  );
}

class _NoRunner implements TaskRunner {
  @override
  Future<TaskOutcome> run(TaskInvocation request) => throw StateError('unused');
}

class _Token implements AccessTokenSource {
  @override
  Future<String?> accessToken() async => 'fake-access';

  @override
  Future<String?> refreshAfterRejection(String rejected) async => null;
}
