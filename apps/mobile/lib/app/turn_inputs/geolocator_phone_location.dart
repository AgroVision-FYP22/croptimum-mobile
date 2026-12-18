import 'package:croptimum_contracts/croptimum_contracts.dart' show GeoLocation;
import 'package:geolocator/geolocator.dart';

import 'turn_location.dart';

/// The few location-plugin calls this app uses, so the permission logic can
/// be tested without a phone.
abstract interface class LocationPlugin {
  Future<bool> serviceEnabled();
  Future<LocationPermission> permission();
  Future<LocationPermission> requestPermission();
  Future<Position?> lastKnown();
}

class GeolocatorPlugin implements LocationPlugin {
  const GeolocatorPlugin();

  @override
  Future<bool> serviceEnabled() => Geolocator.isLocationServiceEnabled();

  @override
  Future<LocationPermission> permission() => Geolocator.checkPermission();

  @override
  Future<LocationPermission> requestPermission() =>
      Geolocator.requestPermission();

  @override
  Future<Position?> lastKnown() => Geolocator.getLastKnownPosition();
}

/// The phone's last known position, asked for only when a question needs one.
///
/// Only the approximate (coarse) position is needed: a forecast is for a
/// district-sized area. The farmer is asked for permission once per call when
/// it has not been decided. A refusal, a switched-off location service or no
/// stored position all give null, and the farmer is then asked where the
/// field is. A new satellite reading is never started.
class GeolocatorPhoneLocation implements PhoneLocationSource {
  const GeolocatorPhoneLocation([this.plugin = const GeolocatorPlugin()]);

  final LocationPlugin plugin;

  @override
  Future<PhoneFix?> lastKnown() async {
    if (!await plugin.serviceEnabled()) return null;

    var permission = await plugin.permission();
    if (permission == LocationPermission.denied) {
      permission = await plugin.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return null;
    }

    final position = await plugin.lastKnown();
    if (position == null) return null;
    final GeoLocation location;
    try {
      location = GeoLocation(
        latitude: position.latitude,
        longitude: position.longitude,
      );
    } on ArgumentError {
      return null; // The plugin reported a position that cannot be real.
    }
    return PhoneFix(location: location, takenAt: position.timestamp);
  }
}
