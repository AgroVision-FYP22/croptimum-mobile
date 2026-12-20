import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('the location survives encoding', () {
    const codec = LocationValueCodec();
    final point = GeoLocation(latitude: 7.290612, longitude: 80.633748);

    expect(codec.decode(codec.encode(point)), point);
  });

  test('a forecast with a sensor reading survives encoding', () {
    const codec = ForecastValueCodec();
    final forecast = WeatherForecast(
      date: '2026-12-19',
      utcOffsetSeconds: 19800,
      rainTenthsMm: 32,
      minTenthsC: 230,
      maxTenthsC: 304,
      observation: WeatherObservation(
        stationId: 'field-7',
        observedAt: DateTime.utc(2026, 12, 18, 11, 55),
        temperatureTenthsC: 281,
        humidityPercent: 74,
      ),
    );

    expect(codec.decode(codec.encode(forecast)), forecast);
  });

  test('a missing value stays missing', () {
    const codec = ForecastValueCodec();
    final forecast = WeatherForecast(date: '2026-12-19', utcOffsetSeconds: 0);

    final back = codec.decode(codec.encode(forecast)) as WeatherForecast;

    expect(back.rainTenthsMm, isNull);
    expect(back, forecast);
  });

  test('a value of the wrong class is refused', () {
    expect(
      () => const ForecastValueCodec().encode('sunny'),
      throwsArgumentError,
    );
    expect(() => const LocationValueCodec().encode(3), throwsArgumentError);
  });

  test('the codecs list covers both value types', () {
    expect(weatherValueCodecs.map((c) => c.type), [
      locationValueType,
      forecastValueType,
    ]);
  });
}
