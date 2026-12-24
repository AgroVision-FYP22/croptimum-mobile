import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:crypto/crypto.dart' as crypto;

import 'local_models.dart';
import 'role_adapters.dart';

/// Downloads the shared model and the role adapters to Android's private
/// no-backup area. Files already there are kept, so an interrupted
/// installation continues with the first missing file.
final class AndroidLocalModel {
  /// [adapters] leaves out a role whose adapter is off or supplied by hand.
  AndroidLocalModel(
    String path, {
    PinnedFile model = baseModel,
    Map<SlmRole, PinnedFile> adapters = const {},
  }) : _files = [
         (model, File(path), false),
         for (final MapEntry(key: role, value: adapter) in adapters.entries)
           (adapter, roleAdapterFile(path, role), true),
       ];

  /// The third value says whether the content is checked too. Two versions of
  /// an adapter have the same size, so its size alone cannot show an old one.
  final List<(PinnedFile, File, bool)> _files;
  Future<void>? _download;

  /// Size of all files together.
  int get sizeBytes => _files.fold(0, (sum, f) => sum + f.$1.sizeBytes);

  Future<bool> isInstalled() async {
    for (final (pinned, file, byContent) in _files) {
      if (!await _has(pinned, file, byContent)) return false;
    }
    return true;
  }

  /// Reports the bytes that are in place, of [sizeBytes].
  Future<void> install(void Function(int bytes) onProgress) =>
      _download ??= _install(onProgress).whenComplete(() => _download = null);

  Future<void> _install(void Function(int bytes) onProgress) async {
    var done = 0;
    for (final (pinned, file, byContent) in _files) {
      if (!await _has(pinned, file, byContent)) {
        await _fetch(pinned, file, (bytes) => onProgress(done + bytes));
      }
      onProgress(done += pinned.sizeBytes);
    }
  }

  static Future<bool> _has(PinnedFile pinned, File file, bool byContent) async {
    if ((await file.stat()).size != pinned.sizeBytes) return false;
    if (!byContent) return true;
    final digest = await crypto.sha256.bind(file.openRead()).single;
    return digest.toString() == pinned.sha256;
  }

  static Future<void> _fetch(
    PinnedFile pinned,
    File target,
    void Function(int bytes) onProgress,
  ) async {
    final url = pinned.url;
    if (url == null) throw UnpublishedFile(pinned.name);
    final file = File('${target.path}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok ||
          (response.contentLength >= 0 &&
              response.contentLength != pinned.sizeBytes)) {
        throw const FormatException('Unexpected model download response.');
      }
      var received = 0;
      final output = await file.open(mode: FileMode.write);
      late final crypto.Digest digest;
      try {
        final chunks = response.timeout(const Duration(seconds: 45));
        final source = () async* {
          await for (final chunk in chunks) {
            received += chunk.length;
            if (received > pinned.sizeBytes) {
              throw const FormatException('Model exceeded its expected size.');
            }
            await output.writeFrom(chunk);
            onProgress(received);
            yield chunk;
          }
        }();
        digest = await crypto.sha256.bind(source).single;
        await output.flush();
      } finally {
        await output.close();
      }
      if (received != pinned.sizeBytes || digest.toString() != pinned.sha256) {
        throw const FormatException('Model checksum or size did not match.');
      }
      await file.rename(target.path);
    } finally {
      client.close(force: true);
      if (await file.exists()) await file.delete();
    }
  }
}
