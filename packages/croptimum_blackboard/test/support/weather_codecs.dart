import 'package:croptimum_blackboard/croptimum_blackboard.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';

// Test-only copies of the weather codecs in `croptimum_agents`. The Blackboard
// package may not depend on agents, and its tests need real forecasts to prove
// that values survive a restart.

class TestLocationCodec implements ValueCodec {
  const TestLocationCodec();

  @override
  ValueType get type => locationValueType;

  @override
  Object? encode(Object value) {
    if (value is! GeoLocation) throw ArgumentError('Expected a GeoLocation.');
    return {'lat': value.latitude, 'lon': value.longitude};
  }

  @override
  Object decode(Object? json) {
    final map = json as Map<String, Object?>;
    return GeoLocation(
      latitude: (map['lat'] as num).toDouble(),
      longitude: (map['lon'] as num).toDouble(),
    );
  }
}

class TestForecastCodec implements ValueCodec {
  const TestForecastCodec();

  @override
  ValueType get type => forecastValueType;

  @override
  Object? encode(Object value) {
    if (value is! WeatherForecast) {
      throw ArgumentError('Expected a WeatherForecast.');
    }
    return value.toCanonical();
  }

  @override
  Object decode(Object? json) {
    final map = json as Map<String, Object?>;
    final reading = map['observation'] as Map<String, Object?>?;
    return WeatherForecast(
      date: map['date'] as String,
      utcOffsetSeconds: map['utcOffsetSeconds'] as int,
      rainTenthsMm: map['rainTenthsMm'] as int?,
      minTenthsC: map['minTenthsC'] as int?,
      maxTenthsC: map['maxTenthsC'] as int?,
      observation: reading == null
          ? null
          : WeatherObservation(
              stationId: reading['stationId'] as String,
              observedAt: DateTime.fromMillisecondsSinceEpoch(
                reading['observedAtMs'] as int,
                isUtc: true,
              ),
              temperatureTenthsC: reading['temperatureTenthsC'] as int?,
              humidityPercent: reading['humidityPercent'] as int?,
              rainLastHourTenthsMm: reading['rainLastHourTenthsMm'] as int?,
            ),
    );
  }
}

ValueCodecs testValueCodecs({Iterable<ValueCodec> extra = const []}) =>
    ValueCodecs.standard(
      extra: [const TestLocationCodec(), const TestForecastCodec(), ...extra],
    );

/// Opens the durable store with the test codecs unless others are given.
Future<DurableWorkflowStateStore> openDurable({
  required WorkflowJournal journal,
  ValueCodecs? values,
  DateTime Function()? clock,
  bool interruptRunningTasks = true,
}) => DurableWorkflowStateStore.open(
  journal: journal,
  values: values ?? testValueCodecs(),
  clock: clock,
  interruptRunningTasks: interruptRunningTasks,
);
