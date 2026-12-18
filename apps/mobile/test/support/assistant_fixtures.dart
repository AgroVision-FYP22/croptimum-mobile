import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_knowledge/croptimum_knowledge.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_local_ai/testing.dart';
import 'package:croptimum_mobile/app/turn_inputs/geolocator_phone_location.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:geolocator/geolocator.dart';

/// Shared fixtures for tests that run whole questions: fake network, phone,
/// pest model and scripted planning model.
final kandy = GeoLocation(latitude: 7.2906, longitude: 80.6337);

String dateOffset(int days) {
  final local = DateTime.now().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  final day = DateTime.utc(local.year, local.month, local.day + days);
  return '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';
}

final today = dateOffset(0);
final tomorrow = dateOffset(1);
final dayAfter = dateOffset(2);

final weatherPlan = jsonEncode({
  'v': 1,
  'action': 'dispatch',
  'tasks': [
    {
      'id': 't1',
      'op': 'weather.forecast',
      'inputs': {
        'location': {'from': 'turn', 'id': 'location', 'type': 'Location'},
        'date': {'from': 'turn', 'id': 'date', 'type': 'Date'},
      },
      'optional': false,
    },
  ],
});

SlmInference scriptedModel(String Function(SlmRequest) respond) => LocalSlmHost(
  ScriptedSlmBackend(
    respond: (request, _) {
      final output = respond(request);
      return SlmGeneration(output: output, outputTokens: output.length);
    },
  ),
  residency: const ChatSlmResidency(gracePeriod: Duration.zero),
);

class FakePhone implements PhoneLocationSource {
  FakePhone(GeoLocation? at)
    : _fix = at == null
          ? null
          : PhoneFix(
              location: at,
              takenAt: DateTime.now().subtract(const Duration(minutes: 5)),
            );

  final PhoneFix? _fix;
  int calls = 0;

  @override
  Future<PhoneFix?> lastKnown() async {
    calls++;
    return _fix;
  }
}

/// A location plugin whose permission is refused.
class DeniedLocationPlugin implements LocationPlugin {
  int requests = 0;

  @override
  Future<bool> serviceEnabled() async => true;

  @override
  Future<LocationPermission> permission() async => LocationPermission.denied;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return LocationPermission.denied;
  }

  @override
  Future<Position?> lastKnown() async => null;
}

final confidentVision = PestVisionResult.scored(
  candidates: const [
    PestCandidate(id: 18, label: 'black cutworm', groupOnly: false, score: .91),
    PestCandidate(id: 3, label: 'aphids', groupOnly: true, score: .31),
  ],
  closestClassId: 18,
  similarity: .8,
  agreement: 8,
);

final cutwormEvidence = PestEvidence(
  classId: 18,
  label: 'black cutworm',
  document: 'black_cutworm_profile',
  packVersion: 'pest-pack-1',
  retrievedAt: DateTime.utc(2026, 12, 1),
  passages: const [
    PestPassage(
      id: 1,
      section: 'damage',
      text: 'Larvae can clip young seedlings near the soil surface.',
    ),
  ],
);

class FakeVision implements PestVision {
  FakeVision(this.result);

  final PestVisionResult result;

  @override
  Future<PestVisionResult> classify(PestPhoto photo) async => result;
}

class FakeKnowledge implements PestKnowledge {
  FakeKnowledge(this.evidence);

  final PestEvidence evidence;

  @override
  Future<PestEvidence?> byClass(int classId, String question) async => evidence;

  @override
  Future<PestNamedEvidence> byName(String name, String question) async =>
      const PestNamedEvidence(nameFound: false);
}

/// Fake network answering like the weather service, for the day asked for,
/// with a forecast issued three hours ago.
class FakeWeatherHttp {
  FakeWeatherHttp({this.down = false});

  final bool down;
  int forecastCalls = 0;
  Map<String, String> lastQuery = {};

  Future<HttpResponseData> get(Uri uri, {required Duration timeout}) async {
    if (uri.path.contains('/data/')) {
      return HttpResponseData(
        statusCode: 200,
        body: utf8.encode(
          jsonEncode({
            'last_run_availability_time':
                DateTime.now()
                    .subtract(const Duration(hours: 3))
                    .millisecondsSinceEpoch ~/
                1000,
          }),
        ),
      );
    }
    forecastCalls++;
    lastQuery = uri.queryParameters;
    if (down) throw const SocketException('offline');
    final date = uri.queryParameters['start_date']!;
    return HttpResponseData(
      statusCode: 200,
      body: utf8.encode(
        jsonEncode({
          'latitude': 7.0,
          'longitude': 80.0,
          'utc_offset_seconds': 19800,
          'daily_units': {
            'time': 'iso8601',
            'precipitation_sum': 'mm',
            'temperature_2m_max': '°C',
            'temperature_2m_min': '°C',
          },
          'daily': {
            'time': [date],
            'precipitation_sum': [3.2],
            'temperature_2m_max': [30.4],
            'temperature_2m_min': [23.0],
          },
        }),
      ),
    );
  }
}
