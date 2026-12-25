import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'disease_gaps.dart';
import 'disease_gate.dart';
import 'disease_gate_config.dart';
import 'disease_port_rules.dart';
import 'evidence_builder.dart';

/// Identifies a likely disease from a leaf photo for a supported crop.
///
/// A fixed pipeline with no language model: validate the request, check the
/// photo, score it through the [LeafImageAnalyzer] port, gate the scores and
/// attach guidance through the [DiseaseKnowledge] port. A text hypothesis never
/// produces a diagnosis; the operation has no text input besides the crop.
///
/// Scores from the public model are rankings, so while the gate configuration
/// is uncalibrated every result carries the gap `disease.uncalibrated_scores`
/// and none is `ok`. Every failure is a failed or cancelled [TaskResult];
/// nothing is thrown.
///
/// The deadline and cancellation are checked between port calls. The analyzer
/// is also given the time left, so a slow inference stops by itself on a
/// timeout. Neither port takes a cancellation token, so a cancellation during
/// `assess` or `classify` takes effect only after that call returns: an
/// inference that has started runs to its end, and its scores are then
/// discarded. [DiseaseKnowledge] takes no timeout either, so a slow knowledge
/// call runs to its end before a timeout or cancellation shows; that is
/// acceptable for the local SQLite reader.
final class DiseaseIdentifyWorker implements AgentWorker {
  /// Creates a worker that scores photos through [analyzer] and reads guidance
  /// through [knowledge].
  ///
  /// [modelId] is the model the analyzer reports, as registered in
  /// `requiredModels`; [preprocessingHash] identifies its preprocessing for the
  /// evidence record. [gateConfig] defaults to the uncalibrated placeholder.
  DiseaseIdentifyWorker({
    required this._analyzer,
    required this._knowledge,
    required this._diagnostics,
    required this._preprocessingHash,
    required String modelId,
    DiseaseGateConfig? gateConfig,
  }) : _modelId = modelId,
       _gateConfig = gateConfig ?? DiseaseGateConfig.placeholder,
       capabilities = AgentCapabilities(
         agent: 'disease',
         op: operation,
         implId: implId,
         implementationVersion: implId,
         site: ExecutionSite.local,
         lane: ExecutionLane.vision,
         contractVersion: 1,
         ports: const {'photo': 'artifact', 'crop': 'text'},
         requiredPorts: const {'photo', 'crop'},
         payloadType: DiseasePayload.type,
         requiredModels: [modelId],
         requiredPacks: const [packId],
         supportsCancel: true,
       );

  /// The operation this worker implements.
  static const String operation = 'disease.identify';

  /// The ID of this implementation.
  static const String implId = 'disease.identify.local.v1';

  /// The knowledge pack the worker needs.
  static const String packId = 'croptimum.disease';

  /// Most passages one identification returns.
  static const int passageLimit = GuidancePayload.maxPassages;

  /// The sections searched for an accepted disease, in order.
  static const List<GuidanceSection> guidanceSections = [
    GuidanceSection.symptoms,
    GuidanceSection.conditions,
    GuidanceSection.prevention,
    GuidanceSection.culturalControl,
  ];

  final LeafImageAnalyzer _analyzer;
  final DiseaseKnowledge _knowledge;
  final DiagnosticSink _diagnostics;
  final String _modelId;
  final String _preprocessingHash;
  final DiseaseGateConfig _gateConfig;

  @override
  final AgentCapabilities capabilities;

  @override
  Future<ValidationResult> validateRequest(TaskRequest request) async {
    final issues = _parse(request).issues;
    return ValidationResult(ok: issues.isEmpty, issues: issues);
  }

  @override
  Future<TaskResult> executeTask(
    TaskRequest request,
    ExecutionContext context,
  ) => _Execution(this, request, context).run();

  _Parsed _parse(TaskRequest request) {
    final issues = <_Issue>[];
    if (request.correlation.op != operation) {
      issues.add(_Issue('wrong_operation', 'correlation.op'));
    }
    final unknown = [
      for (final port in request.inputs.keys)
        if (!capabilities.ports.containsKey(port)) port,
    ]..sort();
    for (final port in unknown) {
      issues.add(_Issue('unknown_port', 'inputs.$port', field: port));
    }

    ArtifactRef? photo;
    final photoInput = request.inputs['photo'];
    if (photoInput == null) {
      issues.add(_Issue('missing_input', 'inputs.photo', field: 'photo'));
    } else if (photoInput is! ArtifactInput) {
      issues.add(_Issue('wrong_input_type', 'inputs.photo', field: 'photo'));
    } else {
      photo = photoInput.artifact;
    }

    Crop? crop;
    final cropInput = request.inputs['crop'];
    if (cropInput == null) {
      issues.add(_Issue('missing_input', 'inputs.crop', field: 'crop'));
    } else if (cropInput is! TextInput) {
      issues.add(_Issue('wrong_input_type', 'inputs.crop', field: 'crop'));
    } else {
      crop = Crop.values
          .where((c) => c.wireName == cropInput.value)
          .firstOrNull;
      if (crop == null) {
        issues.add(_Issue('invalid_value', 'inputs.crop', field: 'crop'));
      }
    }

    if (issues.isNotEmpty || photo == null || crop == null) {
      return _Parsed(issues: issues);
    }
    return _Parsed(
      issues: issues,
      inputs: _Inputs(photo: photo, crop: crop),
    );
  }
}

/// One execution of the pipeline for one request.
final class _Execution {
  _Execution(this._worker, this._request, this._context)
    : _version = DiseaseIdentifyWorker.implId;

  final DiseaseIdentifyWorker _worker;
  final TaskRequest _request;
  final ExecutionContext _context;

  /// Grows `+<modelId>@<modelVersion>` and then `+<packVersion>` as the model
  /// and the pack identify themselves.
  String _version;

  Future<TaskResult> run() async {
    try {
      return await _pipeline();
    } on _Stop catch (stop) {
      return _stopped(stop);
    } on PortException catch (error, stack) {
      if (_context.cancellation.isCancelled) return _cancelled();
      if (error.code == PortErrorCode.invalidArgument) {
        _report('port_invalid_argument', error, stack);
      }
      return _stopped(_Stop(TaskError(taskErrorCodeFor(error.code))));
    } catch (error, stack) {
      if (_context.cancellation.isCancelled) return _cancelled();
      _report('unexpected_exception', error, stack);
      return _stopped(_Stop(TaskError(TaskErrorCode.interrupted)));
    }
  }

  Future<TaskResult> _pipeline() async {
    if (_request.correlation.op != DiseaseIdentifyWorker.operation) {
      throw _Stop(
        TaskError(TaskErrorCode.unsupported, field: 'correlation.op'),
      );
    }
    final parsed = _worker._parse(_request);
    final inputs = parsed.inputs;
    if (inputs == null) {
      throw _Stop(
        TaskError(TaskErrorCode.invalidInput, field: parsed.fields.first),
      );
    }
    final analyzer = _worker._analyzer;
    final knowledge = _worker._knowledge;

    final coverage = await _call(analyzer.coverage);
    if (coverage.modelId != _worker._modelId) throw _badResult();
    _version += '+${coverage.modelId}@${coverage.modelVersion}';

    final pack = await _call(knowledge.packInfo);
    if (pack.packId != DiseaseIdentifyWorker.packId) throw _badResult();
    _version += '+${pack.packVersion}';

    final labels = coverage.labelsByCrop[inputs.crop];
    if (labels == null) {
      return _succeed(
        DiseasePayload(
          crop: inputs.crop,
          candidates: const [],
          gate: DiseaseGate.outOfScope,
        ),
        gaps: const [DiseaseGaps.unsupportedCrop],
      );
    }

    final assessment = await _call(
      () => analyzer.assess(inputs.photo, timeout: _remaining),
    );
    if (assessment.quality == ImageQuality.rejected) {
      return _succeed(
        DiseasePayload(
          crop: inputs.crop,
          candidates: const [],
          gate: DiseaseGate.outOfScope,
          needsInput: NeedsInput.photo,
        ),
        gaps: const [DiseaseGaps.photoNeeded],
      );
    }

    final scores = await _call(
      () => analyzer.classify(inputs.photo, inputs.crop, timeout: _remaining),
    );
    if (!_scoresAreValid(scores, labels)) throw _badResult();

    final top = scores.take(DiseasePayload.maxCandidates).toList();
    final subjects = <Subject>[];
    for (final score in top) {
      final subject = await _call(
        () => knowledge.subjectForVisualLabel(score.visualLabel),
      );
      if (subject == null ||
          subject.crop != inputs.crop ||
          !subject.hasVisualClass) {
        throw _badResult();
      }
      subjects.add(subject);
    }
    final candidates = [
      for (final (index, score) in top.indexed)
        Candidate(
          subjectId: subjects[index].subjectId,
          visualLabel: score.visualLabel,
          score: score.score,
        ),
    ];

    final gate = gateFor(
      [for (final score in scores) score.score],
      assessment.quality,
      _worker._gateConfig,
    );

    final builder = EvidenceBuilder(pack);
    final gaps = <String>[];
    final findings = <Claim>[];
    Claim? discriminator;
    var pestSuspected = false;
    switch (gate) {
      case DiseaseGate.accepted:
        final top1 = subjects.first;
        if (top1.isHealthy) {
          // A healthy leaf has no disease guidance to attach.
        } else if (top1.isPest) {
          pestSuspected = true;
          gaps.add(DiseaseGaps.pestSuspected);
        } else {
          final passages = await _call(
            () => knowledge.passages(
              subjectId: top1.subjectId,
              crop: inputs.crop,
              sections: DiseaseIdentifyWorker.guidanceSections,
              limit: DiseaseIdentifyWorker.passageLimit,
            ),
          );
          final valid = passagesAreValid(
            passages,
            subjectId: top1.subjectId,
            crop: inputs.crop,
            sections: DiseaseIdentifyWorker.guidanceSections,
            limit: DiseaseIdentifyWorker.passageLimit,
          );
          if (!valid) throw _badResult();
          if (passages.isEmpty) {
            gaps.add(DiseaseGaps.guidanceMissing);
          } else {
            findings.addAll(passages.map(builder.addPassage));
          }
        }
      case DiseaseGate.uncertain:
        gaps.add(DiseaseGaps.lowConfidence);
        // The flag stays for accepted answers; the gap tells synthesis that a
        // pest is the leading guess even though it is not confirmed.
        if (subjects.first.isPest) gaps.add(DiseaseGaps.pestSuspected);
        if (subjects.length >= 2 &&
            subjects[0].subjectId != subjects[1].subjectId) {
          final a = subjects[0].subjectId;
          final b = subjects[1].subjectId;
          final distinction = await _call(() => knowledge.distinction(a, b));
          if (distinction != null) {
            final forThePair =
                (distinction.subjectA == a && distinction.subjectB == b) ||
                (distinction.subjectA == b && distinction.subjectB == a);
            if (!forThePair || distinction.text.trim().isEmpty) {
              throw _badResult();
            }
            discriminator = builder.addDistinction(distinction);
          }
        }
      case DiseaseGate.outOfScope:
        gaps.add(DiseaseGaps.lowConfidence);
    }

    if (assessment.quality == ImageQuality.degraded) {
      gaps.add(DiseaseGaps.photoQualityLow);
    }
    if (builder.evidence.isNotEmpty &&
        pack.reviewStatus == ReviewStatus.unreviewed) {
      gaps.add(DiseaseGaps.unreviewedSource);
    }

    return _succeed(
      DiseasePayload(
        crop: inputs.crop,
        candidates: candidates,
        gate: gate,
        findings: findings,
        pestSuspected: pestSuspected,
        discriminator: discriminator,
      ),
      evidence: [_modelEvidence(coverage), ...builder.evidence],
      gaps: gaps,
    );
  }

  /// What the classifier ran as: the model and its preprocessing.
  EvidenceReference _modelEvidence(VisionCoverage coverage) =>
      EvidenceReference(
        id: 'm1',
        sourceId: coverage.modelId,
        sourceVersion: coverage.modelVersion,
        kind: EvidenceKind.model,
        locator: _worker._preprocessingHash,
        retrievedAt: _context.clock.nowUtc(),
        freshness: Freshness.current,
      );

  /// Ok only when nothing is missing, otherwise partial with every gap. While
  /// the scores are uncalibrated that is always partial.
  TaskResult _succeed(
    DiseasePayload payload, {
    List<EvidenceReference> evidence = const [],
    List<String> gaps = const [],
  }) {
    _checkLimits();
    final allGaps = [
      ...gaps,
      if (!_worker._gateConfig.calibrated) DiseaseGaps.uncalibratedScores,
    ];
    final producedAt = _context.clock.nowUtc();
    if (allGaps.isEmpty) {
      return TaskResult.ok(
        correlation: _request.correlation,
        payload: payload,
        evidence: evidence,
        producedAt: producedAt,
        implementationVersion: _version,
      );
    }
    return TaskResult.partial(
      correlation: _request.correlation,
      payload: payload,
      evidence: evidence,
      gaps: allGaps,
      producedAt: producedAt,
      implementationVersion: _version,
    );
  }

  /// Scores the analyzer promised: some, highest first, each a label of the
  /// crop, none repeated.
  static bool _scoresAreValid(List<LabelScore> scores, List<String> labels) {
    if (scores.isEmpty) return false;
    final seen = <String>{};
    for (final (index, score) in scores.indexed) {
      if (!labels.contains(score.visualLabel)) return false;
      if (!seen.add(score.visualLabel)) return false;
      if (index > 0 && score.score > scores[index - 1].score) return false;
    }
    return true;
  }

  /// The time left, to hand to a port that takes a timeout.
  Duration get _remaining => _context.deadline.remaining;

  /// Runs a port call with a limits check on either side.
  Future<T> _call<T>(Future<T> Function() port) async {
    _checkLimits();
    final value = await port();
    _checkLimits();
    return value;
  }

  /// Stops at once if the caller cancelled or the time is up. Cancellation
  /// wins when both hold.
  void _checkLimits() {
    if (_context.cancellation.isCancelled) {
      throw _Stop(TaskError(TaskErrorCode.cancelled));
    }
    if (_context.deadline.isExpired) {
      throw _Stop(TaskError(TaskErrorCode.timeout));
    }
  }

  _Stop _badResult() => _Stop(TaskError(TaskErrorCode.badResult));

  /// A caller that cancelled wants no error from a port that failed meanwhile.
  TaskResult _cancelled() =>
      _stopped(_Stop(TaskError(TaskErrorCode.cancelled)));

  TaskResult _stopped(_Stop stop) {
    final correlation = _request.correlation;
    final producedAt = _context.clock.nowUtc();
    if (stop.error.code == TaskErrorCode.cancelled) {
      return TaskResult.cancelled(
        correlation: correlation,
        error: stop.error,
        producedAt: producedAt,
        implementationVersion: _version,
      );
    }
    return TaskResult.failed(
      correlation: correlation,
      error: stop.error,
      producedAt: producedAt,
      implementationVersion: _version,
    );
  }

  void _report(String event, Object error, StackTrace stack) {
    _worker._diagnostics.report(
      DiagnosticEntry(
        component: DiseaseIdentifyWorker.implId,
        event: event,
        requestId: _request.correlation.requestId,
        errorType: error.runtimeType.toString(),
        stackTrace: stack,
      ),
    );
  }
}

/// Ends the pipeline early with an error; never leaves the worker.
final class _Stop implements Exception {
  _Stop(this.error);

  final TaskError error;
}

/// A validated request.
final class _Inputs {
  const _Inputs({required this.photo, required this.crop});

  final ArtifactRef photo;
  final Crop crop;
}

/// The outcome of reading a request: its inputs, or why it has none.
final class _Parsed {
  _Parsed({required List<_Issue> issues, this.inputs})
    : issues = [
        for (final issue in issues)
          ValidationIssue(code: issue.code, path: issue.path),
      ],
      fields = [for (final issue in issues) issue.field ?? issue.path];

  final List<ValidationIssue> issues;

  /// The failing input for each issue: the port name, or the path.
  final List<String> fields;

  final _Inputs? inputs;
}

/// A validation problem before it becomes a [ValidationIssue].
final class _Issue {
  _Issue(this.code, this.path, {this.field});

  final String code;
  final String path;

  /// The port, when the problem is on one.
  final String? field;
}
