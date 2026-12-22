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

    test('reports a declined request apart from an unreadable response', () {
      Matcher failsWith(PlannerFailureCode code) => throwsA(
        isA<PlannerException>().having((error) => error.code, 'code', code),
      );
      expect(
        () => decoder.decode('{"v":1,"action":"unsupported"}'),
        failsWith(PlannerFailureCode.unsupportedRequest),
      );
      expect(
        () => decoder.decode('{"v":1,"action":"unsupported","slot":"date"}'),
        failsWith(PlannerFailureCode.invalidResponse),
      );
      expect(
        () => decoder.decode('{"v":1,"action":"other"}'),
        failsWith(PlannerFailureCode.invalidResponse),
      );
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
      final inference = _FakeInference(
        const SlmSuccess(dispatchJson, _metrics),
      );
      final planner = LocalSlmPlanner(inference: inference);

      final proposal = await planner.propose(
        request(cancellation: Completer<void>().future),
      );

      expect(inference.requests, hasLength(1));
      expect(inference.requests.single.role, SlmRole.planner);
      expect(inference.requests.single.maxOutputTokens, 512);
      expect(inference.requests.single.fixedInstructionPrefix, isNotEmpty);
      expect(
        inference.requests.single.instructions,
        startsWith(inference.requests.single.fixedInstructionPrefix!),
      );
      expect(inference.requests.single.outputConstraint, 'json');
      final grammar = inference.requests.single.outputGrammar;
      expect(grammar, contains('weather.forecast'));
      expect(grammar, isNot(contains('tomato field tomorrow')));
      expect(
        inference.requests.single.instructions,
        contains('Allowed operations'),
      );
      expect(
        inference.requests.single.input,
        contains('tomato field tomorrow'),
      );
      expect(inference.requests.single.input, startsWith('"'));
      expect(inference.requests.single.cancellation, isNotNull);
      expect(proposal.tasks.single.operationId.value, 'weather.forecast');
    });

    test('forwards streamed output before returning the proposal', () async {
      final chunks = <String>[];
      final planner = LocalSlmPlanner(
        inference: _FakeInference(const SlmSuccess(dispatchJson, _metrics)),
        onOutput: chunks.add,
      );

      final proposal = await planner.propose(
        request(cancellation: Completer<void>().future),
      );

      expect(chunks.join(), dispatchJson);
      expect(chunks.length, greaterThan(1));
      expect(proposal.tasks.single.operationId.value, 'weather.forecast');
    });

    test(
      'does not call the model when the request deadline has passed',
      () async {
        final inference = _FakeInference(
          const SlmSuccess(dispatchJson, _metrics),
        );
        final planner = LocalSlmPlanner(inference: inference);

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
        expect(inference.requests, isEmpty);
      },
    );

    test('stops waiting when cancellation is requested', () async {
      final cancellation = Completer<void>();
      final inference = _FakeInference.pending();
      final planner = LocalSlmPlanner(inference: inference);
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
      expect(inference.requests.single.cancellation!.isCancelled, isTrue);
    });

    test(
      'maps SLM timeout and unavailable failures to Planner failures',
      () async {
        for (final failure in [
          SlmFailureReason.timedOut,
          SlmFailureReason.unavailable,
        ]) {
          final planner = LocalSlmPlanner(
            inference: _FakeInference(SlmFailure(failure, _metrics)),
          );
          await expectLater(
            planner.propose(request(cancellation: Completer<void>().future)),
            throwsA(
              isA<PlannerException>().having(
                (error) => error.code,
                'code',
                failure == SlmFailureReason.timedOut
                    ? PlannerFailureCode.deadlineExceeded
                    : PlannerFailureCode.inferenceFailed,
              ),
            ),
          );
        }
      },
    );
  });
}

const _metrics = SlmMetrics(elapsed: Duration.zero, queue: Duration.zero);

class _FakeInference implements SlmInference {
  _FakeInference(this.result) : _pending = null;

  _FakeInference.pending()
    : result = const SlmSuccess('', _metrics),
      _pending = Completer<SlmResult>();

  final SlmResult result;
  final Completer<SlmResult>? _pending;
  final requests = <SlmRequest>[];

  @override
  Future<SlmResult> infer(SlmRequest request) {
    requests.add(request);
    final pending = _pending;
    if (pending != null) return pending.future;
    if (result case SlmSuccess(:final output)) {
      final chunkSize = (output.length / 8).ceil();
      for (var start = 0; start < output.length; start += chunkSize) {
        final end = start + chunkSize < output.length
            ? start + chunkSize
            : output.length;
        request.onOutput?.call(output.substring(start, end));
      }
    }
    return Future.value(result);
  }
}
