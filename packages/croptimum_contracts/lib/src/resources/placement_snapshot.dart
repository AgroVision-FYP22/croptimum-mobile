import '../json/field_rules.dart';
import '../json/json_reader.dart';
import 'link_state.dart';
import 'thermal_level.dart';

/// What the phone's sensors reported at one moment, as placement reads it.
///
/// This is the placement and mode-resolver input. The Resource Monitor's own
/// observation type is [ResourceSnapshot] under `device/`.
///
/// Every reading except [takenAt] may be unknown, because not every platform
/// exposes every signal. Consumers must treat an unknown value as not
/// satisfying a check that needs it.
final class PlacementSnapshot {
  /// Creates a validated snapshot.
  PlacementSnapshot({
    required this.takenAt,
    this.batteryLevel,
    this.charging,
    this.batterySaver,
    this.thermal,
    this.thermalHeadroom,
    this.availableMemoryBytes,
    this.lowMemory,
    this.link,
    this.metered,
    this.rttMsEwma,
    this.failureRateEwma,
    this.upKbpsEstimate,
    this.downKbpsEstimate,
  }) {
    checkTimestamp(takenAt, 'takenAt');
    if (batteryLevel case final value?) {
      checkUnitInterval(value, 'batteryLevel');
    }
    if (thermalHeadroom case final value?) {
      checkNonNegative(value, 'thermalHeadroom');
    }
    if (availableMemoryBytes case final value?) {
      checkAtLeast(value, 0, 'availableMemoryBytes');
    }
    if (rttMsEwma case final value?) checkNonNegative(value, 'rttMsEwma');
    if (failureRateEwma case final value?) {
      checkUnitInterval(value, 'failureRateEwma');
    }
    if (upKbpsEstimate case final value?) {
      checkNonNegative(value, 'upKbpsEstimate');
    }
    if (downKbpsEstimate case final value?) {
      checkNonNegative(value, 'downKbpsEstimate');
    }
  }

  /// Decodes a snapshot found at [path].
  static PlacementSnapshot fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = PlacementSnapshot(
      takenAt: r.requireTimestamp('takenAt'),
      batteryLevel: r.optionalDouble('batteryLevel', min: 0, max: 1),
      charging: r.optionalBool('charging'),
      batterySaver: r.optionalBool('batterySaver'),
      thermal: r.optionalEnum('thermal', ThermalLevel.fromWire),
      thermalHeadroom: r.optionalDouble('thermalHeadroom', min: 0),
      availableMemoryBytes: r.optionalInt('availableMemoryBytes', min: 0),
      lowMemory: r.optionalBool('lowMemory'),
      link: r.optionalEnum('link', LinkState.fromWire),
      metered: r.optionalBool('metered'),
      rttMsEwma: r.optionalDouble('rttMsEwma', min: 0),
      failureRateEwma: r.optionalDouble('failureRateEwma', min: 0, max: 1),
      upKbpsEstimate: r.optionalDouble('upKbpsEstimate', min: 0),
      downKbpsEstimate: r.optionalDouble('downKbpsEstimate', min: 0),
    );
    r.done();
    return value;
  }

  /// When the readings were taken, in UTC.
  final DateTime takenAt;

  /// Charge from 0 to 1.
  final double? batteryLevel;

  /// Whether a charger is connected.
  final bool? charging;

  /// Whether the system battery saver is on.
  final bool? batterySaver;

  /// Device heat.
  final ThermalLevel? thermal;

  /// Android's thermal headroom estimate.
  final double? thermalHeadroom;

  /// Memory the app may still use, in bytes.
  final int? availableMemoryBytes;

  /// Whether the system reports memory pressure.
  final bool? lowMemory;

  /// Reachability of the cloud gateway.
  final LinkState? link;

  /// Whether the current network is metered.
  final bool? metered;

  /// Smoothed round-trip time to the gateway, in milliseconds.
  final double? rttMsEwma;

  /// Smoothed share of recent transfers that failed, from 0 to 1.
  final double? failureRateEwma;

  /// Estimated upload speed, in kilobits per second.
  final double? upKbpsEstimate;

  /// Estimated download speed, in kilobits per second.
  final double? downKbpsEstimate;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'takenAt': JsonWrite.toUtcIso(takenAt),
    'batteryLevel': ?batteryLevel,
    'charging': ?charging,
    'batterySaver': ?batterySaver,
    'thermal': ?thermal?.wireName,
    'thermalHeadroom': ?thermalHeadroom,
    'availableMemoryBytes': ?availableMemoryBytes,
    'lowMemory': ?lowMemory,
    'link': ?link?.wireName,
    'metered': ?metered,
    'rttMsEwma': ?rttMsEwma,
    'failureRateEwma': ?failureRateEwma,
    'upKbpsEstimate': ?upKbpsEstimate,
    'downKbpsEstimate': ?downKbpsEstimate,
  };
}
