import '../json/field_rules.dart';

/// The mode a user asks for; [auto] lets the resolver choose.
enum ModePreference {
  /// Keep the turn on the phone.
  mobile('mobile'),

  /// The phone coordinates and may delegate tasks.
  hybrid('hybrid'),

  /// The backend owns the turn.
  cloud('cloud'),

  /// Opt in to whichever mode the resolver finds best.
  auto('auto');

  const ModePreference(this.wireName);

  /// Name used in JSON.
  final String wireName;

  /// Decodes a wire name found at [path].
  static ModePreference fromWire(String wire, String path) =>
      enumFromWire(values, (v) => v.wireName, wire, path);
}
