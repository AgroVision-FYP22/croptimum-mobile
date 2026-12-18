import 'package:croptimum_contracts/croptimum_contracts.dart';

import '../weather/constants.dart';
import 'draft.dart';
import 'finding_renderer.dart';
import 'value_format.dart';

/// Words a `weather.forecast` result.
///
/// Freshness rules, applied here when the answer is written:
/// - `current` and `dated` evidence is used and shows its issue time;
/// - `unknown` evidence is used but says the time is unknown;
/// - `expired` evidence is not used.
class WeatherFindingRenderer implements FindingRenderer {
  const WeatherFindingRenderer();

  @override
  ValueType get type => forecastValueType;

  @override
  Set<OperationId> get operationIds => {weatherForecastOperation};

  @override
  String get unavailableKey => 'weather.unavailable';

  @override
  List<Fragment> render(TaskResult result, RenderContext context) {
    final taskId = result.correlation.taskId;
    final forecast = result.payload?.value;
    if (forecast is! WeatherForecast) {
      return [
        Fragment(
          key: 'gap.unsupported_finding',
          kind: ClaimKind.limitation,
          taskId: taskId,
          args: {'task': taskId},
        ),
      ];
    }
    return [
      ..._forecast(result, forecast, context),
      ..._observation(result, forecast, context),
      for (final reason in result.gaps) _gap(taskId, reason),
    ];
  }

  List<Fragment> _forecast(
    TaskResult result,
    WeatherForecast forecast,
    RenderContext context,
  ) {
    final taskId = result.correlation.taskId;
    final evidence = _evidenceOf(result, EvidenceKind.forecast);
    if (evidence == null) return [_limitation('weather.no_evidence', taskId)];

    final freshness = context.policy.assess(evidence, now: context.now);
    if (freshness == EvidenceFreshness.expired) {
      return [_limitation('weather.expired', taskId)];
    }
    final citation = _citation(evidence, freshness);
    BoundValue bound(String field, int value, String unit) => BoundValue(
      taskId: taskId,
      field: field,
      value: value,
      unit: unit,
      evidenceId: evidence.id,
      evidenceVersion: evidence.version,
    );

    final rain = forecast.rainTenthsMm;
    final low = forecast.minTenthsC;
    final high = forecast.maxTenthsC;
    return [
      if (rain != null)
        Fragment(
          key: 'weather.rain',
          kind: ClaimKind.fact,
          taskId: taskId,
          args: {'date': forecast.date, 'rain': formatTenths(rain)},
          citations: [citation],
          values: [bound('rainTenthsMm', rain, tenthsMm)],
        ),
      if (low != null && high != null)
        Fragment(
          key: 'weather.temperature',
          kind: ClaimKind.fact,
          taskId: taskId,
          args: {'min': formatTenths(low), 'max': formatTenths(high)},
          citations: [citation],
          values: [
            bound('minTenthsC', low, tenthsC),
            bound('maxTenthsC', high, tenthsC),
          ],
        ),
      Fragment(
        key: freshness == EvidenceFreshness.unknown
            ? 'weather.time_unknown'
            : 'weather.issued',
        kind: ClaimKind.caveat,
        taskId: taskId,
        args: freshness == EvidenceFreshness.unknown
            ? const {}
            : {
                'issued': formatLocalTime(
                  evidence.issuedAt!,
                  forecast.utcOffsetSeconds,
                ),
              },
        citations: [citation],
      ),
      if (evidence.uncertainty == uncertaintyGridCell)
        Fragment(
          key: 'weather.grid_cell',
          kind: ClaimKind.caveat,
          taskId: taskId,
          citations: [citation],
          optional: true,
        ),
    ];
  }

  List<Fragment> _observation(
    TaskResult result,
    WeatherForecast forecast,
    RenderContext context,
  ) {
    final reading = forecast.observation;
    final evidence = _evidenceOf(result, EvidenceKind.observation);
    if (reading == null || evidence == null) return const [];
    final freshness = context.policy.assess(evidence, now: context.now);
    if (freshness == EvidenceFreshness.expired) return const [];

    final taskId = result.correlation.taskId;
    final citation = _citation(evidence, freshness);
    BoundValue bound(String field, int value, String unit) => BoundValue(
      taskId: taskId,
      field: field,
      value: value,
      unit: unit,
      evidenceId: evidence.id,
      evidenceVersion: evidence.version,
    );
    Fragment fact(String key, String field, int value, String unit) => Fragment(
      key: key,
      kind: ClaimKind.fact,
      taskId: taskId,
      args: {
        'station': reading.stationId,
        'value': unit == percent ? '$value' : formatTenths(value),
      },
      citations: [citation],
      values: [bound(field, value, unit)],
      optional: true,
    );

    final temperature = reading.temperatureTenthsC;
    final humidity = reading.humidityPercent;
    final rain = reading.rainLastHourTenthsMm;
    final facts = [
      if (temperature != null)
        fact(
          'weather.obs_temperature',
          'temperatureTenthsC',
          temperature,
          tenthsC,
        ),
      if (humidity != null)
        fact('weather.obs_humidity', 'humidityPercent', humidity, percent),
      if (rain != null)
        fact('weather.obs_rain', 'rainLastHourTenthsMm', rain, tenthsMm),
    ];
    if (facts.isEmpty) return const [];
    return [
      ...facts,
      Fragment(
        key: 'weather.obs_time',
        kind: ClaimKind.caveat,
        taskId: taskId,
        args: {
          'time': formatLocalTime(
            reading.observedAt,
            forecast.utcOffsetSeconds,
          ),
        },
        citations: [citation],
        optional: true,
      ),
    ];
  }

  Fragment _gap(String taskId, String reason) => _limitation(switch (reason) {
    gapRainNotReported => 'weather.rain_missing',
    gapTemperatureNotReported => 'weather.temperature_missing',
    gapForecastUnavailable => 'weather.unavailable',
    _ => 'gap.generic',
  }, taskId);

  Fragment _limitation(String key, String taskId) =>
      Fragment(key: key, kind: ClaimKind.limitation, taskId: taskId);

  Citation _citation(EvidenceReference evidence, EvidenceFreshness freshness) =>
      Citation(
        evidenceId: evidence.id,
        evidenceVersion: evidence.version,
        shownAs: freshness,
        shownIssuedAt: freshness == EvidenceFreshness.unknown
            ? null
            : evidence.issuedAt,
      );

  EvidenceReference? _evidenceOf(TaskResult result, EvidenceKind kind) {
    for (final evidence in result.evidence) {
      if (evidence.kind == kind) return evidence;
    }
    return null;
  }
}

/// Units used in bound values: whole tenths of a millimetre, whole tenths of a
/// degree Celsius, and percent.
const tenthsMm = 'tenths_mm';
const tenthsC = 'tenths_c';
const percent = 'percent';
