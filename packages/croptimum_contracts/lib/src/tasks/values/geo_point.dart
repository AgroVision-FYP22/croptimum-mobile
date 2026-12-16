import 'typed_value.dart';

/// A place, with the time zone its calendar days follow.
///
/// Coordinates are degrees times a million, so that no fractions are hashed.
final class GeoPoint implements TypedValue {
  /// Throws [FormatException] for coordinates off the globe or an empty zone.
  GeoPoint({required this.latE6, required this.lonE6, required this.zone}) {
    if (latE6.abs() > 90000000 || lonE6.abs() > 180000000) {
      throw const FormatException('coordinates are out of range');
    }
    if (zone.isEmpty) throw const FormatException('zone must not be empty');
  }

  static const String typeName = 'geo.Point/1';

  final int latE6;
  final int lonE6;

  /// An IANA name such as `Asia/Colombo`.
  final String zone;

  @override
  String get type => typeName;

  @override
  bool operator ==(Object other) =>
      other is GeoPoint &&
      other.latE6 == latE6 &&
      other.lonE6 == lonE6 &&
      other.zone == zone;

  @override
  int get hashCode => Object.hash(latE6, lonE6, zone);
}
