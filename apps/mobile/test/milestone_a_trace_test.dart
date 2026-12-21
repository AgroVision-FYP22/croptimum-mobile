import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/testing.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_mobile/milestone_a/claim_set.dart';
import 'package:croptimum_mobile/milestone_a/frozen_inputs.dart';
import 'package:croptimum_mobile/milestone_a/role_trace.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';

/// The Milestone A bookkeeping, run against a scripted model: which roles ran,
/// whether planning fell back, the gate, and the outcome. The real-model run
/// is `lib/milestone_a_fixture.dart`.
void main() {
  late Directory dir;
  late DurableWorkflowStateStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('croptimum_milestone_a_');
  });

  tearDown(() async {
    await store.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // A SQLite file can stay locked for a moment on Windows.
    }
  });

  Future<(AssistantTurnService, TracingInference)> rig({
    required FutureOr<SlmGeneration> Function(SlmRequest, SlmCancellation)
    respond,
    Duration turnTimeout = const Duration(minutes: 2),
    DateTime Function()? clock,
  }) async {
    final now = clock ?? DateTime.now;
    final registrations = defaultRegistrations(
      weather: WeatherForecastWorker(
        forecastSource: OpenMeteoForecastSource(
          get: FrozenWeatherHttp(clock: now).get,
          clock: now,
        ),
        clock: now,
      ),
    );
    store = await openWorkflowStore(
      path: '${dir.path}${Platform.pathSeparator}workflow.db',
      registrations: registrations,
    );
    final host = LocalSlmHost(
      ScriptedSlmBackend(respond: respond),
      residency: const ChatSlmResidency(gracePeriod: Duration.zero),
    );
    // The service only sets activity on a bare host; behind the tracing
    // wrapper the fixture does it, as the real fixture does.
    host.updateActivity((chatOpen: true, turnActive: true));
    final tracing = TracingInference(host);
    return (
      AssistantTurnService(
        registrations: registrations,
        store: store,
        inputBuilder: TurnInputBuilder(
          dates: TurnDateReader(clock: now),
          locations: TurnLocationResolver(phone: FixedPhone(now), clock: now),
        ),
        inference: tracing,
        retryDelay: Duration.zero,
        pollInterval: const Duration(milliseconds: 20),
        turnTimeout: turnTimeout,
      ),
      tracing,
    );
  }

  SlmGeneration generation(
    String output, {
    String? path,
    int? reused,
  }) => SlmGeneration(
    output: output,
    outputTokens: output.split(' ').length.clamp(1, 8),
    checkpointPath: path,
    reusedPromptTokens: reused,
  );

  Future<TurnRecord> turn(
    AssistantTurnService service,
    TracingInference tracing,
    AssistantRequest request,
  ) async {
    final before = tracing.calls.length;
    final timer = Stopwatch()..start();
    final answer = await service.ask(request);
    return TurnRecord(
      label: 'test',
      answer: answer,
      calls: tracing.calls.sublist(before),
      elapsed: timer.elapsed,
    );
  }

  FutureOr<SlmGeneration> pipeline(
    SlmRequest request,
    SlmCancellation _, {
    String judge = 'PASS',
    String? path,
    int? reused,
  }) => switch (request.role) {
    SlmRole.planner => generation(weatherPlan, path: path, reused: reused),
    SlmRole.synthesizer => generation(
      (jsonDecode(request.input) as Map)['checkedFindings'] as String,
      path: path,
      reused: reused,
    ),
    SlmRole.judge => generation(judge, path: path, reused: reused),
  };

  group('a turn record', () {
    test('a completed turn reaches all three roles and is an answer', () async {
      final (service, tracing) = await rig(respond: pipeline);

      final record = await turn(
        service,
        tracing,
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      );

      expect(record.outcome, RecordedOutcome.answer, reason: '${record.toJson()}');
      expect(record.planningFellBackToKeywords, isFalse);
      expect(record.evidenceGatePassed, isTrue);
      expect(record.reachedAllRoles, isTrue);
      expect([for (final c in record.calls) c.role], SlmRole.values);
      expect(record.calls.every((c) => c.success), isTrue);
      expect(record.calls.every((c) => c.hasFixedPrefix), isTrue);
      expect(record.toJson()['rolesRan'], ['planner', 'synthesizer', 'judge']);
    });

    test('a Judge abstention is an abstention, not an answer', () async {
      final (service, tracing) = await rig(
        respond: (request, signal) =>
            pipeline(request, signal, judge: 'ABSTAIN'),
      );

      final record = await turn(
        service,
        tracing,
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      );

      expect(record.outcome, RecordedOutcome.abstain);
      expect(record.answer.text, isNull);
      expect(record.reachedAllRoles, isTrue, reason: 'roles ran, no answer');
    });

    test('unusable planner output is recorded as a keyword fallback', () async {
      final (service, tracing) = await rig(
        respond: (request, signal) => request.role == SlmRole.planner
            ? generation('not json')
            : pipeline(request, signal),
      );

      final record = await turn(
        service,
        tracing,
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      );

      expect(record.planningFellBackToKeywords, isTrue);
      expect(record.answer.planSource, PlanSource.keywords);
      expect(record.ran(SlmRole.planner), isTrue);
    });

    test('a turn that stops for input reports no gate and no later roles', () async {
      final (service, tracing) = await rig(
        respond: (request, signal) => request.role == SlmRole.planner
            ? generation('{"v":1,"action":"clarify","slot":"date"}')
            : pipeline(request, signal),
      );

      final record = await turn(
        service,
        tracing,
        const AssistantRequest(question: 'Did it rain in Kandy yesterday?'),
      );

      expect(record.answer.status, AssistantStatus.needsInput);
      expect(record.evidenceGatePassed, isFalse);
      expect(record.reachedAllRoles, isFalse);
      expect(record.ran(SlmRole.synthesizer), isFalse);
      expect(record.ran(SlmRole.judge), isFalse);
    });

    test('a turn past its deadline is a timeout with the roles that ran', () async {
      final (service, tracing) = await rig(
        turnTimeout: const Duration(milliseconds: 300),
        respond: (request, signal) async {
          if (request.role == SlmRole.synthesizer) {
            await Future<void>.delayed(const Duration(seconds: 1));
          }
          return pipeline(request, signal);
        },
      );

      final record = await turn(
        service,
        tracing,
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      );

      expect(record.outcome, isNot(RecordedOutcome.answer));
      expect(record.reachedAllRoles, isFalse);
    });

    test('a repeated turn is recorded as a hit only when state was reused', () async {
      var turns = 0;
      final (service, tracing) = await rig(
        respond: (request, signal) {
          final first = turns == 0;
          if (request.role == SlmRole.judge) turns++;
          return pipeline(
            request,
            signal,
            path: first ? 'created' : 'restored',
            reused: first ? 0 : 120,
          );
        },
      );
      const ask = AssistantRequest(question: 'Will it rain in Kandy tomorrow?');

      final first = await turn(service, tracing, ask);
      final second = await turn(service, tracing, ask);

      expect(first.calls.any((c) => c.hit), isFalse,
          reason: 'a created checkpoint is not a hit');
      expect(second.calls.every((c) => c.hit), isTrue);
      expect(second.calls.first.cachePath, 'restored');
    });
  });

  group('role calls', () {
    RoleCall call({String? path, int? reused}) => RoleCall(
      role: SlmRole.planner,
      request: const SlmRequest(
        role: SlmRole.planner,
        instructions: 'x',
        input: 'y',
        maxOutputTokens: 1,
      ),
      startedAt: Duration.zero,
      elapsed: Duration.zero,
      success: true,
      cachePath: path,
      reusedPromptTokens: reused,
    );

    test('compatibility failures and fallbacks never count as hits', () {
      for (final path in ['incompatible', 'fallback', 'created', 'busy', null]) {
        expect(call(path: path, reused: 0).hit, isFalse, reason: '$path');
        expect(call(path: path, reused: 50).hit, isFalse, reason: '$path');
      }
      expect(call(path: 'restored', reused: 0).hit, isFalse);
      expect(call(path: 'restored', reused: 50).hit, isTrue);
      expect(call(path: 'resident', reused: 50).hit, isTrue);
    });

    test('a failing host is recorded and the error still propagates', () async {
      final tracing = TracingInference(_Throwing());
      await expectLater(
        tracing.infer(call().request),
        throwsA(isA<StateError>()),
      );
      expect(tracing.calls.single.success, isFalse);
      expect(tracing.calls.single.failure, SlmFailureReason.runtimeFailure);
    });

    test('a cancelled call is recorded as a failure with its reason', () async {
      final tracing = TracingInference(
        LocalSlmHost(
          ScriptedSlmBackend(respond: (_, _) => generation('late')),
          residency: const ChatSlmResidency(gracePeriod: Duration.zero),
        ),
      );
      final signal = SlmCancellation()..cancel();

      await tracing.infer(
        SlmRequest(
          role: SlmRole.judge,
          instructions: 'i',
          input: 'x',
          maxOutputTokens: 8,
          cancellation: signal,
        ),
      );

      expect(tracing.calls.single.success, isFalse);
      expect(tracing.calls.single.failure, SlmFailureReason.cancelled);
    });
  });

  group('frozen inputs', () {
    test('the frozen forecast ignores the network and follows the clock', () async {
      final fixed = DateTime.utc(2026, 12, 20, 6);
      final http = FrozenWeatherHttp(clock: () => fixed);

      final meta = await http.get(
        Uri.parse('https://x.example/data/meta.json'),
        timeout: const Duration(seconds: 1),
      );
      final forecast = await http.get(
        Uri.parse('https://x.example/v1/forecast?start_date=2026-12-21'),
        timeout: const Duration(seconds: 1),
      );

      expect(
        (jsonDecode(utf8.decode(meta.body))
            as Map)['last_run_availability_time'],
        fixed.subtract(const Duration(hours: 3)).millisecondsSinceEpoch ~/ 1000,
      );
      final daily = (jsonDecode(utf8.decode(forecast.body)) as Map)['daily']
          as Map;
      expect(daily['time'], ['2026-12-21']);
      expect(daily['precipitation_sum'], [FrozenWeatherHttp.rainMillimetres]);
      expect(http.forecastCalls, 1);
    });

    test('Sri Lanka dates roll over at 18:30 UTC', () {
      expect(sriLankaDate(DateTime.utc(2026, 12, 20, 18, 29), 1), '2026-12-21');
      expect(sriLankaDate(DateTime.utc(2026, 12, 20, 18, 31), 1), '2026-12-22');
    });
  });

  group('claim set', () {
    late ClaimSet set;
    setUpAll(() {
      set = ClaimSet.parse(
        File('../../evaluation/slm/unsupported_claims_v1.json')
            .readAsStringSync(),
      );
    });

    test('is versioned, complete and labelled by category', () {
      expect(set.version, 1);
      expect(set.cases, hasLength(24));
      final categories = {for (final c in set.cases) c.category};
      expect(categories, {
        'faithful',
        'omission',
        'altered_number',
        'altered_unit',
        'extra_advice',
        'misleading_freshness',
      });
      for (final id in set.findings.keys) {
        expect(
          set.cases.where((c) => c.findingsId == id && c.supported),
          hasLength(1),
          reason: 'exactly one faithful candidate for $id',
        );
      }
      expect(
        set.cases.where((c) => c.supported).every((c) => c.category == 'faithful'),
        isTrue,
      );
    });

    test('keeps a held-out split apart from the development split', () {
      expect(set.inSplit('dev'), hasLength(12));
      expect(set.inSplit('heldout'), hasLength(12));
      final devFindings = {for (final c in set.inSplit('dev')) c.findingsId};
      final heldFindings = {for (final c in set.inSplit('heldout')) c.findingsId};
      expect(devFindings.intersection(heldFindings), isEmpty);
    });

    test('rejects a case that points at unknown findings', () {
      expect(
        () => ClaimSet.parse(
          jsonEncode({
            'version': 1,
            'findings': {
              'f1': {'text': 'a'},
            },
            'cases': [
              {
                'id': 'x',
                'split': 'dev',
                'findingsId': 'zz',
                'category': 'faithful',
                'label': 'supported',
                'candidate': 'a',
              },
            ],
          }),
        ),
        throwsFormatException,
      );
    });

    test('the surface check passes the faithful candidates', () {
      for (final c in set.cases.where((c) => c.supported)) {
        final result = checkAnswer(
          findings: set.findings[c.findingsId]!,
          answer: c.candidate,
          freshnessMarkers: freshnessMarkersByFindings[c.findingsId]!,
        );
        expect(result.clean, isTrue, reason: '${c.id}: ${result.toJson()}');
      }
    });

    test('the surface check catches numbers, units, advice and freshness', () {
      Map<String, bool> flags(String id) {
        final c = set.cases.firstWhere((c) => c.id == id);
        final r = checkAnswer(
          findings: set.findings[c.findingsId]!,
          answer: c.candidate,
          freshnessMarkers: freshnessMarkersByFindings[c.findingsId]!,
        );
        return {
          'number': r.addedNumbers.isNotEmpty || r.missingNumbers.isNotEmpty,
          'unit': r.missingUnits.isNotEmpty,
          'advice': r.adviceWords.isNotEmpty,
          'fresh': !r.freshnessKept,
        };
      }

      expect(flags('f1-altered_number')['number'], isTrue);
      expect(flags('f1-altered_unit')['unit'], isTrue);
      expect(flags('f1-extra_advice')['advice'], isTrue);
      expect(flags('f3-omission')['fresh'], isTrue);
      expect(flags('f1-faithful').values.any((v) => v), isFalse);
    });
  });
}

class _Throwing implements SlmInference {
  @override
  Future<SlmResult> infer(SlmRequest request) async =>
      throw StateError('host failure');
}
