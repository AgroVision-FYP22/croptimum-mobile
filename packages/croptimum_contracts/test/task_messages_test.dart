import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  String uuid(int n) =>
      '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

  Correlation correlation({int attempt = 1, int invocation = 3}) => Correlation(
    sessionId: SessionId.parse(uuid(1)),
    turnId: TurnId.parse(uuid(2)),
    revision: 1,
    taskId: TaskId.parse('t1'),
    invocationId: InvocationId.parse(uuid(invocation)),
    requestId: RequestId.parse(uuid(100 + attempt)),
    attempt: attempt,
    op: OperationId.parse('weather.forecast'),
    site: Site.local,
    implId: 'weather.forecast@local',
    inputDigest: Sha256.parse('b2' * 32),
  );

  final at = Instant.parse('2026-12-16T08:30:00.000Z');
  final date = LocalDate.parse('2026-12-17');
  final noRain = Forecast(date: date, zone: 'Asia/Colombo');
  final results = TaskResultCodec(PayloadRegistry(PayloadRegistry.builtIn));

  Gap gap(String task) =>
      Gap(code: 'rain_not_reported', taskId: TaskId.parse(task));

  TaskPartial partial(List<Gap> gaps) => TaskPartial(
    correlation: correlation(),
    reads: const [],
    producedAt: at,
    implementationVersion: '1',
    payload: noRain,
    evidence: const [],
    gaps: gaps,
  );

  test('a partial result must say what is missing, about its own task', () {
    expect(partial([gap('t1')]).gaps, hasLength(1));
    expect(() => partial([]), throwsFormatException);
    expect(() => partial([gap('t2')]), throwsFormatException);
  });

  test('a cancellation cannot be written as a failure', () {
    expect(
      () => TaskFailed(
        correlation: correlation(),
        reads: const [],
        producedAt: at,
        implementationVersion: '1',
        error: TaskError(code: ErrorCode.cancelled),
      ),
      throwsFormatException,
    );
  });

  test('a missing rain value stays missing, never zero', () {
    final json = results.toJson(partial([gap('t1')]));
    final payload = (json['payload']! as Map)['value'] as Map;
    expect(payload.keys, isNot(contains('rainMm')));

    final decoded = JsonReader.read(json, results.read);
    expect((decoded.payload! as Forecast).rainMm, isNull);
    expect(decoded, partial([gap('t1')]));
  });

  test('a forecast rejects impossible values', () {
    Forecast build({String? rain, String? low, String? high}) => Forecast(
      date: date,
      zone: 'Asia/Colombo',
      rainMm: rain == null ? null : Decimal.parse(rain),
      lowC: low == null ? null : Decimal.parse(low),
      highC: high == null ? null : Decimal.parse(high),
    );

    expect(build(rain: '0').rainMm, Decimal.parse('0'));
    expect(() => build(rain: '-0.1'), throwsFormatException);
    expect(() => build(low: '30', high: '29.9'), throwsFormatException);
  });

  test('dates must exist', () {
    expect(LocalDate.parse('2028-02-29').toString(), '2028-02-29');
    for (final text in ['2027-02-29', '2026-12-7', '2026-12-17T00:00']) {
      expect(() => LocalDate.parse(text), throwsFormatException, reason: text);
    }
  });

  group('a request', () {
    final request = TaskRequest(
      correlation: correlation(),
      inputs: {'date': LocalDateValue(date)},
      reads: const [],
      deadlineAt: at,
      language: Language.ta,
    );

    test('expires at its deadline', () {
      expect(
        request.isExpired(at.add(const Duration(milliseconds: -1))),
        false,
      );
      expect(request.isExpired(at), true);
    });

    test('keeps its deadline on a retry', () {
      final retry = request.nextAttempt(correlation(attempt: 2));

      expect(retry.deadlineAt, at);
      expect(retry.inputs, request.inputs);
      expect(retry.correlation.attempt, 2);
    });

    test('refuses a retry that is not a later attempt', () {
      for (final next in [
        correlation(),
        correlation(attempt: 2, invocation: 4),
      ]) {
        expect(() => request.nextAttempt(next), throwsArgumentError);
      }
    });

    test('cannot be changed after it is built', () {
      expect(() => request.inputs.clear(), throwsUnsupportedError);
    });
  });

  test('payload registry rejects duplicates and unregistered values', () {
    expect(
      () => PayloadRegistry([
        ...PayloadRegistry.builtIn,
        PayloadRegistry.builtIn.first,
      ]),
      throwsArgumentError,
    );
    expect(() => PayloadRegistry([]).toJson(noRain), throwsArgumentError);
  });
}
