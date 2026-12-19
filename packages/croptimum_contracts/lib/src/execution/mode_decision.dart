import '../json/field_rules.dart';
import '../json/json_reader.dart';
import 'execution_mode.dart';

/// The Mode Resolver's answer for one turn.
final class ModeDecision {
  /// Creates a validated decision. A decision without a [mode] means no mode is
  /// feasible and the turn does not start.
  ModeDecision({
    this.mode,
    required this.needsConsent,
    required List<String> reasonCodes,
    List<String> capabilityWarnings = const [],
  }) : reasonCodes = List.unmodifiable(reasonCodes),
       capabilityWarnings = List.unmodifiable(capabilityWarnings) {
    if (needsConsent && mode == null) {
      throw ArgumentError('needsConsent requires a mode');
    }
    checkSize(this.reasonCodes.length, 'reasonCodes', min: 1);
    for (final code in this.reasonCodes) {
      checkString(code, 'reasonCodes entry', pattern: reasonCodePattern);
    }
    checkSize(this.capabilityWarnings.length, 'capabilityWarnings');
    for (final code in this.capabilityWarnings) {
      checkString(code, 'capabilityWarnings entry', pattern: reasonCodePattern);
    }
  }

  /// Decodes a decision found at [path].
  static ModeDecision fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final mode = r.optionalEnum('mode', ExecutionMode.fromWire);
    final needsConsent = r.requireBool('needsConsent');
    if (needsConsent && mode == null) {
      r.fail('needsConsent', 'requires a mode');
    }
    final value = ModeDecision(
      mode: mode,
      needsConsent: needsConsent,
      reasonCodes: r.requireList(
        'reasonCodes',
        (item, itemPath) =>
            JsonReader.asString(item, itemPath, pattern: reasonCodePattern),
        minItems: 1,
      ),
      capabilityWarnings: r.requireList(
        'capabilityWarnings',
        (item, itemPath) =>
            JsonReader.asString(item, itemPath, pattern: reasonCodePattern),
      ),
    );
    r.done();
    return value;
  }

  /// The chosen mode, or null if none is feasible.
  final ExecutionMode? mode;

  /// Whether the user must agree before the turn starts.
  final bool needsConsent;

  /// Why this outcome, as stable codes; never empty.
  final List<String> reasonCodes;

  /// Limits the user should know about, as stable codes.
  final List<String> capabilityWarnings;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'mode': ?mode?.wireName,
    'needsConsent': needsConsent,
    'reasonCodes': reasonCodes,
    'capabilityWarnings': capabilityWarnings,
  };
}
