import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';

import '../support/weather_support.dart';

PestEvidence blackCutwormEvidence({int passages = 1}) => PestEvidence(
  classId: 18,
  label: 'black cutworm',
  document: 'black_cutworm_profile',
  packVersion: 'pest-pack-1',
  retrievedAt: DateTime.utc(2026, 12, 1),
  passages: [
    for (var i = 0; i < passages; i++)
      PestPassage(
        id: i + 1,
        section: 'damage',
        text: 'Larvae can clip young seedlings near the soil surface.',
      ),
  ],
);

const cutworm = PestCandidate(
  id: 18,
  label: 'black cutworm',
  groupOnly: false,
  score: 0.9123456789,
);
const aphid = PestCandidate(
  id: 3,
  label: 'aphids',
  groupOnly: true,
  score: 0.31,
);
const mite = PestCandidate(
  id: 5,
  label: 'red mite',
  groupOnly: false,
  score: 0.22,
);

class FakeVision implements PestVision {
  FakeVision(this.result);

  PestVisionResult result;
  int calls = 0;

  @override
  Future<PestVisionResult> classify(PestPhoto photo) async {
    calls++;
    return result;
  }
}

class FakeKnowledge implements PestKnowledge {
  FakeKnowledge({
    this.byClassResult,
    this.byNameResult = const PestNamedEvidence(nameFound: false),
    this.failure,
  });

  PestEvidence? byClassResult;
  PestNamedEvidence byNameResult;
  PestKnowledgeFailure? failure;

  @override
  Future<PestEvidence?> byClass(int classId, String question) async {
    if (failure != null) throw failure!;
    return byClassResult;
  }

  @override
  Future<PestNamedEvidence> byName(String name, String question) async {
    if (failure != null) throw failure!;
    return byNameResult;
  }
}

PestVisionResult confident() => PestVisionResult.scored(
  candidates: [cutworm, aphid],
  closestClassId: 18,
  similarity: .8,
  agreement: 8,
);

PestVisionResult unsure() => PestVisionResult.scored(
  candidates: [
    const PestCandidate(id: 3, label: 'aphids', groupOnly: true, score: .4),
    mite,
    cutworm,
    aphid,
  ],
  closestClassId: 3,
  similarity: .8,
  agreement: 8,
);

PestVisionResult farFromAnything() => PestVisionResult.scored(
  candidates: [cutworm],
  closestClassId: 18,
  similarity: .1,
  agreement: 8,
);

PestAgent agentWith(PestVisionResult vision, FakeKnowledge knowledge) =>
    PestAgent(FakeVision(vision), knowledge);

/// A pest task request. Inputs not given are left out.
TaskRequest pestRequest(
  String operation, {
  Map<String, TypedValue>? inputs,
  DateTime? deadline,
  Future<void>? cancellation,
}) {
  final base = weatherRequest();
  return TaskRequest(
    correlation: TaskCorrelation(
      turnId: 'turn-1',
      revision: 1,
      taskId: 't2',
      invocationId: 'invocation-2',
      requestId: 'request-2',
      attempt: 1,
      operationId: OperationId(operation),
      implementationId: operation == 'pest.identify'
          ? pestIdentifyImplementationId
          : pestLookupImplementationId,
      site: ExecutionSite.local,
      inputDigest: 'digest-2',
      contractVersion: 1,
      policyVersion: 'policy-1',
    ),
    inputs: inputs ?? const {},
    reads: const [
      ConsumedInputVersion(key: 'photo', version: 1, digest: 'photo-1'),
    ],
    deadline: deadline ?? base.deadline,
    locale: 'en-LK',
    cancellation: cancellation ?? Completer<void>().future,
  );
}

TaskRequest identifyRequest({
  String photo = '/photos/leaf.jpg',
  String? question,
}) => pestRequest(
  'pest.identify',
  inputs: {
    'photo': TypedValue(type: photoValueType, value: photo),
    if (question != null)
      'question': TypedValue(type: questionValueType, value: question),
  },
);

TaskRequest lookupRequest({String name = 'black cutworm'}) => pestRequest(
  'pest.lookup',
  inputs: {'name': TypedValue(type: pestNameValueType, value: name)},
);
