import '../json/field_rules.dart';
import '../json/json_reader.dart';

/// One reason a request was not accepted.
final class ValidationIssue {
  /// Creates an issue with non-empty [code] and [path].
  ValidationIssue({required this.code, required this.path}) {
    checkString(code, 'code');
    checkString(path, 'path');
  }

  /// Decodes an issue found at [path].
  static ValidationIssue fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final value = ValidationIssue(
      code: r.requireString('code'),
      path: r.requireString('path'),
    );
    r.done();
    return value;
  }

  /// Stable code for the problem.
  final String code;

  /// Where in the request the problem is.
  final String path;

  /// JSON form.
  Map<String, Object?> toJson() => {'code': code, 'path': path};
}

/// A worker's answer to whether it can run a request.
final class ValidationResult {
  /// [ok] must be true exactly when there are no [issues].
  ValidationResult({required this.ok, List<ValidationIssue> issues = const []})
    : issues = List.unmodifiable(issues) {
    checkSize(this.issues.length, 'issues');
    if (ok != this.issues.isEmpty) {
      throw ArgumentError('ok must be true exactly when issues is empty');
    }
  }

  /// Decodes a result found at [path].
  static ValidationResult fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final ok = r.requireBool('ok');
    final issues = r.requireList('issues', ValidationIssue.fromJson);
    r.done();
    if (ok != issues.isEmpty) r.fail('ok', 'does not match issues');
    return ValidationResult(ok: ok, issues: issues);
  }

  /// Whether the request was accepted.
  final bool ok;

  /// Why not; empty when [ok].
  final List<ValidationIssue> issues;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'ok': ok,
    'issues': [for (final issue in issues) issue.toJson()],
  };
}
