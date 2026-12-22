/// A LoRA adapter for one role of the shared model, named by the content of
/// its file. The Planner and the Judge may each have one; the Synthesizer runs
/// on the bare model.
final class RoleAdapter {
  RoleAdapter({required String sha256, this.scale = 1})
    : sha256 = sha256.trim().toLowerCase() {
    if (!_hash.hasMatch(this.sha256)) {
      throw ArgumentError.value(sha256, 'sha256', 'must be 64 hex digits');
    }
    // The runtime silently drops an adapter whose scale is zero.
    if (!scale.isFinite || scale <= 0) {
      throw ArgumentError.value(scale, 'scale', 'must be above zero');
    }
  }

  static final _hash = RegExp(r'^[0-9a-f]{64}$');

  final String sha256;
  final double scale;

  /// Part of the KV identity of the role that uses this adapter: the same
  /// tokens give a different state under another file or scale.
  String get identity => '$sha256@$scale';
}

/// Whether a role's adapter file can be used with the installed model.
enum RoleAdapterState {
  ready,

  /// No adapter file, or no model to use it with.
  missing,

  /// Unreadable, or not the expected content.
  corrupt,

  /// Not a LoRA adapter, or made for another model architecture.
  incompatible,
}
