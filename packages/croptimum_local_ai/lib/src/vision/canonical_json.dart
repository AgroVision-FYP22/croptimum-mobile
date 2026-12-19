import 'dart:convert';

/// [value], decoded JSON, written as Python's `json.dumps(value,
/// sort_keys=True, separators=(',', ':'), ensure_ascii=False,
/// allow_nan=False)` writes it, so that hashes computed here and by the model
/// conversion agree.
String canonicalJson(Object? value) => switch (value) {
  final Map<Object?, Object?> map => _object(map),
  final List<Object?> list => '[${list.map(canonicalJson).join(',')}]',
  final double number => _pythonFloat(number),
  _ => jsonEncode(value),
};

String _object(Map<Object?, Object?> map) {
  final keys = map.keys.cast<String>().toList()..sort();
  final members = [
    for (final key in keys) '${jsonEncode(key)}:${canonicalJson(map[key])}',
  ];
  return '{${members.join(',')}}';
}

/// Python's `repr` of a float: the shortest digits that round-trip, with an
/// exponent below 1e-4 and from 1e16, written with a sign and two digits.
String _pythonFloat(double number) {
  if (!number.isFinite) {
    throw ArgumentError.value(number, 'number', 'not finite');
  }
  // The same shortest digits, written for example as "-1.5e-7".
  final [mantissa, power] = number.toStringAsExponential().split('e');
  final exponent = int.parse(power);
  if (exponent < -4 || exponent >= 16) {
    final sign = exponent < 0 ? '-' : '+';
    return '${mantissa}e$sign${'${exponent.abs()}'.padLeft(2, '0')}';
  }
  final sign = number.isNegative ? '-' : '';
  final digits = mantissa.replaceAll(RegExp('[-.]'), '');
  if (exponent < 0) return '${sign}0.${'0' * (-exponent - 1)}$digits';
  final padded = digits.padRight(exponent + 2, '0');
  final whole = padded.substring(0, exponent + 1);
  return '$sign$whole.${padded.substring(exponent + 1)}';
}
