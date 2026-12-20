import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/matchers.dart';
import '../support/samples.dart';

void main() {
  test('matches its golden fixture and round trips', () {
    final json = fixture('correlation');
    expect(wire(sampleCorrelation().toJson()), json);
    expect(wire(Correlation.fromJson(json).toJson()), json);
  });

  test('decoder rejects bad values', () {
    final cases = <String, Object>{
      'v': 2,
      'taskId': 't9',
      'op': 'lookup',
      'attempt': 0,
      'revision': 0,
      'site': 'edge',
      'turnId': '',
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      final json = fixture('correlation')..[key] = value;
      expect(
        () => Correlation.fromJson(json),
        throwsDecodeAt('\$.$key'),
        reason: key,
      );
    }
  });

  test('decoder rejects an unknown field', () {
    final json = fixture('correlation')..['sessionId'] = 's';
    expect(() => Correlation.fromJson(json), throwsDecodeAt(r'$.sessionId'));
  });

  test('constructor rejects bad values', () {
    Correlation build({
      String taskId = 't1',
      String op = 'disease.lookup',
      int attempt = 1,
      int revision = 1,
    }) => Correlation(
      turnId: 'turn',
      revision: revision,
      taskId: taskId,
      attempt: attempt,
      requestId: 'request',
      op: op,
      site: ExecutionSite.local,
      implId: 'impl',
    );

    expect(() => build(taskId: 't0'), throwsArgumentError);
    expect(() => build(op: 'Disease.lookup'), throwsArgumentError);
    expect(() => build(attempt: 0), throwsArgumentError);
    expect(() => build(revision: 0), throwsArgumentError);
  });
}
