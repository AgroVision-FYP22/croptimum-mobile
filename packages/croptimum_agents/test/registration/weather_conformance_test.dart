import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/conformance.dart';
import '../support/weather_support.dart';

/// What a good weather request returns with the default fake network.
WeatherForecast samplePayload() => WeatherForecast(
  date: '2026-12-19',
  utcOffsetSeconds: 19800,
  rainTenthsMm: 32,
  minTenthsC: 230,
  maxTenthsC: 304,
);

AgentRegistration weather() =>
    weatherRegistration(worker: workerFor(FakeHttp()));

void main() {
  // The weather agent runs the shared kit like any other agent.
  runRegistrationConformance(
    weather(),
    sampleRequest: weatherRequest(),
    badRequest: weatherRequest(inputs: const {}),
    samplePayload: samplePayload(),
  );

  group('the kit itself catches a registration that is wrong', () {
    Future<List<String>> problemsOf(
      AgentRegistration broken, {
      List<AgentRegistration> alongside = const [],
      Object? payload,
    }) async {
      final checks = registrationChecks(
        broken,
        alongside: alongside,
        sampleRequest: weatherRequest(),
        badRequest: weatherRequest(inputs: const {}),
        samplePayload: payload ?? samplePayload(),
      );
      return [for (final check in checks) ...await check.run()];
    }

    AgentRegistration rebuilt({
      TaskRunner? runner,
      List<ValueCodec>? codecs,
      List<PayloadView>? views,
      List<FindingRenderer>? renderers,
      ImplementationCostEstimate Function(String, DateTime)? estimate,
    }) {
      final good = weather();
      return AgentRegistration(
        specs: good.specs,
        descriptors: good.descriptors,
        estimate: estimate ?? good.estimate,
        runner: runner ?? good.runner,
        codecs: codecs ?? good.codecs,
        renderers: renderers ?? good.renderers,
        payloadViews: views ?? good.payloadViews,
        roster: good.roster,
      );
    }

    test('the real weather registration has no problems', () async {
      expect(await problemsOf(weather()), isEmpty);
    });

    test('an operation declared by two agents', () async {
      final problems = await problemsOf(weather(), alongside: [weather()]);

      expect(problems, anyElement(contains('declared by two agents')));
    });

    test('a runner that throws on a bad request', () async {
      final problems = await problemsOf(rebuilt(runner: _Throws()));

      expect(problems, anyElement(contains('throws on a bad request')));
    });

    test('a wrong output digest', () async {
      final problems = await problemsOf(
        rebuilt(runner: _Tampers(weather().runner, digest: 'not-the-digest')),
      );

      expect(problems, anyElement(contains('outputDigest')));
    });

    test('evidence that claims the wrong freshness', () async {
      final problems = await problemsOf(
        rebuilt(
          runner: _Tampers(
            weather().runner,
            freshness: EvidenceFreshness.expired,
          ),
        ),
      );

      expect(problems, anyElement(contains('freshness policy')));
    });

    test('a missing codec', () async {
      final problems = await problemsOf(rebuilt(codecs: const []));

      expect(problems, anyElement(contains('No codec')));
    });

    test('a codec that changes the value', () async {
      final problems = await problemsOf(rebuilt(codecs: [_Lossy()]));

      expect(problems, anyElement(contains('round trip')));
    });

    test('a Judge view that cannot read the payload', () async {
      final problems = await problemsOf(rebuilt(views: [_BlindView()]));

      expect(problems, anyElement(contains('does not handle')));
    });

    test('a Judge view that finds a different number', () async {
      final problems = await problemsOf(rebuilt(views: [_WrongView()]));

      expect(problems, anyElement(contains('does not find')));
    });

    test('an estimate for the wrong implementation', () async {
      final problems = await problemsOf(
        rebuilt(estimate: (id, now) => weatherEstimate('someone.else', now)),
      );

      expect(problems, anyElement(contains('names someone.else')));
    });
  });
}

class _Throws implements TaskRunner {
  @override
  Future<TaskResult> run(TaskRequest request) => request.inputs.isEmpty
      ? throw StateError('no input')
      : weather().runner.run(request);
}

/// Returns the real result with one field changed.
class _Tampers implements TaskRunner {
  _Tampers(this.inner, {this.digest, this.freshness});

  final TaskRunner inner;
  final String? digest;
  final EvidenceFreshness? freshness;

  @override
  Future<TaskResult> run(TaskRequest request) async {
    final real = await inner.run(request);
    if (real.payload == null) return real;
    return TaskResult(
      correlation: real.correlation,
      status: real.status,
      payload: real.payload,
      reads: real.reads,
      evidence: [
        for (final e in real.evidence)
          EvidenceReference(
            id: e.id,
            version: e.version,
            taskId: e.taskId,
            sourceId: e.sourceId,
            sourceVersion: e.sourceVersion,
            kind: e.kind,
            locator: e.locator,
            sha256: e.sha256,
            retrievedAt: e.retrievedAt,
            freshness: freshness ?? e.freshness,
            issuedAt: e.issuedAt,
            validFrom: e.validFrom,
            validUntil: e.validUntil,
          ),
      ],
      gaps: real.gaps,
      outputDigest: digest ?? real.outputDigest,
      producedAt: real.producedAt,
      implementationVersion: real.implementationVersion,
    );
  }
}

/// A codec that drops the rain value on the way back.
class _Lossy implements ValueCodec {
  @override
  ValueType get type => forecastValueType;

  @override
  Object? encode(Object value) {
    if (value is! WeatherForecast) throw ArgumentError('no');
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) {
    final map = json as Map<String, Object?>;
    return WeatherForecast(
      date: map['date'] as String,
      utcOffsetSeconds: map['utcOffsetSeconds'] as int,
    );
  }
}

class _BlindView implements PayloadView {
  @override
  bool handles(Object payload) => false;

  @override
  int? field(Object payload, String field) => null;

  @override
  String? unit(String field) => null;

  @override
  ({DateTime start, DateTime end})? window(Object payload) => null;
}

class _WrongView extends WeatherPayloadView {
  @override
  int? field(Object payload, String field) => 999;
}
