import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/services.dart';

/// Lets the farmer pick a photo and reads it for the agents.
///
/// A photo is known by a reference that only the Android side can turn into a
/// file. Photos over the vision limits are made smaller before they get here.
final class AndroidPhotos implements ArtifactStore {
  AndroidPhotos([this.channel = const MethodChannel('croptimum/photo')]);

  final MethodChannel channel;

  /// The last photo read. The disease check reads a photo more than once.
  ({String reference, Uint8List bytes})? _last;

  /// The reference of the photo picked, or null if none was chosen.
  Future<String?> pick() => channel.invokeMethod<String>('pick');

  /// The bytes of the photo picked as [reference].
  ///
  /// Throws [PortException] (`unavailable`) when it can no longer be read.
  Future<Uint8List> bytes(String reference) async {
    if (_last case final last? when last.reference == reference) {
      return last.bytes;
    }
    final Uint8List? bytes;
    try {
      bytes = await channel.invokeMethod<Uint8List>('read', {
        'reference': reference,
      });
    } on PlatformException {
      throw _unreadable();
    } on MissingPluginException {
      throw _unreadable();
    }
    if (bytes == null) throw _unreadable();
    _last = (reference: reference, bytes: bytes);
    return bytes;
  }

  @override
  Future<Uint8List> read(ArtifactRef ref) => bytes(ref.id);

  static PortException _unreadable() =>
      PortException(PortErrorCode.unavailable, 'the photo cannot be read');
}
