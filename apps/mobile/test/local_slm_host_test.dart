import 'dart:async';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/testing.dart';
import 'package:flutter_test/flutter_test.dart';

SlmRequest request(
  SlmRole role, {
  int maxTokens = 16,
  SlmCancellation? cancellation,
  Duration? timeout,
}) => SlmRequest(
  role: role,
  instructions: 'Fixed role instructions.',
  input: 'Scoped input.',
  maxOutputTokens: maxTokens,
  cancellation: cancellation,
  timeout: timeout,
);

const answer = SlmGeneration(output: 'answer', outputTokens: 1);

void main() {
  test('reports checkpoint metrics through the host', () async {
    final backend = ScriptedSlmBackend(
      respond: (_, _) => const SlmGeneration(
        output: 'answer',
        outputTokens: 1,
        checkpointPath: 'restored',
        checkpointTime: Duration(microseconds: 42),
        reusedPromptTokens: 12,
      ),
    );
    final host = LocalSlmHost(backend)
      ..updateActivity((chatOpen: true, turnActive: false));
    addTearDown(host.close);
    final result = await host.infer(request(SlmRole.planner));
    expect(result.metrics.checkpointPath, 'restored');
    expect(result.metrics.checkpointTime, const Duration(microseconds: 42));
    expect(result.metrics.reusedPromptTokens, 12);
    expect(backend.resets, 1);
  });

  testWidgets('serializes calls and keeps one model through an active turn', (
    tester,
  ) async {
    final gate = Completer<SlmGeneration>();
    final calls = <SlmRole>[];
    final backend = ScriptedSlmBackend(
      respond: (request, _) {
        calls.add(request.role);
        return request.role == SlmRole.planner ? gate.future : answer;
      },
    );
    final host = LocalSlmHost(
      backend,
      residency: const ChatSlmResidency(gracePeriod: Duration(seconds: 1)),
    );
    host.updateActivity((chatOpen: true, turnActive: true));
    final first = host.infer(request(SlmRole.planner));
    final second = host.infer(request(SlmRole.synthesizer));
    await tester.pump();
    expect(calls, [SlmRole.planner]);
    host.updateActivity((chatOpen: false, turnActive: true));
    gate.complete(answer);
    await tester.pump();
    expect(await first, isA<SlmSuccess>());
    expect((await second).metrics.modelLoad, isNull);
    expect(calls, [SlmRole.planner, SlmRole.synthesizer]);
    expect(backend.loads, 1);
    expect(backend.resets, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(backend.unloads, 0);

    host.updateActivity((chatOpen: false, turnActive: false));
    await tester.pump(const Duration(milliseconds: 500));
    host.updateActivity((chatOpen: true, turnActive: false));
    await tester.pump(const Duration(seconds: 2));
    expect(backend.unloads, 0);
    host.updateActivity((chatOpen: false, turnActive: false));
    await tester.pump(const Duration(seconds: 1));
    expect(backend.unloads, 1);
    await host.close();
  });

  testWidgets(
    'times out queued work and waits for active cancellation cleanup',
    (tester) async {
      final gate = Completer<SlmGeneration>();
      final cancellation = SlmCancellation();
      final calls = <SlmRole>[];
      final errors = <Object>[];
      int? resetsAtNext;
      late SlmCancellation received;
      late ScriptedSlmBackend backend;
      backend = ScriptedSlmBackend(
        respond: (request, token) {
          calls.add(request.role);
          if (request.role == SlmRole.planner) {
            received = token;
            return gate.future;
          }
          resetsAtNext = backend.resets;
          return answer;
        },
      );
      final host = LocalSlmHost(
        backend,
        onBackendError: (error, _) => errors.add(error),
      )..updateActivity((chatOpen: true, turnActive: true));
      final active = host.infer(
        request(SlmRole.planner, cancellation: cancellation),
      );
      final expired = host.infer(
        request(SlmRole.judge, timeout: const Duration(seconds: 1)),
      );
      final next = host.infer(request(SlmRole.synthesizer));
      await tester.pump(const Duration(seconds: 1));
      expect((await expired as SlmFailure).reason, SlmFailureReason.timedOut);
      cancellation.cancel();
      expect(received.isCancelled, true);
      expect(calls, [SlmRole.planner]);
      gate.complete(answer);
      await tester.pump();
      expect((await active as SlmFailure).reason, SlmFailureReason.cancelled);
      expect(errors, isEmpty);
      expect(await next, isA<SlmSuccess>());
      expect(resetsAtNext, 1);
      expect(calls, [SlmRole.planner, SlmRole.synthesizer]);
      expect(backend.loads, 1);
      await host.close();
    },
  );

  test(
    'checks rendered input plus output budget and resets after an error',
    () async {
      var attempts = 0;
      final backend = ScriptedSlmBackend(
        contextTokens: 64,
        respond: (_, _) {
          attempts++;
          if (attempts == 1) throw StateError('Scripted error');
          return answer;
        },
      );
      final host = LocalSlmHost(backend)
        ..updateActivity((chatOpen: true, turnActive: false));
      addTearDown(host.close);
      final tooLong = await host.infer(request(SlmRole.planner, maxTokens: 64));
      expect((tooLong as SlmFailure).reason, SlmFailureReason.contextOverflow);
      expect(attempts, 0);
      final failed = await host.infer(request(SlmRole.planner));
      expect((failed as SlmFailure).reason, SlmFailureReason.runtimeFailure);
      expect(backend.resets, 1);
      expect(await host.infer(request(SlmRole.planner)), isA<SlmSuccess>());
      expect(backend.loads, 1);
    },
  );

  test('closing before dispatch avoids loading weights', () async {
    final backend = ScriptedSlmBackend(respond: (_, _) => answer);
    final host = LocalSlmHost(backend);
    final waiting = host.infer(request(SlmRole.planner));
    await host.close();
    expect((await waiting as SlmFailure).reason, SlmFailureReason.cancelled);
    expect(backend.loads, 0);
  });
}
