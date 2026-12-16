import '../../common/local_date.dart';
import 'typed_value.dart';

/// A day given as a task input, in the calendar of the field it is about.
final class LocalDateValue implements TypedValue {
  const LocalDateValue(this.date);

  static const String typeName = 'time.LocalDate/1';

  final LocalDate date;

  @override
  String get type => typeName;

  @override
  bool operator ==(Object other) =>
      other is LocalDateValue && other.date == date;

  @override
  int get hashCode => date.hashCode;
}
