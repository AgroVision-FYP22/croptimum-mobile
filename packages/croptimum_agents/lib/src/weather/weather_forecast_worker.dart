import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'constants.dart';
import 'forecast_source.dart';
import 'observation_source.dart';

/// Runs `weather.forecast`: validate the inputs, ask the forecast source, add
/// a fresh sensor reading if one exists, and return a checked result.
///
/// No language model is involved. A provider outage is reported as a failure
/// with a reason, never as an empty success.
class WeatherForecastWorker implements TaskRunner {
  WeatherForecastWorker({
    required this.forecastSource,
    this.observationSources = const [],
    DateTime Function()? clock,
    this.policy = const FreshnessPolicy(),
    this.observationMaxAge = defaultMaxObservationAge,
  }) : _clock = clock ?? DateTime.now;

  final ForecastSource forecastSource;

  /// Sensor sources, tried in order. Empty today; IoT stations plug in here.
  final List<ObservationSource> observationSources;
  final FreshnessPolicy policy;
  final Duration observationMaxAge;
  final DateTime Function() _clock;

  @override
  Future<TaskResult> run(TaskRequest request) async {
    final correlation = request.correlation;
    if (correlation.operationId != weatherForecastOperation) {
      return _failed(
        request,
        TaskFailureCode.unsupported,
        'Not a forecast task.',
      );
    }
    final now = _clock().toUtc();
    if (!request.deadline.isAfter(now)) {
      return _failed(request, TaskFailureCode.timeout, 'The deadline passed.');
    }

    final location = _location(request);
    final date = _date(request);
    if (location == null) {
      return _failed(
        request,
        TaskFailureCode.invalidInput,
        'Location is missing or invalid.',
      );
    }
    if (date == null) {
      return _failed(
        request,
        TaskFailureCode.invalidInput,
        'Date is missing or invalid.',
      );
    }
    if (!_inHorizon(date, now)) {
      return _failed(
        request,
        TaskFailureCode.unsupported,
        'Only today and the next $weatherHorizonDays days can be forecast.',
      );
    }

    final SourceForecast source;
    try {
      source = await _race(
        forecastSource.fetch(
          ForecastQuery(location: location.rounded(), date: date),
          deadline: request.deadline,
        ),
        request.cancellation,
      );
    } on _Cancelled {
      return _failed(
        request,
        TaskFailureCode.cancelled,
        'Cancelled.',
        status: TaskResultStatus.cancelled,
      );
    } on ForecastSourceException catch (error) {
      return _failed(
        request,
        error.code,
        error.detail,
        retryAfter: error.retryAfter,
        gaps: const [gapForecastUnavailable],
      );
    }

    final observation = await _observation(location, now);
    final forecast = WeatherForecast(
      date: source.date,
      utcOffsetSeconds: source.utcOffsetSeconds,
      rainTenthsMm: source.rainTenthsMm,
      minTenthsC: source.minTenthsC,
      maxTenthsC: source.maxTenthsC,
      observation: observation,
    );

    final produced = _clock().toUtc();
    final evidence = [
      _forecastEvidence(
        correlation.taskId,
        source,
        forecast,
        location,
        produced,
      ),
      if (observation != null)
        _observationEvidence(correlation.taskId, observation, produced),
    ];
    final gaps = [
      if (forecast.rainTenthsMm == null) gapRainNotReported,
      if (forecast.minTenthsC == null || forecast.maxTenthsC == null)
        gapTemperatureNotReported,
    ];
    return TaskResult(
      correlation: correlation,
      status: gaps.isEmpty
          ? TaskResultStatus.succeeded
          : TaskResultStatus.partial,
      payload: TypedValue(type: forecastValueType, value: forecast),
      reads: request.reads,
      evidence: evidence,
      gaps: gaps,
      outputDigest: canonicalDigest(forecast.toCanonical()),
      producedAt: produced,
      implementationVersion: weatherImplementationVersion,
    );
  }

  GeoLocation? _location(TaskRequest request) {
    final input = request.inputs[weatherLocationPort];
    if (input == null || input.type != locationValueType) return null;
    final value = input.value;
    return value is GeoLocation ? value : null;
  }

  String? _date(TaskRequest request) {
    final input = request.inputs[weatherDatePort];
    if (input == null || input.type != dateValueType) return null;
    final value = input.value;
    return value is String && isLocalDate(value) ? value : null;
  }

  /// The location's own day is within a day of UTC, so allow a day either way
  /// before the provider's stricter check.
  bool _inHorizon(String date, DateTime now) {
    String day(DateTime time) => time.toIso8601String().substring(0, 10);
    final earliest = day(now.subtract(const Duration(days: 1)));
    final latest = day(now.add(const Duration(days: weatherHorizonDays + 1)));
    return date.compareTo(earliest) >= 0 && date.compareTo(latest) <= 0;
  }

  Future<WeatherObservation?> _observation(
    GeoLocation location,
    DateTime now,
  ) async {
    for (final source in observationSources) {
      try {
        final reading = await source.latest(
          location,
          maxAge: observationMaxAge,
          now: now,
        );
        if (reading != null) return reading;
      } on Exception {
        // A broken sensor must not fail the forecast. The result simply has no
        // observation, which the answer shows as missing.
        continue;
      }
    }
    return null;
  }

  EvidenceReference _forecastEvidence(
    String taskId,
    SourceForecast source,
    WeatherForecast forecast,
    GeoLocation asked,
    DateTime now,
  ) {
    final grid = source.gridLocation ?? asked.rounded();
    EvidenceReference build(EvidenceFreshness freshness) => EvidenceReference(
      id: forecastEvidenceId,
      version: 1,
      taskId: taskId,
      sourceId: source.sourceId,
      sourceVersion: source.sourceVersion,
      kind: EvidenceKind.forecast,
      locator: 'daily/${forecast.date}',
      sha256: source.rawDigest,
      retrievedAt: source.retrievedAt,
      issuedAt: source.issuedAt,
      validFrom: forecast.dayStartUtc,
      validUntil: forecast.dayEndUtc,
      region: '${grid.latitude},${grid.longitude}',
      uncertainty: uncertaintyGridCell,
      freshness: freshness,
    );
    return build(policy.assess(build(EvidenceFreshness.unknown), now: now));
  }

  EvidenceReference _observationEvidence(
    String taskId,
    WeatherObservation reading,
    DateTime now,
  ) {
    EvidenceReference build(EvidenceFreshness freshness) => EvidenceReference(
      id: observationEvidenceId,
      version: 1,
      taskId: taskId,
      sourceId: reading.stationId,
      sourceVersion: '1',
      kind: EvidenceKind.observation,
      locator: 'station/${reading.stationId}',
      sha256: canonicalDigest(reading.toCanonical()),
      retrievedAt: now,
      issuedAt: reading.observedAt,
      validFrom: reading.observedAt,
      validUntil: reading.observedAt.add(observationMaxAge),
      freshness: freshness,
    );
    return build(policy.assess(build(EvidenceFreshness.unknown), now: now));
  }

  TaskResult _failed(
    TaskRequest request,
    TaskFailureCode code,
    String detail, {
    Duration? retryAfter,
    List<String> gaps = const [],
    TaskResultStatus status = TaskResultStatus.failed,
  }) => TaskResult(
    correlation: request.correlation,
    status: status,
    reads: request.reads,
    gaps: gaps,
    failure: TaskFailure(
      code: code,
      retryable: _retryable.contains(code),
      retryAfter: retryAfter,
      safeDetail: detail,
    ),
    producedAt: _clock().toUtc(),
    implementationVersion: weatherImplementationVersion,
  );

  static const _retryable = {
    TaskFailureCode.unavailable,
    TaskFailureCode.pressure,
    TaskFailureCode.timeout,
    TaskFailureCode.rateLimited,
    TaskFailureCode.network,
    TaskFailureCode.interrupted,
  };

  /// Returns [work], or throws [_Cancelled] as soon as [cancellation] completes.
  Future<T> _race<T>(Future<T> work, Future<void> cancellation) =>
      Future.any<T>([
        work,
        cancellation.then<T>((_) => throw const _Cancelled()),
      ]);
}

class _Cancelled implements Exception {
  const _Cancelled();
}
