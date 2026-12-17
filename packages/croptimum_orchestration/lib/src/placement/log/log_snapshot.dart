import 'package:croptimum_contracts/croptimum_contracts.dart';

/// The resource snapshot as the run log writes it (decision D5).
///
/// Quantities use whole-number log units: `rttMs` in milliseconds, `upBps` and
/// `downBps` in bytes per second, `availableMemoryBytes` in bytes. The ratios
/// `batteryLevel` and `failureRate` stay decimals from 0 to 1, because a whole
/// number would lose them; this is the one exception to D5. Unknown readings
/// are omitted.
abstract final class LogSnapshot {
  /// Bytes per second in one kilobit per second (1000 bits over 8).
  static const double _bytesPerKilobit = 125;

  /// The log JSON for [snapshot].
  static Map<String, Object?> toJson(PlacementSnapshot snapshot) => {
    'takenAt': JsonWrite.toUtcIso(snapshot.takenAt),
    'batteryLevel': ?snapshot.batteryLevel,
    'charging': ?snapshot.charging,
    'batterySaver': ?snapshot.batterySaver,
    'thermal': ?snapshot.thermal?.wireName,
    'thermalHeadroom': ?snapshot.thermalHeadroom,
    'availableMemoryBytes': ?snapshot.availableMemoryBytes,
    'lowMemory': ?snapshot.lowMemory,
    'link': ?snapshot.link?.wireName,
    'metered': ?snapshot.metered,
    'rttMs': ?snapshot.rttMsEwma?.round(),
    'failureRate': ?snapshot.failureRateEwma,
    'upBps': ?_bytesPerSecond(snapshot.upKbpsEstimate),
    'downBps': ?_bytesPerSecond(snapshot.downKbpsEstimate),
  };

  static int? _bytesPerSecond(double? kbps) =>
      kbps == null ? null : (kbps * _bytesPerKilobit).round();
}
