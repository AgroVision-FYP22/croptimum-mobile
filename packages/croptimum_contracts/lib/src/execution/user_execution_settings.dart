import '../json/field_rules.dart';
import '../json/json_reader.dart';
import 'execution_mode.dart';
import 'mode_preference.dart';
import 'sharing_policy.dart';

/// The user's choices about where a turn runs.
///
/// The defaults keep everything on the phone: preference [ModePreference.mobile],
/// no fallback and no automatic fallback.
final class UserExecutionSettings {
  /// Creates validated settings.
  UserExecutionSettings({
    this.preference = ModePreference.mobile,
    List<ExecutionMode> fallbackOrder = const [],
    this.automaticFallback = false,
    this.dataSaver = false,
    this.sharingPolicy = const SharingPolicy(),
  }) : fallbackOrder = List.unmodifiable(fallbackOrder) {
    checkSize(this.fallbackOrder.length, 'fallbackOrder', max: maxFallbacks);
    if (hasRepeats(this.fallbackOrder)) {
      throw ArgumentError('fallbackOrder must not repeat a mode');
    }
  }

  /// Decodes settings found at [path].
  static UserExecutionSettings fromJson(Object? json, [String path = r'$']) {
    final r = JsonReader(json, path);
    final preference = r.requireEnum('preference', ModePreference.fromWire);
    final fallbackOrder = r.requireList(
      'fallbackOrder',
      (item, itemPath) =>
          ExecutionMode.fromWire(JsonReader.asString(item, itemPath), itemPath),
      maxItems: maxFallbacks,
    );
    if (hasRepeats(fallbackOrder)) {
      r.fail('fallbackOrder', 'must not repeat a mode');
    }
    final value = UserExecutionSettings(
      preference: preference,
      fallbackOrder: fallbackOrder,
      automaticFallback: r.requireBool('automaticFallback'),
      dataSaver: r.requireBool('dataSaver'),
      sharingPolicy: SharingPolicy.fromJson(
        r.requireValue('sharingPolicy'),
        r.pathOf('sharingPolicy'),
      ),
    );
    r.done();
    return value;
  }

  /// Most modes a fallback list can hold: one for each mode.
  static const int maxFallbacks = 3;

  /// The mode the user asked for.
  final ModePreference preference;

  /// Modes to try, in order, when a fixed preference is infeasible.
  final List<ExecutionMode> fallbackOrder;

  /// Whether a fallback that needs consent may happen without asking.
  final bool automaticFallback;

  /// Whether the user limits mobile data use.
  final bool dataSaver;

  /// What may leave the phone.
  final SharingPolicy sharingPolicy;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'preference': preference.wireName,
    'fallbackOrder': [for (final mode in fallbackOrder) mode.wireName],
    'automaticFallback': automaticFallback,
    'dataSaver': dataSaver,
    'sharingPolicy': sharingPolicy.toJson(),
  };
}
