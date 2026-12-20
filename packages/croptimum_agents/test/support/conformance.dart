import 'dart:convert';

import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

/// One thing an agent's registration must get right.
class ConformanceCheck {
  ConformanceCheck(this.name, this.run);

  final String name;

  /// Returns the problems found. An empty list means the check passed.
  final Future<List<String>> Function() run;
}

/// Runs the whole conformance kit against one agent's registration, as tests.
///
/// Call it from the agent's own test file. [alongside] holds the other
/// registrations of `defaultRegistrations()`, to prove that no two agents claim
/// the same operation. [sampleRequest] must succeed (or be partial) and
/// [badRequest] must fail. [samplePayload] is the value a good request returns.
void runRegistrationConformance(
  AgentRegistration registration, {
  List<AgentRegistration> alongside = const [],
  required TaskInvocation sampleRequest,
  required TaskInvocation badRequest,
  required Object samplePayload,
  FreshnessPolicy policy = const FreshnessPolicy(),
}) {
  final checks = registrationChecks(
    registration,
    alongside: alongside,
    sampleRequest: sampleRequest,
    badRequest: badRequest,
    samplePayload: samplePayload,
    policy: policy,
  );
  group(
    'conformance of ${registration.specs.map((s) => s.id.value).join(', ')}',
    () {
      for (final check in checks) {
        test(check.name, () async {
          final problems = await check.run();
          expect(problems, isEmpty, reason: problems.join('\n'));
        });
      }
    },
  );
}

/// The checks of the kit. Exposed so the kit itself can be tested against
/// registrations that are wrong on purpose.
List<ConformanceCheck> registrationChecks(
  AgentRegistration registration, {
  List<AgentRegistration> alongside = const [],
  required TaskInvocation sampleRequest,
  required TaskInvocation badRequest,
  required Object samplePayload,
  FreshnessPolicy policy = const FreshnessPolicy(),
}) {
  final router = OperationRouter.fromEntries([
    for (final spec in registration.specs)
      MapEntry(spec.id, registration.runner),
  ]);
  final epoch = DateTime.utc(2026, 12, 18, 12);

  /// The codecs that accept the sample payload.
  List<ValueCodec> codecsFor(Object payload) => [
    for (final codec in registration.codecs)
      if (_accepts(codec, payload)) codec,
  ];

  Future<TaskOutcome> sampleResult() => router.run(sampleRequest);

  return [
    ConformanceCheck(
      'operation ids are unique across all registrations',
      () async {
        final seen = <OperationId>{};
        final problems = <String>[];
        for (final other in alongside) {
          seen.addAll(other.specs.map((s) => s.id));
        }
        for (final spec in registration.specs) {
          if (!seen.add(spec.id)) {
            problems.add('${spec.id.value} is declared by two agents.');
          }
        }
        return problems;
      },
    ),
    ConformanceCheck(
      'the roster describes the agent in en, si and ta',
      () async {
        final problems = <String>[];
        for (final language in rosterLanguages) {
          final entry = registration.roster[language];
          if (entry == null) {
            problems.add('No roster entry for "$language".');
          } else if (!entry.isComplete) {
            problems.add('The "$language" roster entry has an empty field.');
          }
        }
        return problems;
      },
    ),
    ConformanceCheck('every implementation has a valid starting cost estimate', () async {
      final problems = <String>[];
      for (final descriptor in registration.descriptors) {
        try {
          final estimate = registration.estimate(
            descriptor.implementationId,
            epoch,
          );
          if (estimate.implementationId != descriptor.implementationId) {
            problems.add(
              'The estimate for ${descriptor.implementationId} names '
              '${estimate.implementationId}.',
            );
          }
        } on Object catch (error) {
          problems.add(
            'The estimate for ${descriptor.implementationId} is invalid: $error',
          );
        }
      }
      return problems;
    }),
    ConformanceCheck(
      'each output type has a codec that round-trips the sample',
      () async {
        final problems = <String>[];
        final types = registration.codecs.map((c) => c.type).toList();
        if (types.toSet().length != types.length) {
          problems.add('Two codecs share a value type.');
        }
        for (final spec in registration.specs) {
          if (!types.contains(spec.outputType)) {
            problems.add(
              'No codec for the output type ${spec.outputType.value}.',
            );
          }
        }
        final accepting = codecsFor(samplePayload);
        if (accepting.isEmpty) {
          problems.add('No codec accepts the sample payload.');
        }
        for (final codec in accepting) {
          try {
            final first = jsonEncode(codec.encode(samplePayload));
            final back = codec.decode(jsonDecode(first));
            final second = jsonEncode(codec.encode(back));
            if (first != second) {
              problems.add('${codec.type.value} changes in a round trip.');
            }
          } on Object catch (error) {
            problems.add('${codec.type.value} failed a round trip: $error');
          }
        }
        return problems;
      },
    ),
    ConformanceCheck('each Judge view reads the sample payload', () async {
      final problems = <String>[];
      if (registration.payloadViews.isEmpty) problems.add('No Judge view.');
      for (final view in registration.payloadViews) {
        if (!view.handles(samplePayload)) {
          problems.add(
            '${view.runtimeType} does not handle the sample payload.',
          );
        }
      }
      return problems;
    }),
    ConformanceCheck('wording exists in all three languages and its numbers are found by the Judge', () async {
      final problems = <String>[];
      final result = await sampleResult();
      if (result.payload == null) {
        return ['The sample request gave no payload.'];
      }
      final context = RenderContext(now: result.producedAt, policy: policy);
      final renderer = registration.renderers
          .where((r) => r.type == result.payload!.type)
          .firstOrNull;
      if (renderer == null) {
        return ['No renderer for ${result.payload!.type.value}.'];
      }
      final view = registration.payloadViews
          .where((v) => v.handles(samplePayload))
          .firstOrNull;
      final fragments = renderer.render(result, context);
      if (fragments.isEmpty) {
        problems.add('The renderer wrote nothing for the sample.');
      }
      for (final fragment in fragments) {
        final placeholders = <String, Set<String>>{};
        for (final language in rosterLanguages) {
          final catalog = messageCatalogs[language]!;
          if (!catalog.messages.containsKey(fragment.key)) {
            problems.add('"${fragment.key}" is missing in "$language".');
            continue;
          }
          placeholders[language] = catalog.placeholders(fragment.key);
          try {
            catalog.render(fragment.key, fragment.args);
          } on StateError catch (error) {
            problems.add('"${fragment.key}" in "$language": ${error.message}');
          }
        }
        if (placeholders.values.map((p) => p.join(',')).toSet().length > 1) {
          problems.add(
            '"${fragment.key}" uses different placeholders per language.',
          );
        }
        for (final value in fragment.values) {
          if (view == null) {
            problems.add('No Judge view to check ${value.field}.');
          } else if (view.field(samplePayload, value.field) != value.value ||
              view.unit(value.field) != value.unit) {
            problems.add(
              'The Judge view does not find ${value.field} = ${value.value}.',
            );
          }
        }
      }
      return problems;
    }),
    ConformanceCheck(
      'a bad request fails without throwing and echoes its identity',
      () async {
        final problems = <String>[];
        // The router turns a throwing runner into a failed result, which would
        // hide a runner that misbehaves, so the runner is called directly too.
        try {
          await registration.runner.run(badRequest);
        } on Object catch (error) {
          problems.add(
            'The runner throws on a bad request instead of failing it: $error',
          );
        }
        try {
          final result = await router.run(badRequest);
          if (result.status != TaskResultStatus.failed) {
            problems.add(
              'A bad request returned ${result.status.name}, not failed.',
            );
          }
          if (result.failure == null) {
            problems.add('A failed result has no failure.');
          }
          if (!identical(result.correlation, badRequest.correlation)) {
            problems.add('The result does not echo the request correlation.');
          }
          if (result.reads.length != badRequest.reads.length) {
            problems.add('The result does not echo the request reads.');
          }
        } on Object catch (error) {
          problems.add('A bad request made the runner throw: $error');
        }
        return problems;
      },
    ),
    ConformanceCheck('a good request succeeds with the right digest and honest freshness', () async {
      final problems = <String>[];
      final result = await sampleResult();
      if (result.status != TaskResultStatus.succeeded &&
          result.status != TaskResultStatus.partial) {
        return [
          'The sample request returned ${result.status.name}: ${result.failure?.safeDetail}',
        ];
      }
      if (!identical(result.correlation, sampleRequest.correlation)) {
        problems.add('The result does not echo the request correlation.');
      }
      final payload = result.payload!.value;
      final accepting = codecsFor(payload);
      if (accepting.isEmpty) {
        problems.add('No codec accepts the result payload.');
      } else {
        final expected = canonicalDigest(accepting.first.encode(payload));
        if (result.outputDigest != expected) {
          problems.add(
            'outputDigest is not the canonical digest of the payload.',
          );
        }
      }
      for (final evidence in result.evidence) {
        final honest = policy.assess(evidence, now: result.producedAt);
        if (evidence.freshness != honest) {
          problems.add(
            'Evidence ${evidence.id} says ${evidence.freshness.name}; the freshness '
            'policy says ${honest.name}.',
          );
        }
        if (evidence.taskId != result.correlation.taskId) {
          problems.add(
            'Evidence ${evidence.id} belongs to task ${evidence.taskId}.',
          );
        }
      }
      if (result.status == TaskResultStatus.partial && result.gaps.isEmpty) {
        problems.add('A partial result names no gap.');
      }
      return problems;
    }),
  ];
}

bool _accepts(ValueCodec codec, Object payload) {
  try {
    codec.encode(payload);
    return true;
  } on ArgumentError {
    return false;
  }
}
