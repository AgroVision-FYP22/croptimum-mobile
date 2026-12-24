import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'pest_agent.dart';
import 'pest_finding.dart';

/// Evidence IDs inside one pest result.
const pestModelEvidenceId = 'E1';
const pestDocumentEvidenceId = 'E2';

/// How long a photo identification counts as current: it describes the photo
/// as it is now.
const pestModelValidity = Duration(hours: 24);

const pestImplementationVersion = 'pest-1';

/// Runs `pest.identify` and `pest.lookup` through the existing [PestAgent] and
/// converts its [PestResult] into the executor's [TaskOutcome].
///
/// The agent is not changed. Nothing here uses a language model.
class PestTaskRunner implements TaskRunner {
  PestTaskRunner({
    required this._agent,
    DateTime Function()? clock,
    this.policy = const FreshnessPolicy(),
  }) : _clock = clock ?? DateTime.now;

  final PestAgent _agent;
  final DateTime Function() _clock;
  final FreshnessPolicy policy;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final operation = request.correlation.operationId;
    if (operation != pestIdentifyOperation &&
        operation != pestLookupOperation) {
      return _failed(request, TaskFailureCode.unsupported, 'Not a pest task.');
    }
    if (!request.deadline.isAfter(_clock().toUtc())) {
      return _failed(request, TaskFailureCode.timeout, 'The deadline passed.');
    }
    final question = _shorten(
      _text(request, 'question', questionValueType) ?? '',
    );

    final Future<PestResult> pending;
    if (operation == pestIdentifyOperation) {
      final photo = _text(request, 'photo', photoValueType);
      if (photo == null || photo.isEmpty) {
        return _failed(
          request,
          TaskFailureCode.invalidInput,
          'A photo is needed.',
        );
      }
      pending = _agent.identify(
        PestIdentifyRequest(photo: PestPhoto(photo), question: question),
      );
    } else {
      final name = _text(request, 'name', pestNameValueType);
      if (name == null || name.trim().isEmpty) {
        return _failed(
          request,
          TaskFailureCode.invalidInput,
          'A pest name is needed.',
        );
      }
      pending = _agent.lookup(
        PestLookupRequest(name: name, question: question),
      );
    }

    final PestResult result;
    try {
      result = await Future.any<PestResult>([
        pending,
        request.cancellation.then<PestResult>((_) => throw const _Cancelled()),
      ]);
    } on _Cancelled {
      return _failed(
        request,
        TaskFailureCode.cancelled,
        'Cancelled.',
        status: TaskResultStatus.cancelled,
      );
    }
    return _convert(request, result);
  }

  TaskOutcome _convert(TaskInvocation request, PestResult result) {
    switch (result.status) {
      case PestStatus.unsuitablePhoto:
        return _failed(
          request,
          TaskFailureCode.invalidInput,
          'The photo is not suitable for identifying a pest.',
        );
      case PestStatus.invalidInput:
        return _failed(
          request,
          TaskFailureCode.invalidInput,
          'The request was not valid.',
        );
      case PestStatus.unavailable:
        return _failed(
          request,
          TaskFailureCode.unavailable,
          'Pest identification is not available.',
          gaps: const [gapPestUnavailable],
        );
      case PestStatus.failed:
        return _failed(
          request,
          TaskFailureCode.badResult,
          'The pest agent could not finish.',
        );
      case PestStatus.identified:
      case PestStatus.guidance:
      case PestStatus.uncertain:
      case PestStatus.noCloseMatch:
      case PestStatus.evidenceMissing:
      // The farmer named a pest the pack does not have. That is an answer:
      // there is no guidance for it.
      case PestStatus.nameNotFound:
        break;
    }

    final finding = PestFinding(result);
    final now = _clock().toUtc();
    final gaps = <String>{
      if (result.status == PestStatus.uncertain) gapPestUncertain,
      if (result.status == PestStatus.noCloseMatch) gapPestNoCloseMatch,
      if (result.status == PestStatus.evidenceMissing ||
          result.status == PestStatus.nameNotFound ||
          result.evidenceGap != null)
        gapPestEvidenceMissing,
    }.toList();
    final taskId = request.correlation.taskId;
    return TaskOutcome(
      correlation: request.correlation,
      status: gaps.isEmpty
          ? TaskResultStatus.succeeded
          : TaskResultStatus.partial,
      payload: TypedValue(type: pestFindingValueType, value: finding),
      reads: request.reads,
      evidence: [
        if (_hasModelEvidence(finding)) _modelEvidence(taskId, finding, now),
        if (result.evidence != null)
          _documentEvidence(taskId, result.evidence!, now),
      ],
      gaps: gaps,
      outputDigest: canonicalDigest(finding.toCanonical()),
      producedAt: now,
      implementationVersion: pestImplementationVersion,
    );
  }

  /// A photo identification rests on the classifier's own output.
  bool _hasModelEvidence(PestFinding finding) =>
      finding.candidates.isNotEmpty &&
      (finding.status == PestStatus.identified ||
          finding.status == PestStatus.uncertain);

  EvidenceReference _modelEvidence(
    String taskId,
    PestFinding finding,
    DateTime now,
  ) {
    EvidenceReference build(Freshness freshness) => EvidenceReference(
      id: pestModelEvidenceId,
      version: 1,
      taskId: taskId,
      sourceId: 'pest-classifier',
      sourceVersion: '1',
      kind: EvidenceKind.model,
      locator: 'photo',
      sha256: canonicalDigest({
        'candidates': finding.toCanonical()['candidates'],
      }),
      retrievedAt: now,
      issuedAt: now,
      validFrom: now,
      validUntil: now.add(pestModelValidity),
      // A ranking from a photo, not a calibrated probability.
      uncertainty: 'uncalibrated_score',
      freshness: freshness,
    );
    return build(policy.assess(build(Freshness.unknown), now: now));
  }

  EvidenceReference _documentEvidence(
    String taskId,
    PestEvidence source,
    DateTime now,
  ) {
    EvidenceReference build(Freshness freshness) => EvidenceReference(
      id: pestDocumentEvidenceId,
      version: 1,
      taskId: taskId,
      sourceId: source.document,
      sourceVersion: source.packVersion,
      kind: EvidenceKind.document,
      locator: 'class/${source.classId}',
      sha256: canonicalDigest({
        'classId': source.classId,
        'document': source.document,
        'passages': [
          for (final p in source.passages)
            {'id': p.id, 'section': p.section, 'text': p.text},
        ],
      }),
      retrievedAt: source.retrievedAt.toUtc(),
      freshness: freshness,
    );
    return build(policy.assess(build(Freshness.unknown), now: now));
  }

  /// The question only ranks the passages, so a long message loses its end
  /// instead of its answer.
  static String _shorten(String question) {
    if (question.length <= PestAgent.maxQuestionLength) return question;
    final cut = question.substring(0, PestAgent.maxQuestionLength);
    final space = cut.lastIndexOf(' ');
    return space > 0 ? cut.substring(0, space) : cut;
  }

  String? _text(TaskInvocation request, String port, ValueType type) {
    final input = request.inputs[port];
    if (input == null || input.type != type) return null;
    final value = input.value;
    return value is String ? value : null;
  }

  TaskOutcome _failed(
    TaskInvocation request,
    TaskFailureCode code,
    String detail, {
    List<String> gaps = const [],
    TaskResultStatus status = TaskResultStatus.failed,
  }) => TaskOutcome(
    correlation: request.correlation,
    status: status,
    reads: request.reads,
    gaps: gaps,
    failure: TaskFailure(
      code: code,
      retryable: code == TaskFailureCode.unavailable,
      safeDetail: detail,
    ),
    producedAt: _clock().toUtc(),
    implementationVersion: pestImplementationVersion,
  );
}

class _Cancelled implements Exception {
  const _Cancelled();
}
