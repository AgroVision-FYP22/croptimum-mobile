import '../../common/decimal.dart';
import '../../common/local_date.dart';
import 'typed_value.dart';

/// One day's forecast for a field.
///
/// [date] is a day in the field's own calendar, named by [zone]: midnight to
/// midnight in `Asia/Colombo` for a Sri Lankan field, never a UTC day.
///
/// A null value means the source did not give it. It is not zero: a null
/// [rainMm] says nothing about whether it will rain.
final class Forecast implements TypedValue {
  /// Throws [FormatException] for an empty zone, negative rain or a low above
  /// the high.
  Forecast({
    required this.date,
    required this.zone,
    this.rainMm,
    this.lowC,
    this.highC,
  }) {
    if (zone.isEmpty) throw const FormatException('zone must not be empty');
    if (rainMm != null && rainMm!.compareTo(Decimal.parse('0')) < 0) {
      throw const FormatException('rainMm must not be negative');
    }
    if (lowC != null && highC != null && lowC!.compareTo(highC!) > 0) {
      throw const FormatException('lowC is above highC');
    }
  }

  static const String typeName = 'weather.Forecast/1';

  final LocalDate date;

  /// The IANA time zone of [date].
  final String zone;

  /// Total rain over the day, in millimetres.
  final Decimal? rainMm;

  /// Lowest and highest temperature of the day, in degrees Celsius.
  final Decimal? lowC;
  final Decimal? highC;

  @override
  String get type => typeName;

  @override
  bool operator ==(Object other) =>
      other is Forecast &&
      other.date == date &&
      other.zone == zone &&
      other.rainMm == rainMm &&
      other.lowC == lowC &&
      other.highC == highC;

  @override
  int get hashCode => Object.hash(date, zone, rainMm, lowC, highC);
}
