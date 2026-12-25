import 'dart:async';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../pest/pest_finding.dart' show photoValueType, questionValueType;
import 'disease_finding.dart';
import 'disease_gaps.dart';
import 'disease_identify_worker.dart';
import 'disease_lookup_worker.dart';
import 'disease_port_rules.dart';
import 'disease_question.dart';
import 'disease_services.dart';
import 'disease_treatments.dart';
import 'excerpt.dart';

/// How long a photo result counts as current: it describes the leaf as it is
/// now.
const diseaseModelValidity = Duration(hours: 24);

/// The longest passage a disease answer quotes, in characters. No passage of the
/// guide is this long (the longest has 697), so none is cut; it only stops a
/// faulty pack from filling the answer.
const diseaseMaxPassageLength = 1000;

const diseaseImplementationVersion = 'disease-2';

/// Runs `disease.identify` and `disease.lookup` through the existing workers
/// and converts their [TaskResult] into the executor's [TaskOutcome].
///
/// The workers keep their rules: the gate decides whether a photo supports one
/// disease, and every passage is checked against what was asked for. This class
/// adds what the turn needs around them: the crop and disease named in plain
/// words, the photo as a file, and the names and sources to show. Nothing here
/// uses a language model, and all advice is text copied from the pack.
///
/// Products and doses are added only when the question asks for a treatment and
/// one disease is settled.
class DiseaseTaskRunner implements TaskRunner {
  DiseaseTaskRunner({
    required this._services,
    DateTime Function()? clock,
    this.policy = const FreshnessPolicy(),
  }) : _now = clock ?? DateTime.now;

  final DiseaseServices _services;
  final DateTime Function() _now;
  final FreshnessPolicy policy;

  @override
  Future<TaskOutcome> run(TaskInvocation request) async {
    final operation = request.correlation.operationId;
    if (operation != diseaseIdentifyOperation &&
        operation != diseaseLookupOperation) {
      return _failed(
        request,
        TaskFailureCode.unsupported,
        'Not a disease task.',
      );
    }
    final budget = request.deadline.difference(_now());
    if (budget <= Duration.zero) {
      return _failed(request, TaskFailureCode.timeout, 'The deadline passed.');
    }
    final crop = _text(request, 'crop', cropValueType)?.trim() ?? '';
    if (crop.isEmpty) {
      return _failed(
        request,
        TaskFailureCode.invalidInput,
        'A crop is needed.',
      );
    }

    final clock = _TurnClock(_now);
    final cancellation = CancellationSource();
    final cancelled = request.cancellation.then<TaskOutcome>((_) {
      cancellation.cancel();
      return _cancelled(request);
    });
    final context = ExecutionContext(
      deadline: Deadline.after(budget, clock),
      cancellation: cancellation.token,
      clock: clock,
    );
    // The workers notice a cancellation only between two steps; the turn does
    // not wait for that.
    return Future.any([
      _guarded(
        request,
        () => operation == diseaseIdentifyOperation
            ? _identify(request, crop, context)
            : _lookup(request, crop, context),
      ),
      cancelled,
    ]);
  }

  Future<TaskOutcome> _guarded(
    TaskInvocation request,
    Future<TaskOutcome> Function() work,
  ) async {
    try {
      return await work();
    } on PortException catch (error) {
      return _stopped(request, taskErrorCodeFor(error.code));
    } on Object catch (error, stack) {
      _services.diagnostics.report(
        DiagnosticEntry(
          component: request.correlation.implementationId,
          event: 'unexpected_exception',
          requestId: request.correlation.requestId,
          errorType: error.runtimeType.toString(),
          stackTrace: stack,
        ),
      );
      return _stopped(request, TaskErrorCode.interrupted);
    }
  }

  Future<TaskOutcome> _identify(
    TaskInvocation request,
    String cropName,
    ExecutionContext context,
  ) async {
    final reference = _text(request, 'photo', photoValueType) ?? '';
    if (reference.trim().isEmpty) {
      return _failed(
        request,
        TaskFailureCode.invalidInput,
        'A photo is needed.',
      );
    }
    final crop = diseaseCrop(cropName);
    if (crop == null) return _cropNotCovered(request, cropName);
    final check = _services.photoCheck;
    if (check == null) {
      // A failed task would only show as "some information is missing".
      return _finished(
        request,
        DiseaseFinding(outcome: DiseaseOutcome.photoNotChecked, crop: cropName),
        gaps: const [DiseaseGaps.photoCheckMissing],
      );
    }

    final ArtifactRef photo;
    try {
      photo = await check.photos(reference);
    } on PortException catch (error) {
      if (error.code == PortErrorCode.unavailable ||
          error.code == PortErrorCode.timeout) {
        rethrow;
      }
      // Not a photo the check can read: the farmer can send another one.
      return _finished(
        request,
        DiseaseFinding(outcome: DiseaseOutcome.photoUnusable, crop: cropName),
        gaps: const [DiseaseGaps.photoNeeded],
      );
    }

    final knowledge = _RecordingKnowledge(_services.knowledge);
    final coverage = await check.analyzer.coverage();
    final result =
        await DiseaseIdentifyWorker(
          analyzer: check.analyzer,
          knowledge: knowledge,
          diagnostics: _services.diagnostics,
          preprocessingHash: check.preprocessingHash,
          modelId: coverage.modelId,
          gateConfig: check.gateConfig,
        ).executeTask(
          _workerRequest(request, DiseaseIdentifyWorker.implId, {
            'photo': ArtifactInput(photo),
            'crop': TextInput(crop.wireName),
          }),
          context,
        );
    if (result.error case final error?) return _stopped(request, error.code);

    final payload = result.payload! as DiseasePayload;
    final outcome = _photoOutcome(payload, knowledge, result.gaps);
    final scored = switch (outcome) {
      DiseaseOutcome.identified ||
      DiseaseOutcome.possibilities ||
      DiseaseOutcome.healthy ||
      DiseaseOutcome.pestSuspected => true,
      _ => false,
    };
    final treatment = await _treatment(
      request,
      question: _text(request, 'question', questionValueType) ?? '',
      crop: crop,
      subjectId: outcome == DiseaseOutcome.identified
          ? payload.candidates.first.subjectId
          : null,
      undecided:
          outcome == DiseaseOutcome.possibilities ||
          outcome == DiseaseOutcome.noMatch,
      evidenceId: 'e${result.evidence.length + 1}',
    );
    return _finished(
      request,
      DiseaseFinding(
        outcome: outcome,
        crop: cropName,
        names: [
          for (final candidate in payload.candidates)
            DiseaseName(
              subjectId: candidate.subjectId,
              name: knowledge.subjects[candidate.subjectId]!.displayName,
              score: candidate.score,
            ),
        ],
        passages: _texts(payload.findings, result.evidence, knowledge),
        difference: payload.discriminator == null
            ? null
            : _texts(
                [payload.discriminator!],
                result.evidence,
                knowledge,
              ).single,
        treatments: treatment.shown,
      ),
      gaps: [
        for (final gap in result.gaps)
          // Says something about a result, so not when there is none.
          if (scored || gap != DiseaseGaps.uncalibratedScores) gap,
        ...treatment.gaps,
      ],
      evidence: [
        ..._evidence(request, result.evidence, knowledge),
        ...treatment.evidence,
      ],
    );
  }

  DiseaseOutcome _photoOutcome(
    DiseasePayload payload,
    _RecordingKnowledge knowledge,
    List<String> gaps,
  ) {
    if (gaps.contains(DiseaseGaps.unsupportedCrop)) {
      return DiseaseOutcome.cropNotCovered;
    }
    if (payload.needsInput == NeedsInput.photo) {
      return DiseaseOutcome.photoUnusable;
    }
    switch (payload.gate) {
      case DiseaseGate.outOfScope:
        return DiseaseOutcome.noMatch;
      case DiseaseGate.uncertain:
        return DiseaseOutcome.possibilities;
      case DiseaseGate.accepted:
        final lead = knowledge.subjects[payload.candidates.first.subjectId]!;
        if (lead.isHealthy) return DiseaseOutcome.healthy;
        if (lead.isPest) return DiseaseOutcome.pestSuspected;
        return DiseaseOutcome.identified;
    }
  }

  Future<TaskOutcome> _lookup(
    TaskInvocation request,
    String cropName,
    ExecutionContext context,
  ) async {
    final question = _text(request, 'question', questionValueType) ?? '';
    if (question.trim().isEmpty) {
      return _failed(
        request,
        TaskFailureCode.invalidInput,
        'A question is needed.',
      );
    }
    final crop = diseaseCrop(cropName);
    if (crop == null) return _cropNotCovered(request, cropName);

    final knowledge = _RecordingKnowledge(_services.knowledge);
    final named = await readDiseaseNames(question, (topic) {
      if (context.cancellation.isCancelled) {
        throw PortException(PortErrorCode.unavailable, 'cancelled');
      }
      if (context.deadline.isExpired) {
        throw PortException(PortErrorCode.timeout, 'the time is up');
      }
      return knowledge.resolve(topic, crop);
    });
    final names = [
      for (final subject in named.subjects)
        DiseaseName(subjectId: subject.subjectId, name: subject.displayName),
    ];
    final topic = named.topic;
    if (topic == null) {
      return _finished(
        request,
        DiseaseFinding(
          outcome: names.isEmpty
              ? DiseaseOutcome.nameNotFound
              : DiseaseOutcome.severalNames,
          crop: cropName,
          names: names,
        ),
        gaps: [
          names.isEmpty ? DiseaseGaps.unknownTopic : DiseaseGaps.ambiguousTopic,
          if (asksForTreatment(question)) DiseaseGaps.treatmentNeedsDisease,
        ],
      );
    }

    final result =
        await DiseaseLookupWorker(
          knowledge: knowledge,
          diagnostics: _services.diagnostics,
        ).executeTask(
          _workerRequest(request, DiseaseLookupWorker.implId, {
            'topic': TextInput(topic),
            'crop': TextInput(crop.wireName),
            'aspect': TextInput(diseaseAspect(question).wireName),
          }),
          context,
        );
    if (result.error case final error?) return _stopped(request, error.code);
    final payload = result.payload! as GuidancePayload;
    final treatment = await _treatment(
      request,
      question: question,
      crop: crop,
      subjectId: payload.subjectId,
      evidenceId: 'e${result.evidence.length + 1}',
    );
    return _finished(
      request,
      DiseaseFinding(
        outcome: DiseaseOutcome.guidance,
        crop: cropName,
        names: names,
        passages: _texts(payload.findings, result.evidence, knowledge),
        treatments: treatment.shown,
      ),
      gaps: [...result.gaps, ...treatment.gaps],
      evidence: [
        ..._evidence(request, result.evidence, knowledge),
        ...treatment.evidence,
      ],
    );
  }

  TaskOutcome _cropNotCovered(TaskInvocation request, String crop) => _finished(
    request,
    DiseaseFinding(outcome: DiseaseOutcome.cropNotCovered, crop: crop),
    gaps: const [DiseaseGaps.cropNotCovered],
  );

  /// The products for [subjectId] when [question] asks for a treatment, or the
  /// gap that says why there are none. [undecided] is for a photo that leaves
  /// the disease open.
  Future<
    ({
      DiseaseTreatments? shown,
      List<String> gaps,
      List<EvidenceReference> evidence,
    })
  >
  _treatment(
    TaskInvocation request, {
    required String question,
    required Crop crop,
    required String? subjectId,
    required String evidenceId,
    bool undecided = false,
  }) async {
    const nothing = <EvidenceReference>[];
    if (!asksForTreatment(question) || (subjectId == null && !undecided)) {
      return (shown: null, gaps: const <String>[], evidence: nothing);
    }
    if (subjectId == null) {
      return (
        shown: null,
        gaps: const [DiseaseGaps.treatmentNeedsDisease],
        evidence: nothing,
      );
    }
    final rows = await _services.knowledge.treatments(
      subjectId: subjectId,
      crop: crop,
    );
    if (rows.any((row) => row.subjectId != subjectId || row.crop != crop)) {
      throw PortException(PortErrorCode.corrupt, 'a row of another disease');
    }
    final shown = showTreatments(rows, evidenceId: evidenceId);
    if (shown == null) {
      return (
        shown: null,
        gaps: const [DiseaseGaps.noTreatment],
        evidence: nothing,
      );
    }
    final source = rows.first.source;
    EvidenceReference build(Freshness freshness) => EvidenceReference(
      id: evidenceId,
      taskId: request.correlation.taskId,
      sourceId: source.sourceId,
      sourceVersion: source.version,
      kind: EvidenceKind.document,
      locator: 'treatment:$subjectId',
      sha256: source.sha256,
      retrievedAt: source.retrievedAt,
      extract: excerpt(shown.lines.join('\n')),
      freshness: freshness,
    );
    return (
      shown: shown,
      gaps: const <String>[],
      evidence: [
        build(policy.assess(build(Freshness.unknown), now: _now().toUtc())),
      ],
    );
  }

  /// The request the workers read. Their own task ID never leaves this class.
  TaskRequest _workerRequest(
    TaskInvocation request,
    String implementationId,
    Map<String, TaskInput> inputs,
  ) => TaskRequest(
    correlation: Correlation(
      turnId: request.correlation.turnId,
      revision: request.correlation.revision,
      taskId: 't1',
      attempt: request.correlation.attempt,
      requestId: request.correlation.requestId,
      op: request.correlation.operationId.value,
      site: ExecutionSite.local,
      implId: implementationId,
    ),
    inputs: inputs,
    deadlineAt: request.deadline.toUtc(),
    locale: 'en',
  );

  /// The cited text of each claim: the pack's own words, on one line and, when
  /// too long, cut after a sentence if one ends in time.
  List<DiseaseText> _texts(
    List<Claim> claims,
    List<EvidenceReference> evidence,
    _RecordingKnowledge knowledge,
  ) {
    final locators = {for (final e in evidence) e.id: e.locator};
    return [
      for (final claim in claims)
        if (knowledge.texts[locators[claim.evidenceIds.single]]
            case final cited?)
          DiseaseText(
            evidenceId: claim.evidenceIds.single,
            text: excerpt(
              _onOneLine(cited.text),
              maxLength: diseaseMaxPassageLength,
            ),
            sourceTitle: cited.source.title,
            sourceDate: cited.source.retrievedAt
                .toIso8601String()
                .split('T')
                .first,
            section: cited.section,
          ),
    ];
  }

  /// The workers' evidence as this task's, dated by the shared policy.
  List<EvidenceReference> _evidence(
    TaskInvocation request,
    List<EvidenceReference> evidence,
    _RecordingKnowledge knowledge,
  ) {
    final now = _now().toUtc();
    return [
      for (final item in evidence)
        () {
          final isModel = item.kind == EvidenceKind.model;
          EvidenceReference build(Freshness freshness) => EvidenceReference(
            id: item.id,
            taskId: request.correlation.taskId,
            sourceId: item.sourceId,
            sourceVersion: item.sourceVersion,
            kind: item.kind,
            locator: item.locator,
            sha256: knowledge.texts[item.locator]?.source.sha256,
            retrievedAt: item.retrievedAt,
            issuedAt: isModel ? now : null,
            validFrom: isModel ? now : null,
            validUntil: isModel ? now.add(diseaseModelValidity) : null,
            extract: item.extract,
            // A ranking from a photo, not a calibrated probability.
            uncertainty: isModel ? 'uncalibrated_score' : null,
            freshness: freshness,
          );
          return build(policy.assess(build(Freshness.unknown), now: now));
        }(),
    ];
  }

  TaskOutcome _finished(
    TaskInvocation request,
    DiseaseFinding finding, {
    required List<String> gaps,
    List<EvidenceReference> evidence = const [],
  }) => TaskOutcome(
    correlation: request.correlation,
    status: gaps.isEmpty
        ? TaskResultStatus.succeeded
        : TaskResultStatus.partial,
    payload: TypedValue(type: diseaseFindingValueType, value: finding),
    reads: request.reads,
    evidence: evidence,
    gaps: gaps,
    outputDigest: canonicalDigest(finding.toCanonical()),
    producedAt: _now().toUtc(),
    implementationVersion: diseaseImplementationVersion,
  );

  String? _text(TaskInvocation request, String port, ValueType type) {
    final input = request.inputs[port];
    if (input == null || input.type != type) return null;
    final value = input.value;
    return value is String ? value : null;
  }

  TaskOutcome _stopped(TaskInvocation request, TaskErrorCode code) =>
      code == TaskErrorCode.cancelled
      ? _cancelled(request)
      : _failed(
          request,
          TaskFailureCode.values.byName(code.name),
          'The disease agent could not finish.',
          retryable: code.isRetryable,
        );

  TaskOutcome _cancelled(TaskInvocation request) => _failed(
    request,
    TaskFailureCode.cancelled,
    'Cancelled.',
    status: TaskResultStatus.cancelled,
  );

  TaskOutcome _failed(
    TaskInvocation request,
    TaskFailureCode code,
    String detail, {
    bool retryable = false,
    TaskResultStatus status = TaskResultStatus.failed,
  }) => TaskOutcome(
    correlation: request.correlation,
    status: status,
    reads: request.reads,
    failure: TaskFailure(code: code, retryable: retryable, safeDetail: detail),
    producedAt: _now().toUtc(),
    implementationVersion: diseaseImplementationVersion,
  );
}

/// [text] with its lines, which are list items in the pack, set apart by `; `
/// unless they already end in a mark. No word changes.
String _onOneLine(String text) {
  final out = StringBuffer();
  for (final line in text.split('\n')) {
    final item = line.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (item.isEmpty) continue;
    if (out.isNotEmpty) {
      out.write(RegExp(r'[.,;:!?]$').hasMatch(out.toString()) ? ' ' : '; ');
    }
    out.write(item);
  }
  return out.toString();
}

/// The turn's time of day, and real time for measuring the deadline.
final class _TurnClock implements Clock {
  _TurnClock(this._now);

  final DateTime Function() _now;
  final Stopwatch _stopwatch = Stopwatch()..start();

  @override
  Duration get elapsed => _stopwatch.elapsed;

  @override
  DateTime nowUtc() => _now().toUtc();
}

typedef _PackText = ({String text, Source source, GuidanceSection? section});

/// Passes every call on, and keeps the names and sources a worker read: its
/// payload carries only their IDs.
final class _RecordingKnowledge implements DiseaseKnowledge {
  _RecordingKnowledge(this._inner);

  final DiseaseKnowledge _inner;

  /// By subject ID.
  final Map<String, Subject> subjects = {};

  /// By the locator the evidence uses.
  final Map<String, _PackText> texts = {};

  @override
  Future<PackInfo> packInfo() => _inner.packInfo();

  @override
  Future<SubjectResolution> resolve(String topic, Crop crop) =>
      _inner.resolve(topic, crop);

  @override
  Future<Subject?> subjectForVisualLabel(String visualLabel) async {
    final subject = await _inner.subjectForVisualLabel(visualLabel);
    if (subject != null) subjects[subject.subjectId] = subject;
    return subject;
  }

  @override
  Future<List<Passage>> passages({
    required String subjectId,
    required Crop crop,
    required List<GuidanceSection> sections,
    required int limit,
  }) async {
    final passages = await _inner.passages(
      subjectId: subjectId,
      crop: crop,
      sections: sections,
      limit: limit,
    );
    for (final passage in passages) {
      texts[passage.passageId] = (
        text: passage.body,
        source: passage.source,
        section: passage.section,
      );
    }
    return passages;
  }

  @override
  Future<Distinction?> distinction(String subjectA, String subjectB) async {
    final found = await _inner.distinction(subjectA, subjectB);
    if (found != null) {
      texts['distinction:${found.subjectA}:${found.subjectB}'] = (
        text: found.text,
        source: found.source,
        section: null,
      );
    }
    return found;
  }

  @override
  Future<List<Treatment>> treatments({
    required String subjectId,
    required Crop crop,
  }) => _inner.treatments(subjectId: subjectId, crop: crop);
}
