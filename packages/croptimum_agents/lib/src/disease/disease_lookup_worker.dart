import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'disease_gaps.dart';
import 'evidence_builder.dart';

/// Answers "tell me about disease X on crop Y" from the disease knowledge pack.
///
/// A fixed pipeline with no language model: validate the request, resolve the
/// name, retrieve passages through the [DiseaseKnowledge] port and cite each
/// one. Every failure is a failed or cancelled [TaskResult]; nothing is thrown.
///
/// The deadline and cancellation are checked only between port calls, never
/// during one, because [DiseaseKnowledge] takes no timeout and no token. A slow
/// call therefore runs to its end before a timeout or cancellation shows. That
/// is acceptable for the local SQLite reader, which answers in milliseconds.
final class DiseaseLookupWorker implements AgentWorker {
  /// Creates a worker that reads guidance through [knowledge] and reports
  /// unexpected failures to [diagnostics].
  DiseaseLookupWorker({required this._knowledge, required this._diagnostics});

  /// The operation this worker implements.
  static const String operation = 'disease.lookup';

  /// The ID of this implementation.
  static const String implId = 'disease.lookup.local.v1';

  /// The knowledge pack the worker needs.
  static const String packId = 'croptimum.disease';

  /// Most passages one lookup returns.
  static const int passageLimit = GuidancePayload.maxPassages;

  static const List<GuidanceSection> _allSections = [
    GuidanceSection.symptoms,
    GuidanceSection.cause,
    GuidanceSection.conditions,
    GuidanceSection.prevention,
    GuidanceSection.culturalControl,
    GuidanceSection.resistantVarieties,
  ];

  /// The sections each aspect searches, in order.
  static const Map<LookupAspect, List<GuidanceSection>> sectionsByAspect = {
    LookupAspect.symptoms: [GuidanceSection.symptoms],
    LookupAspect.cause: [GuidanceSection.cause, GuidanceSection.conditions],
    LookupAspect.control: [
      GuidanceSection.culturalControl,
      GuidanceSection.prevention,
      GuidanceSection.resistantVarieties,
    ],
    LookupAspect.prevention: [
      GuidanceSection.prevention,
      GuidanceSection.culturalControl,
    ],
    LookupAspect.all: _allSections,
  };

  final DiseaseKnowledge _knowledge;
  final DiagnosticSink _diagnostics;

  @override
  final AgentCapabilities capabilities = AgentCapabilities(
    agent: 'disease',
    op: operation,
    implId: implId,
    implementationVersion: implId,
    site: ExecutionSite.local,
    lane: ExecutionLane.deterministic,
    contractVersion: 1,
    ports: const {'topic': 'text', 'crop': 'text', 'aspect': 'text'},
    requiredPorts: const {'topic', 'crop'},
    payloadType: GuidancePayload.type,
    requiredPacks: const [packId],
    supportsCancel: true,
  );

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

    var topic = _text(request, 'topic', issues);
    if (topic != null && topic.trim().isEmpty) {
      issues.add(_Issue('invalid_value', 'inputs.topic', field: 'topic'));
      topic = null;
    }
    final cropName = _text(request, 'crop', issues);
    final aspectName = _text(request, 'aspect', issues, required: false);

    Crop? crop;
    if (cropName != null) {
      crop = Crop.values.where((c) => c.wireName == cropName).firstOrNull;
      if (crop == null) {
        issues.add(_Issue('invalid_value', 'inputs.crop', field: 'crop'));
      }
    }
    var aspect = LookupAspect.all;
    if (aspectName != null) {
      final named = LookupAspect.values
          .where((a) => a.wireName == aspectName)
          .firstOrNull;
      if (named == null) {
        issues.add(_Issue('invalid_value', 'inputs.aspect', field: 'aspect'));
      } else {
        aspect = named;
      }
    }

    if (issues.isNotEmpty || topic == null || crop == null) {
      return _Parsed(issues: issues);
    }
    return _Parsed(
      issues: issues,
      inputs: _Inputs(topic: topic, crop: crop, aspect: aspect),
    );
  }

  /// The text bound to [port], or null after recording why there is none.
  String? _text(
    TaskRequest request,
    String port,
    List<_Issue> issues, {
    bool required = true,
  }) {
    final input = request.inputs[port];
    if (input == null) {
      if (required) {
        issues.add(_Issue('missing_input', 'inputs.$port', field: port));
      }
      return null;
    }
    if (input is! TextInput) {
      issues.add(_Issue('wrong_input_type', 'inputs.$port', field: port));
      return null;
    }
    return input.value;
  }
}

/// One execution of the pipeline for one request.
final class _Execution {
  _Execution(this._worker, this._request, this._context)
    : _version = DiseaseLookupWorker.implId;

  final DiseaseLookupWorker _worker;
  final TaskRequest _request;
  final ExecutionContext _context;

  /// Grows a `+<packVersion>` suffix once the pack has identified itself.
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
      return _stopped(_Stop(TaskError(_codeFor(error.code))));
    } catch (error, stack) {
      if (_context.cancellation.isCancelled) return _cancelled();
      _report('unexpected_exception', error, stack);
      return _stopped(_Stop(TaskError(TaskErrorCode.interrupted)));
    }
  }

  Future<TaskResult> _pipeline() async {
    if (_request.correlation.op != DiseaseLookupWorker.operation) {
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
    final knowledge = _worker._knowledge;

    final pack = await _call(knowledge.packInfo);
    if (pack.packId != DiseaseLookupWorker.packId) throw _badResult();
    _version = '${DiseaseLookupWorker.implId}+${pack.packVersion}';

    final resolution = await _call(
      () => knowledge.resolve(inputs.topic, inputs.crop),
    );
    final subject = _resolved(resolution, inputs.crop);

    final sections = DiseaseLookupWorker.sectionsByAspect[inputs.aspect]!;
    final passages = await _call(
      () => knowledge.passages(
        subjectId: subject.subjectId,
        crop: inputs.crop,
        sections: sections,
        limit: DiseaseLookupWorker.passageLimit,
      ),
    );
    _checkPassages(passages, subject, inputs.crop, sections);
    _checkLimits();

    if (passages.isEmpty) {
      return TaskResult.partial(
        correlation: _request.correlation,
        payload: GuidancePayload(
          subjectId: subject.subjectId,
          crop: inputs.crop,
        ),
        gaps: const [DiseaseGaps.noGuidance],
        producedAt: _context.clock.nowUtc(),
        implementationVersion: _version,
      );
    }

    final builder = EvidenceBuilder(pack);
    final findings = [
      for (final passage in passages) builder.addPassage(passage),
    ];
    final payload = GuidancePayload(
      subjectId: subject.subjectId,
      crop: inputs.crop,
      sections: {for (final passage in passages) passage.section}.toList(),
      passageIds: [for (final passage in passages) passage.passageId],
      findings: findings,
    );
    if (pack.reviewStatus == ReviewStatus.unreviewed) {
      return TaskResult.partial(
        correlation: _request.correlation,
        payload: payload,
        evidence: builder.evidence,
        gaps: const [DiseaseGaps.unreviewedSource],
        producedAt: _context.clock.nowUtc(),
        implementationVersion: _version,
      );
    }
    return TaskResult.ok(
      correlation: _request.correlation,
      payload: payload,
      evidence: builder.evidence,
      producedAt: _context.clock.nowUtc(),
      implementationVersion: _version,
    );
  }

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

  Subject _resolved(SubjectResolution resolution, Crop crop) {
    switch (resolution) {
      case NotFound():
        throw _topicRejected(DiseaseGaps.unknownTopic);
      case Ambiguous():
        throw _topicRejected(DiseaseGaps.ambiguousTopic);
      case Resolved(:final subject):
        if (subject.crop != crop) throw _badResult();
        if (subject.isHealthy) throw _topicRejected(DiseaseGaps.unknownTopic);
        return subject;
    }
  }

  /// Rejects data the port should never return, since the pack is untrusted
  /// input like any other.
  void _checkPassages(
    List<Passage> passages,
    Subject subject,
    Crop crop,
    List<GuidanceSection> sections,
  ) {
    if (passages.length > DiseaseLookupWorker.passageLimit) throw _badResult();
    final seen = <String>{};
    var lastSection = -1;
    for (final passage in passages) {
      final section = sections.indexOf(passage.section);
      final valid =
          passage.subjectId == subject.subjectId &&
          passage.crop == crop &&
          section >= lastSection &&
          section >= 0 &&
          passage.body.trim().isNotEmpty &&
          seen.add(passage.passageId);
      if (!valid) throw _badResult();
      lastSection = section;
    }
  }

  _Stop _topicRejected(String gap) =>
      _Stop(TaskError(TaskErrorCode.invalidInput, field: 'topic'), gaps: [gap]);

  _Stop _badResult() => _Stop(TaskError(TaskErrorCode.badResult));

  static TaskErrorCode _codeFor(PortErrorCode code) => switch (code) {
    PortErrorCode.unavailable => TaskErrorCode.unavailable,
    PortErrorCode.corrupt => TaskErrorCode.badResult,
    PortErrorCode.timeout => TaskErrorCode.timeout,
    PortErrorCode.invalidArgument => TaskErrorCode.interrupted,
  };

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
        gaps: stop.gaps,
        producedAt: producedAt,
        implementationVersion: _version,
      );
    }
    return TaskResult.failed(
      correlation: correlation,
      error: stop.error,
      gaps: stop.gaps,
      producedAt: producedAt,
      implementationVersion: _version,
    );
  }

  void _report(String event, Object error, StackTrace stack) {
    _worker._diagnostics.report(
      DiagnosticEntry(
        component: DiseaseLookupWorker.implId,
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
  _Stop(this.error, {this.gaps = const []});

  final TaskError error;
  final List<String> gaps;
}

/// A validated request.
final class _Inputs {
  const _Inputs({
    required this.topic,
    required this.crop,
    required this.aspect,
  });

  final String topic;
  final Crop crop;
  final LookupAspect aspect;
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
