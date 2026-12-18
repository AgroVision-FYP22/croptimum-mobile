import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('DartIoHttpClient', () {
    late HttpServer server;
    late DartIoHttpClient client;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      client = DartIoHttpClient();
    });

    tearDown(() async {
      client.close();
      await server.close(force: true);
    });

    Uri url(String path) =>
        Uri.parse('http://${server.address.host}:${server.port}$path');

    test('returns status, headers and body', () async {
      server.listen((request) {
        request.response
          ..statusCode = 429
          ..headers.set('Retry-After', '7')
          ..write(jsonEncode({'ok': false}));
        request.response.close();
      });

      final response = await client.get(
        url('/x'),
        timeout: const Duration(seconds: 5),
      );

      expect(response.statusCode, 429);
      expect(response.headers['retry-after'], '7');
      expect(utf8.decode(response.body), '{"ok":false}');
    });

    test('times out on a server that never answers', () async {
      server.listen((request) {});

      await expectLater(
        client.get(url('/slow'), timeout: const Duration(milliseconds: 200)),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('refuses a response over the size limit', () async {
      server.listen((request) {
        request.response.write('x' * (maxWeatherResponseBytes + 10));
        request.response.close();
      });

      await expectLater(
        client.get(url('/big'), timeout: const Duration(seconds: 5)),
        throwsA(isA<HttpException>()),
      );
    });
  });

  group('InMemoryObservationSource', () {
    final now = DateTime.utc(2026, 12, 18, 12);
    final place = GeoLocation(latitude: 7.29, longitude: 80.63);
    WeatherObservation at(Duration ago, {String id = 's1'}) =>
        WeatherObservation(stationId: id, observedAt: now.subtract(ago));

    test('returns the newest reading inside the age limit', () async {
      final source = InMemoryObservationSource()
        ..report(at(const Duration(minutes: 20), id: 'older'))
        ..report(at(const Duration(minutes: 2), id: 'newer'));

      final reading = await source.latest(
        place,
        maxAge: const Duration(minutes: 30),
        now: now,
      );

      expect(reading!.stationId, 'newer');
    });

    test(
      'returns nothing when everything is too old or in the future',
      () async {
        final source = InMemoryObservationSource()
          ..report(at(const Duration(hours: 1)))
          ..report(at(const Duration(minutes: -5)));

        expect(
          await source.latest(
            place,
            maxAge: const Duration(minutes: 30),
            now: now,
          ),
          isNull,
        );
      },
    );
  });
}
