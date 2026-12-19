/// What an implementation is expected to cost and deliver for one task.
///
/// Every value may be unknown. Whole numbers follow the log units: milliseconds,
/// millijoules and bytes. M12 fills these in from measured profiles.
final class OptionEstimate {
  /// Creates a validated estimate.
  OptionEstimate({
    this.meanLatencyMs,
    this.p90LatencyMs,
    this.energyMj,
    this.bytes,
    this.quality,
    this.peakMemoryBytes,
  }) {
    _checkNotNegative(meanLatencyMs, 'meanLatencyMs');
    _checkNotNegative(p90LatencyMs, 'p90LatencyMs');
    _checkNotNegative(energyMj, 'energyMj');
    _checkNotNegative(bytes, 'bytes');
    _checkNotNegative(peakMemoryBytes, 'peakMemoryBytes');
    if (quality case final value? when !(value >= 0 && value <= 1)) {
      throw ArgumentError('quality must be between 0 and 1');
    }
    final mean = meanLatencyMs;
    final p90 = p90LatencyMs;
    if (mean != null && p90 != null && p90 < mean) {
      throw ArgumentError('p90LatencyMs must not be below meanLatencyMs');
    }
  }

  /// An estimate with nothing known.
  OptionEstimate.unknown() : this();

  static void _checkNotNegative(int? value, String name) {
    if (value != null && value < 0) {
      throw ArgumentError('$name must not be negative');
    }
  }

  /// Expected latency, in milliseconds.
  final int? meanLatencyMs;

  /// Conservative latency used for deadline checks, in milliseconds.
  final int? p90LatencyMs;

  /// Expected device energy, in millijoules.
  final int? energyMj;

  /// Expected bytes on a metered link.
  final int? bytes;

  /// Expected result quality from 0 to 1.
  final double? quality;

  /// Peak memory a local run needs, in bytes.
  final int? peakMemoryBytes;
}
