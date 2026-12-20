import 'dart:io';

import 'package:crypto/crypto.dart';

/// Downloads the fixed Liquid AI artifact to Android's private no-backup area.
final class AndroidLocalModel {
  AndroidLocalModel(String path) : _file = File(path);

  static const sizeBytes = 468624320;
  static const _sha256 =
      '684e8406dc13321452b3f6aeca432776e2a6a7e1ad6c23f7887b8fe3efbe2efa';
  static final _url = Uri.parse(
    'https://huggingface.co/LiquidAI/LFM2-700M-GGUF/resolve/'
    'fd39e80d7a5ac61494ffff577e61bbbfddbd0d02/LFM2-700M-Q4_K_M.gguf',
  );

  final File _file;
  Future<void>? _download;

  Future<bool> isInstalled() async => (await _file.stat()).size == sizeBytes;

  Future<void> install(void Function(int bytes) onProgress) =>
      _download ??= _install(onProgress).whenComplete(() => _download = null);

  Future<void> _install(void Function(int bytes) onProgress) async {
    if (await isInstalled()) return;
    final file = File('${_file.path}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client.getUrl(_url);
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok ||
          (response.contentLength >= 0 &&
              response.contentLength != sizeBytes)) {
        throw const FormatException('Unexpected model download response.');
      }
      var received = 0;
      final output = await file.open(mode: FileMode.write);
      late final Digest digest;
      try {
        final chunks = response.timeout(const Duration(seconds: 45));
        final source = () async* {
          await for (final chunk in chunks) {
            received += chunk.length;
            if (received > sizeBytes) {
              throw const FormatException('Model exceeded its expected size.');
            }
            await output.writeFrom(chunk);
            onProgress(received);
            yield chunk;
          }
        }();
        digest = await sha256.bind(source).single;
        await output.flush();
      } finally {
        await output.close();
      }
      if (received != sizeBytes || digest.toString() != _sha256) {
        throw const FormatException('Model checksum or size did not match.');
      }
      await file.rename(_file.path);
    } finally {
      client.close(force: true);
      if (await file.exists()) await file.delete();
    }
  }
}
