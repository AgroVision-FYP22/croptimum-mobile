import 'package:croptimum_mobile/app/turn_inputs/geolocator_phone_location.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

void main() {
  final taken = DateTime.utc(2026, 12, 18, 10);

  Position position({double lat = 7.29, double lon = 80.63}) => Position(
    latitude: lat,
    longitude: lon,
    timestamp: taken,
    accuracy: 100,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  test('gives the last known position when permission is held', () async {
    final plugin = _Plugin(permission: LocationPermission.whileInUse)
      ..stored = position();

    final fix = await GeolocatorPhoneLocation(plugin).lastKnown();

    expect(fix!.location.latitude, 7.29);
    expect(fix.location.longitude, 80.63);
    expect(fix.takenAt, taken);
    expect(plugin.requests, 0, reason: 'nothing to ask for');
  });

  test('asks once when permission is undecided, and uses a yes', () async {
    final plugin = _Plugin(
      permission: LocationPermission.denied,
      answer: LocationPermission.whileInUse,
    )..stored = position();

    final fix = await GeolocatorPhoneLocation(plugin).lastKnown();

    expect(fix, isNotNull);
    expect(plugin.requests, 1);
  });

  test('a refusal gives nothing, so the farmer is asked where', () async {
    final plugin = _Plugin(
      permission: LocationPermission.denied,
      answer: LocationPermission.denied,
    )..stored = position();

    expect(await GeolocatorPhoneLocation(plugin).lastKnown(), isNull);
    expect(plugin.lastKnownCalls, 0, reason: 'no reading without permission');
  });

  test('a refusal that is permanent is not asked again', () async {
    final plugin = _Plugin(permission: LocationPermission.deniedForever)
      ..stored = position();

    expect(await GeolocatorPhoneLocation(plugin).lastKnown(), isNull);
    expect(plugin.requests, 0);
    expect(plugin.lastKnownCalls, 0);
  });

  test('a switched-off location service gives nothing', () async {
    final plugin = _Plugin(
      permission: LocationPermission.always,
      enabled: false,
    )..stored = position();

    expect(await GeolocatorPhoneLocation(plugin).lastKnown(), isNull);
    expect(plugin.requests, 0);
  });

  test('no stored position gives nothing', () async {
    final plugin = _Plugin(permission: LocationPermission.always);

    expect(await GeolocatorPhoneLocation(plugin).lastKnown(), isNull);
  });

  test('an impossible position gives nothing', () async {
    final plugin = _Plugin(permission: LocationPermission.always)
      ..stored = position(lat: 123);

    expect(await GeolocatorPhoneLocation(plugin).lastKnown(), isNull);
  });

  test('an unknown permission state is not treated as granted', () async {
    final plugin = _Plugin(permission: LocationPermission.unableToDetermine)
      ..stored = position();

    expect(await GeolocatorPhoneLocation(plugin).lastKnown(), isNull);
  });
}

class _Plugin implements LocationPlugin {
  _Plugin({
    required LocationPermission permission,
    this.answer = LocationPermission.denied,
    this.enabled = true,
  }) : held = permission;

  LocationPermission held;
  final LocationPermission answer;
  final bool enabled;
  Position? stored;
  int requests = 0;
  int lastKnownCalls = 0;

  @override
  Future<bool> serviceEnabled() async => enabled;

  @override
  Future<LocationPermission> permission() async => held;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    held = answer;
    return answer;
  }

  @override
  Future<Position?> lastKnown() async {
    lastKnownCalls++;
    return stored;
  }
}
