/// An exact decimal number with one standard form.
///
/// The value is `_unscaled / 10^_scale` with no trailing zeros, so `12.50` and
/// `12.5` are the same object state, print the same and hash the same.
final class Decimal implements Comparable<Decimal> {
  const Decimal._(this._unscaled, this._scale);

  /// Longest text [parse] accepts. Input can be untrusted.
  static const int maxLength = 40;

  static final RegExp _syntax = RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$');
  static final BigInt _ten = BigInt.from(10);

  final BigInt _unscaled;
  final int _scale;

  /// Reads the string form used in Croptimum contract data.
  ///
  /// Accepts plain notation only: no exponent, `+`, leading zeros, bare decimal
  /// point or whitespace. Throws [FormatException] otherwise.
  static Decimal parse(String text) {
    if (text.length > maxLength || !_syntax.hasMatch(text)) {
      throw FormatException('Not a plain decimal number', text);
    }
    final point = text.indexOf('.');
    if (point < 0) return _normalised(BigInt.parse(text), 0);
    final digits = text.substring(0, point) + text.substring(point + 1);
    return _normalised(BigInt.parse(digits), text.length - point - 1);
  }

  /// Converts a number decoded from an outside JSON source, such as a weather
  /// provider or the cloud.
  ///
  /// A double is rounded to [scale] decimal places; the caller chooses the
  /// precision for the quantity. Rounding follows the binary value of the
  /// double, so an apparent tie such as `2.675` can round down. An int is exact
  /// and is not rounded.
  ///
  /// Throws [FormatException] for NaN, infinity or a magnitude of 1e21 or more.
  static Decimal fromNum(num value, {required int scale}) {
    RangeError.checkValueInInterval(scale, 0, 20, 'scale');
    if (value is int) return parse(value.toString());
    if (!value.isFinite) {
      throw FormatException('Not a finite number: $value');
    }
    return parse(value.toStringAsFixed(scale));
  }

  static Decimal _normalised(BigInt unscaled, int scale) {
    var digits = unscaled;
    var places = scale;
    while (places > 0 && digits.remainder(_ten) == BigInt.zero) {
      digits = digits ~/ _ten;
      places--;
    }
    return Decimal._(digits, places);
  }

  @override
  int compareTo(Decimal other) {
    final shared = _scale > other._scale ? _scale : other._scale;
    final left = _unscaled * _ten.pow(shared - _scale);
    final right = other._unscaled * _ten.pow(shared - other._scale);
    return left.compareTo(right);
  }

  @override
  bool operator ==(Object other) =>
      other is Decimal &&
      other._unscaled == _unscaled &&
      other._scale == _scale;

  @override
  int get hashCode => Object.hash(_unscaled, _scale);

  /// The standard form, for example `-0.5` or `12`.
  @override
  String toString() {
    final digits = _unscaled.abs().toString().padLeft(_scale + 1, '0');
    final sign = _unscaled.isNegative ? '-' : '';
    if (_scale == 0) return '$sign$digits';
    final split = digits.length - _scale;
    return '$sign${digits.substring(0, split)}.${digits.substring(split)}';
  }
}
