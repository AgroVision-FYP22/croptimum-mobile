/// Whole tenths as text: `125` is `12.5`, `30` is `3`, `-5` is `-0.5`.
///
/// Digits are always Latin, in every language, so numbers read the same in
/// English, Sinhala and Tamil answers.
String formatTenths(int tenths) {
  final sign = tenths < 0 ? '-' : '';
  final magnitude = tenths.abs();
  final whole = magnitude ~/ 10;
  final fraction = magnitude % 10;
  return fraction == 0 ? '$sign$whole' : '$sign$whole.$fraction';
}

/// A UTC instant as local `YYYY-MM-DD HH:mm`, for a place [offsetSeconds] from
/// UTC.
String formatLocalTime(DateTime utc, int offsetSeconds) {
  final local = utc.toUtc().add(Duration(seconds: offsetSeconds));
  return local.toIso8601String().substring(0, 16).replaceFirst('T', ' ');
}
