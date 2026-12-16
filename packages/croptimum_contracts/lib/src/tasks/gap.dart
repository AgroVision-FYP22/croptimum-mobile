import '../common/ids.dart';

/// Something a task could not provide, kept visible instead of guessed.
final class Gap {
  /// Throws [FormatException] for a malformed code or an empty or over-long
  /// detail.
  Gap({required this.code, required this.taskId, this.detail}) {
    if (!_code.hasMatch(code)) {
      throw const FormatException('gap code must be lower_snake_case');
    }
    final length = detail?.runes.length;
    if (length != null && (length == 0 || length > maxDetailLength)) {
      throw const FormatException('gap detail is empty or too long');
    }
  }

  static const int maxDetailLength = 512;
  static final _code = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

  /// A stable reason, such as `no_forecast_offline`, that templates and Judge
  /// rules can match on.
  final String code;
  final TaskId taskId;

  /// Extra context for logs. Not wording to show the user.
  final String? detail;

  @override
  bool operator ==(Object other) =>
      other is Gap &&
      other.code == code &&
      other.taskId == taskId &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(code, taskId, detail);

  @override
  String toString() => 'Gap($code, $taskId)';
}
