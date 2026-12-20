import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../fakes/test_payload.dart';
import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

final DateTime producedAt = DateTime.utc(2026, 12, 14, 10, 0, 5, 250);

TestPayload payload() => TestPayload('guidance', claims: [sampleClaim()]);

TaskResult ok({
  List<EvidenceReference>? evidence,
  List<String> gaps = const [],
}) => TaskResult.ok(
  correlation: sampleCorrelation(),
  payload: payload(),
  evidence: evidence ?? [sampleEvidence()],
  gaps: gaps,
  producedAt: producedAt,
  implementationVersion: '1.0.0',
);

TaskResult partial({List<String> gaps = const ['disease.no_guidance']}) =>
    TaskResult.partial(
      correlation: sampleCorrelation(),
      payload: payload(),
      evidence: [sampleEvidence()],
      gaps: gaps,
      producedAt: producedAt,
      implementationVersion: '1.0.0',
    );

TaskResult failed({TaskErrorCode code = TaskErrorCode.unavailable}) =>
    TaskResult.failed(
      correlation: sampleCorrelation(),
      error: TaskError(code),
      producedAt: producedAt,
      implementationVersion: '1.0.0',
    );

TaskResult cancelled({TaskError? error}) => TaskResult.cancelled(
  correlation: sampleCorrelation(),
  error: error,
  producedAt: producedAt,
  implementationVersion: '1.0.0',
);

TaskResult decode(Map<String, Object?> json) =>
    TaskResult.fromJson(json, testDecoders);

Map<String, Object?> success() => fixture('task_result');
Map<String, Object?> failure() => wire(failed().toJson());
Map<String, Object?> cancellation() => wire(cancelled().toJson());

void rejects(Map<String, Object?> json, String path) =>
    expect(() => decode(json), throwsDecodeAt(path));

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('task_result');
    expect(wire(partial().toJson()), json);
    expect(wire(decode(json).toJson()), json);
  });

  test('round trips every status', () {
    for (final result in [ok(), partial(), failed(), cancelled()]) {
      final json = wire(result.toJson());
      expect(decode(json).status, result.status);
      expect(wire(decode(json).toJson()), json);
    }
  });

  test('omits the payload of a failure and the error of a success', () {
    expect(failed().toJson().keys, isNot(contains('payload')));
    expect(failed().toJson().keys, isNot(contains('payloadType')));
    expect(ok().toJson().keys, isNot(contains('error')));
  });

  test('gives a cancelled result the cancelled code', () {
    expect(cancelled().error!.code, TaskErrorCode.cancelled);
  });

  group('constructor', () {
    test('rejects a partial result without gaps', () {
      expect(() => partial(gaps: []), throwsArgumentError);
    });

    test('rejects a failure with the cancelled code', () {
      expect(() => failed(code: TaskErrorCode.cancelled), throwsArgumentError);
    });

    test('rejects a cancellation with another code', () {
      expect(
        () => cancelled(error: TaskError(TaskErrorCode.timeout)),
        throwsArgumentError,
      );
    });

    test('rejects a claim that cites missing evidence', () {
      expect(() => ok(evidence: []), throwsArgumentError);
    });

    test('rejects duplicate evidence ids', () {
      expect(
        () => ok(evidence: [sampleEvidence(), sampleEvidence()]),
        throwsArgumentError,
      );
    });

    test('rejects a badly formed gap code', () {
      expect(() => ok(gaps: ['no guidance']), throwsArgumentError);
    });

    test('rejects more than 32 gaps', () {
      expect(
        () => ok(gaps: List.filled(33, 'disease.no_guidance')),
        throwsArgumentError,
      );
    });
  });

  group('decoder', () {
    test('rejects ok and partial without a payload', () {
      for (final status in ['ok', 'partial']) {
        rejects(
          success()
            ..['status'] = status
            ..remove('payload')
            ..remove('payloadType'),
          r'$.payload',
        );
      }
    });

    test('rejects ok and partial with an error', () {
      for (final status in ['ok', 'partial']) {
        rejects(
          success()
            ..['status'] = status
            ..['error'] = {'code': 'timeout'},
          r'$.error',
        );
      }
    });

    test('rejects a partial result without gaps', () {
      rejects(success()..['gaps'] = <Object?>[], r'$.gaps');
    });

    test('rejects a failure or cancellation without an error', () {
      rejects(failure()..remove('error'), r'$.error');
      rejects(cancellation()..remove('error'), r'$.error');
    });

    test('rejects a failure or cancellation with a payload', () {
      for (final json in [failure(), cancellation()]) {
        rejects(
          json
            ..['payloadType'] = 'Test'
            ..['payload'] = {'note': 'x', 'claims': <Object?>[]},
          r'$.payload',
        );
      }
    });

    test('rejects an error code that does not match the status', () {
      rejects(failure()..['error'] = {'code': 'cancelled'}, r'$.error.code');
      rejects(cancellation()..['error'] = {'code': 'timeout'}, r'$.error.code');
    });

    test('rejects a claim that cites missing evidence', () {
      rejects(success()..['evidence'] = <Object?>[], r'$.payload');
    });

    test('rejects duplicate evidence ids', () {
      final json = success();
      final evidence = json['evidence']! as List<Object?>;
      evidence.add(evidence.first);
      rejects(json, r'$.evidence[1].id');
    });

    test('rejects an unknown payload type', () {
      rejects(success()..['payloadType'] = 'Soil', r'$.payloadType');
    });

    test('rejects a payload type without a payload and the reverse', () {
      rejects(success()..remove('payload'), r'$.payload');
      rejects(success()..remove('payloadType'), r'$.payloadType');
    });

    test('rejects a badly formed gap code', () {
      rejects(success()..['gaps'] = ['Nope'], r'$.gaps[0]');
    });

    test('rejects missing lists and unknown fields', () {
      rejects(success()..remove('evidence'), r'$.evidence');
      rejects(success()..remove('gaps'), r'$.gaps');
      rejects(success()..['reads'] = <Object?>[], r'$.reads');
    });
  });

  group('producedAt', () {
    TaskResult at(DateTime time) => TaskResult.failed(
      correlation: sampleCorrelation(),
      error: TaskError(TaskErrorCode.timeout),
      producedAt: time,
      implementationVersion: '1.0.0',
    );

    test('round trips at both ends of the year range', () {
      for (final time in boundaryTimestamps) {
        final json = wire(at(time).toJson());
        expect(wire(decode(json).toJson()), json);
      }
    });

    test('rejects years outside 0000 to 9999', () {
      for (final time in outOfRangeTimestamps) {
        expect(() => at(time), throwsArgumentError);
      }
    });
  });
}
