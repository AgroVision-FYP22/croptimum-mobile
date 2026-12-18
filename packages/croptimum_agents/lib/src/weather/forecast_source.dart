import 'package:croptimum_contracts/croptimum_contracts.dart';

/// What to look up.
class ForecastQuery {
  ForecastQuery({required this.location, required this.date}) {
    if (!isLocalDate(date)) throw ArgumentError.value(date, 'date');
  }

  /// Already rounded for privacy by the worker.
  final GeoLocation location;

  /// The day in the location's own calendar, as `YYYY-MM-DD`.
  final String date;
}

/// One day's forecast as a provider gave it, in whole tenths.
class SourceForecast {
  SourceForecast({
    required this.date,
    required this.utcOffsetSeconds,
    required this.retrievedAt,
    required this.sourceId,
    required this.sourceVersion,
    required this.rawDigest,
    this.rainTenthsMm,
    this.minTenthsC,
    this.maxTenthsC,
    this.issuedAt,
    this.gridLocation,
  });

  final String date;
  final int utcOffsetSeconds;
  final int? rainTenthsMm;
  final int? minTenthsC;
  final int? maxTenthsC;

  /// When the provider published the forecast. Null when it did not say. It is
  /// never replaced by [retrievedAt].
  final DateTime? issuedAt;
  final DateTime retrievedAt;
  final String sourceId;
  final String sourceVersion;

  /// SHA-256 of the raw response, as evidence of what was received.
  final String rawDigest;

  /// The centre of the provider's grid cell, when it said.
  final GeoLocation? gridLocation;
}

/// A forecast provider failed in a way the worker can report.
class ForecastSourceException implements Exception {
  ForecastSourceException(this.code, this.detail, {this.retryAfter});

  final TaskFailureCode code;
  final String detail;
  final Duration? retryAfter;

  @override
  String toString() => 'ForecastSourceException(${code.name}: $detail)';
}

/// Where forecasts come from. Today that is one web API; a cached or
/// offline source can implement the same interface.
abstract interface class ForecastSource {
  /// Throws [ForecastSourceException] for any failure. [deadline] is a fixed
  /// moment, so a retry cannot give itself more time.
  Future<SourceForecast> fetch(
    ForecastQuery query, {
    required DateTime deadline,
  });
}
