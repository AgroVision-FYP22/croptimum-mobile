import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

PlanningRequest request({
  DateTime? deadline,
  required Future<void> cancellation,
}) {
  final turn = mobileTurn();
  return PlanningRequest(
    turn: turn,
    question: 'Can I prepare the tomato field tomorrow?',
    catalog: catalogFor(turn),
    inputs: planningInputs(),
    locale: 'en-LK',
    deadline: deadline ?? DateTime.now().add(const Duration(seconds: 5)),
    cancellation: cancellation,
  );
}

const dispatchJson =
    '{"v":1,"action":"dispatch","tasks":[{"id":"t1","op":"weather.forecast","inputs":{"date":{"from":"turn","id":"date","type":"Date"}},"optional":false}]}';

void main() {
  group('PlannerProposalDecoder', () {
    const decoder = PlannerProposalDecoder();

    test('decodes a compact typed task graph', () {
      final proposal = decoder.decode(dispatchJson);

      expect(proposal.action, PlannerAction.dispatch);
      expect(proposal.tasks, hasLength(1));
      expect(proposal.tasks.single.operationId.value, 'weather.forecast');
      expect(proposal.tasks.single.inputs['date']!.sourceId, 'date');
    });

    test('decodes clarification as a slot reference, not free text', () {
      final proposal = decoder.decode(
        '{"v":1,"action":"clarify","slot":"field_location"}',
      );

      expect(proposal.action, PlannerAction.clarify);
      expect(proposal.clarificationSlot, 'field_location');
      expect(proposal.tasks, isEmpty);
    });

    test('rejects duplicate JSON keys rather than accepting last value', () {
      expect(
        () => decoder.decode('{"v":1,"v":1,"action":"clarify","slot":"date"}'),
        throwsA(isA<PlannerException>()),
      );
    });

    test('rejects unknown fields and execution placement suggestions', () {
      expect(
        () => decoder.decode(
          '{"v":1,"action":"clarify","slot":"date","site":"cloud"}',
        ),
        throwsA(isA<PlannerException>()),
      );
    });

    test('rejects oversized model output before decoding', () {
      expect(
        () => decoder.decode(dispatchJson, maxBytes: 8),
        throwsA(isA<PlannerException>()),
      );
    });

    test('rejects untyped or malformed input bindings', () {
      expect(
        () => decoder.decode(
          '{"v":1,"action":"dispatch","tasks":[{"id":"t1","op":"weather.forecast","inputs":{"date":{"from":"task","id":"missing"}},"optional":false}]}',
        ),
        throwsA(isA<PlannerException>()),
      );
    });
  });

  group('LocalSlmPlanner', () {
    test('uses one bounded inference and passes the result through validation boundary', () async {
      final generator = _FakeGenerator(dispatchJson);
      final planner = LocalSlmPlanner(generator: generator);

      final proposal = await planner.propose(
        request(cancellation: Completer<void>().future),
      );

      expect(generator.requests, hasLength(1));
      expect(generator.requests.single.maxOutputTokens, 512);
      expect(generator.requests.single.prompt, contains('Allowed operations'));
      expect(proposal.tasks.single.operationId.value, 'weather.forecast');
    });

    test(
      'does not call the model when the request deadline has passed',
      () async {
        final generator = _FakeGenerator(dispatchJson);
        final planner = LocalSlmPlanner(generator: generator);

        await expectLater(
          planner.propose(
            request(
              deadline: DateTime.now().subtract(const Duration(seconds: 1)),
              cancellation: Completer<void>().future,
            ),
          ),
          throwsA(
            isA<PlannerException>().having(
              (error) => error.code,
              'code',
              PlannerFailureCode.deadlineExceeded,
            ),
          ),
        );
        expect(generator.requests, isEmpty);
      },
    );

    test('stops waiting when cancellation is requested', () async {
      final cancellation = Completer<void>();
      final generator = _FakeGenerator.pending();
      final planner = LocalSlmPlanner(generator: generator);
      final future = planner.propose(
        request(cancellation: cancellation.future),
      );

      cancellation.complete();

      await expectLater(
        future,
        throwsA(
          isA<PlannerException>().having(
            (error) => error.code,
            'code',
            PlannerFailureCode.cancelled,
          ),
        ),
      );
    });
  });
}

class _FakeGenerator implements PlannerTextGenerator {
  _FakeGenerator(this.response) : _pending = null;

  _FakeGenerator.pending() : response = '', _pending = Completer<String>();

  final String response;
  final Completer<String>? _pending;
  final requests = <PlannerInferenceRequest>[];

  @override
  Future<String> generate(PlannerInferenceRequest request) {
    requests.add(request);
    return _pending?.future ?? Future.value(response);
  }
}
