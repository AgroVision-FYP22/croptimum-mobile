import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('GeoLocation', () {
    test('accepts any position on the globe', () {
      expect(GeoLocation(latitude: -90, longitude: 180).latitude, -90);
      expect(
        GeoLocation(latitude: 7.2906, longitude: 80.6337).longitude,
        80.6337,
      );
    });

    test('rejects impossible positions', () {
      for (final (lat, lon) in [
        (90.1, 0.0),
        (-91.0, 0.0),
        (0.0, 180.1),
        (double.nan, 0.0),
        (0.0, double.infinity),
      ]) {
        expect(
          () => GeoLocation(latitude: lat, longitude: lon),
          throwsArgumentError,
          reason: '$lat, $lon',
        );
      }
    });

    test('rounds to about a kilometre', () {
      final rounded = GeoLocation(latitude: 7.290612, longitude: 80.633748);

      expect(rounded.rounded(), GeoLocation(latitude: 7.29, longitude: 80.63));
    });
  });

  group('WeatherForecast', () {
    WeatherForecast forecast({
      String date = '2026-12-19',
      int offset = 19800,
      int? rain,
      int? low,
      int? high,
    }) => WeatherForecast(
      date: date,
      utcOffsetSeconds: offset,
      rainTenthsMm: rain,
      minTenthsC: low,
      maxTenthsC: high,
    );

    test('keeps a missing value missing, also in its canonical form', () {
      final value = forecast(low: 230, high: 304);

      expect(value.rainTenthsMm, isNull);
      expect(value.toCanonical().containsKey('rainTenthsMm'), isFalse);
      expect(forecast(rain: 0).toCanonical()['rainTenthsMm'], 0);
    });

    test('rejects impossible values', () {
      expect(() => forecast(date: '2026-02-30'), throwsArgumentError);
      expect(() => forecast(date: '2026-12-9'), throwsArgumentError);
      expect(() => forecast(offset: 20 * 3600), throwsArgumentError);
      expect(() => forecast(rain: -1), throwsArgumentError);
      expect(() => forecast(low: 300, high: 299), throwsArgumentError);
    });

    test('knows the local day in UTC', () {
      final day = forecast();

      expect(day.dayStartUtc, DateTime.utc(2026, 12, 18, 18, 30));
      expect(day.dayEndUtc, DateTime.utc(2026, 12, 19, 18, 30));
      expect(
        forecast(offset: -5 * 3600).dayStartUtc,
        DateTime.utc(2026, 12, 19, 5),
      );
    });

    test('has stable equality and digest', () {
      expect(forecast(rain: 125), forecast(rain: 125));
      expect(forecast(rain: 125).hashCode, forecast(rain: 125).hashCode);
      expect(forecast(rain: 125), isNot(forecast(rain: 126)));
      expect(
        canonicalDigest(forecast(rain: 125).toCanonical()),
        canonicalDigest(forecast(rain: 125).toCanonical()),
      );
    });

    test('carries a sensor reading', () {
      final reading = WeatherObservation(
        stationId: 'field-7',
        observedAt: DateTime.utc(2026, 12, 18, 10),
        temperatureTenthsC: 281,
        humidityPercent: 74,
      );
      final value = WeatherForecast(
        date: '2026-12-18',
        utcOffsetSeconds: 19800,
        observation: reading,
      );

      expect(value.toCanonical()['observation'], reading.toCanonical());
      expect(
        () => WeatherObservation(
          stationId: 'x',
          observedAt: DateTime(2026),
          humidityPercent: 101,
        ),
        throwsArgumentError,
      );
    });
  });
}
