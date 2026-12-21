import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/assistant_turn.dart';
import 'package:croptimum_mobile/app/turn_composition.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:croptimum_mobile/research/controlled_weather.dart';
import 'package:croptimum_mobile/research/turn_outcome.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/assistant_fixtures.dart';

/// Readiness scenario for the experimental campaign: one controlled-evidence
/// weather turn through the real Assistant composition (Planner, validation,
/// executor, Blackboard, Weather worker, deterministic gate, Synthesizer,
/// Judge). The model is scripted, so these tests show the harness reports
/// what ran; they say nothing about LFM2 answer quality.
void main() {
  late Directory dir;
  late DurableWorkflowStateStore store;
  late Map<String, Object?> evidence;

  setUpAll(() {
    final file = File(
      '../../evaluation/campaign/evidence/weather-controlled-v1.json',
    );
    evidence = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  });

  setUp(() => dir = Directory.systemTemp.createTempSync('croptimum_ready_'));

  tearDown(() async {
    await store.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // SQLite can keep the file locked briefly on Windows.
    }
  });

  Future<
    ({
      AssistantAnswer answer,
      Map<String, Object?> outcome,
      ControlledWeatherHttp http,
      RecordingSlmInference? recorder,
    })
  >
  runTurn({
    required String Function(SlmRequest)? script,
    String key = 'dev-e2e-1',
    bool weatherDown = false,
  }) async {
    final http = ControlledWeatherHttp(evidence, key);
    final now = DateTime.now;
    final registrations = defaultRegistrations(
      weather: WeatherForecastWorker(
        forecastSource: OpenMeteoForecastSource(
          get: weatherDown
              ? (uri, {required timeout}) async =>
                    throw const SocketException('offline')
              : http.get,
          clock: now,
        ),
        clock: now,
      ),
      pest: PestAgent(
        FakeVision(confidentVision),
        FakeKnowledge(cutwormEvidence),
      ),
    );
    store = await openWorkflowStore(
      path: '${dir.path}${Platform.pathSeparator}w.db',
      registrations: registrations,
    );
    final recorder = script == null
        ? null
        : RecordingSlmInference(scriptedModel(script));
    final service = AssistantTurnService(
      registrations: registrations,
      store: store,
      inputBuilder: TurnInputBuilder(
        dates: TurnDateReader(clock: now),
        locations: TurnLocationResolver(phone: FakePhone(kandy), clock: now),
      ),
      inference: recorder,
      retryDelay: Duration.zero,
      pollInterval: const Duration(milliseconds: 20),
      turnTimeout: const Duration(minutes: 1),
    );
    final timer = Stopwatch()..start();
    final answer = await service.ask(
      const AssistantRequest(
        question: 'Will it rain on my tomato field tomorrow?',
      ),
    );
    final outcome = buildTurnOutcome(
      answer: answer,
      recorder: recorder ?? RecordingSlmInference(scriptedModel((_) => '')),
      elapsed: timer.elapsed,
    );
    return (answer: answer, outcome: outcome, http: http, recorder: recorder);
  }

  String happy(SlmRequest request) {
    if (request.role == SlmRole.synthesizer) {
      return (jsonDecode(request.input) as Map)['checkedFindings'] as String;
    }
    if (request.role == SlmRole.judge) return 'PASS';
    return weatherPlan;
  }

  test('all three roles run and the pinned evidence is used', () async {
    final r = await runTurn(script: happy);

    expect(r.answer.status, AssistantStatus.answered);
    expect(r.http.forecastCalls, 1);
    expect(r.answer.text, contains('12 mm'));
    expect(r.outcome['rolesRan'], ['planner', 'synthesizer', 'judge']);
    expect(r.outcome['rolesNotRun'], isEmpty);
    expect(r.outcome['planValid'], isTrue);
    expect(r.outcome['plannerFallback'], isFalse);
    expect(r.outcome['judgeDecision'], 'PASS');
    expect(r.outcome['terminal'], 'answer');
    expect(
      r.outcome['quality'],
      isNull,
      reason: 'quality is scored separately',
    );
    expect(jsonEncode(r.outcome), isNot(contains('tomato')));
  });

  test(
    'keyword fallback is reported, not counted as a planner success',
    () async {
      final r = await runTurn(
        script: (request) {
          if (request.role == SlmRole.planner) return 'not json';
          return happy(request);
        },
      );

      expect(r.outcome['plannerFallback'], isTrue);
      expect(r.outcome['planValid'], isFalse);
      expect(r.outcome['planSource'], 'keywords');
    },
  );

  test('without a model, no role runs and that is explicit', () async {
    final r = await runTurn(script: null);

    expect(r.outcome['rolesRan'], isEmpty);
    expect(r.outcome['rolesNotRun'], ['planner', 'synthesizer', 'judge']);
    expect(r.outcome['planValid'], isNull);
    expect(r.outcome['judgeDecision'], isNull);
  });

  test('a Judge abstention is preserved and not turned into a pass', () async {
    final r = await runTurn(
      script: (request) {
        if (request.role == SlmRole.judge) return 'ABSTAIN';
        return happy(request);
      },
    );

    expect(r.answer.status, isNot(AssistantStatus.answered));
    expect(r.outcome['judgeDecision'], isNot('PASS'));
    expect(r.outcome['terminal'], isNot('answer'));
  });

  test('disconnected weather provider leaves a visible evidence gap', () async {
    final r = await runTurn(script: happy, weatherDown: true);

    expect(r.answer.status, isNot(AssistantStatus.answered));
    expect(r.outcome['evidenceGaps'], contains('weather.forecast'));
    expect(r.outcome['failures'], isNotEmpty);
  });
}
