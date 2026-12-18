import 'package:croptimum_agent_runtime/croptimum_agent_runtime.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);

  TaskRequest request(String operation) => TaskRequest(
    correlation: TaskCorrelation(
      turnId: 'turn-1',
      revision: 1,
      taskId: 't1',
      invocationId: 'invocation-1',
      requestId: 'request-1',
      attempt: 2,
      operationId: OperationId(operation),
      implementationId: 'impl',
      site: ExecutionSite.local,
      inputDigest: 'digest',
      contractVersion: 1,
      policyVersion: 'policy-1',
    ),
    inputs: const {},
    reads: const [
      ConsumedInputVersion(key: 'date', version: 1, digest: 'date-1'),
    ],
    deadline: now.add(const Duration(minutes: 1)),
    locale: 'en-LK',
    cancellation: Future<void>.value().then(
      (_) => Future<void>.delayed(const Duration(days: 1)),
    ),
  );

  group('dispatch', () {
    test('sends a task to the runner of its operation', () async {
      final weather = _Fixed('weather');
      final pest = _Fixed('pest');
      final router = OperationRouter({
        const OperationId('weather.forecast'): weather,
        const OperationId('pest.identify'): pest,
      }, clock: () => now);

      final result = await router.run(request('pest.identify'));

      expect(result.implementationVersion, 'pest');
      expect(pest.calls, 1);
      expect(weather.calls, 0);
    });

    test('lists the operations it can run', () {
      final router = OperationRouter({
        const OperationId('a.one'): _Fixed('a'),
        const OperationId('b.two'): _Fixed('b'),
      });

      expect(router.operations.map((o) => o.value), ['a.one', 'b.two']);
    });
  });

  group('failures become results, never exceptions', () {
    test(
      'an operation nobody handles is unsupported and not retryable',
      () async {
        final router = OperationRouter({}, clock: () => now);

        final result = await router.run(request('soil.assess'));

        expect(result.status, TaskResultStatus.failed);
        expect(result.failure!.code, TaskFailureCode.unsupported);
        expect(result.failure!.retryable, isFalse);
        expect(result.failure!.safeDetail, contains('soil.assess'));
      },
    );

    test('a runner that throws becomes a badResult and is reported', () async {
      final seen = <Object>[];
      final router = OperationRouter(
        {const OperationId('a.one'): _Throwing(StateError('boom'))},
        clock: () => now,
        onRunnerError: (op, error, stack) => seen.add(error),
      );

      final result = await router.run(request('a.one'));

      expect(result.failure!.code, TaskFailureCode.badResult);
      expect(result.failure!.retryable, isFalse);
      expect(result.failure!.safeDetail, contains('StateError'));
      expect(result.failure!.safeDetail, isNot(contains('boom')));
      expect(seen.single, isA<StateError>());
    });

    test('also converts a thrown Error, not only an Exception', () async {
      final router = OperationRouter({
        const OperationId('a.one'): _Throwing(ArgumentError('bad')),
      }, clock: () => now);

      final result = await router.run(request('a.one'));

      expect(result.failure!.code, TaskFailureCode.badResult);
    });

    test('echoes the correlation and the reads', () async {
      final router = OperationRouter({}, clock: () => now);
      final asked = request('nope.nope');

      final result = await router.run(asked);

      expect(result.correlation, same(asked.correlation));
      expect(result.reads.single.key, 'date');
      expect(result.correlation.attempt, 2);
      expect(result.producedAt, now);
    });
  });

  group('building from pairs', () {
    test('accepts distinct operations', () {
      final router = OperationRouter.fromEntries([
        MapEntry(const OperationId('a.one'), _Fixed('a')),
        MapEntry(const OperationId('b.two'), _Fixed('b')),
      ]);

      expect(router.operations, hasLength(2));
    });

    test('refuses an operation claimed twice', () {
      expect(
        () => OperationRouter.fromEntries([
          MapEntry(const OperationId('a.one'), _Fixed('a')),
          MapEntry(const OperationId('a.one'), _Fixed('b')),
        ]),
        throwsArgumentError,
      );
    });

    test('cannot be changed after it is built', () {
      final runners = <OperationId, TaskRunner>{
        const OperationId('a.one'): _Fixed('a'),
      };
      final router = OperationRouter(runners);

      runners.clear();

      expect(router.operations, hasLength(1));
    });
  });
}

class _Fixed implements TaskRunner {
  _Fixed(this.name);

  final String name;
  int calls = 0;

  @override
  Future<TaskResult> run(TaskRequest request) async {
    calls++;
    return TaskResult(
      correlation: request.correlation,
      status: TaskResultStatus.failed,
      failure: const TaskFailure(
        code: TaskFailureCode.unavailable,
        retryable: true,
      ),
      producedAt: DateTime.utc(2026),
      implementationVersion: name,
    );
  }
}

class _Throwing implements TaskRunner {
  _Throwing(this.error);

  final Object error;

  @override
  Future<TaskResult> run(TaskRequest request) => throw error;
}
