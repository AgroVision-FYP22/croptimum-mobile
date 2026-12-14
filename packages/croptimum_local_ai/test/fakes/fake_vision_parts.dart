import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';

/// Serves one photo, or throws [error].
final class FakeArtifactStore implements ArtifactStore {
  FakeArtifactStore(this.bytes);

  Uint8List bytes;
  Object? error;
  int reads = 0;

  @override
  Future<Uint8List> read(ArtifactRef ref) async {
    reads++;
    if (error case final Object thrown) throw thrown;
    return bytes;
  }
}

/// Returns [image] whatever the bytes are.
final class FakeImageDecoder implements ImageDecoder {
  FakeImageDecoder(this.image);

  DecodedImage image;
  bool fails = false;
  int decodes = 0;

  @override
  Future<DecodedImage> decode(Uint8List bytes, {required int maxSide}) async {
    decodes++;
    if (fails) throw ImageDecodeException();
    return image;
  }
}

/// Answers with [output], after [gate] if it is set.
final class FakeInferenceEngine implements InferenceEngine {
  FakeInferenceEngine(this.output);

  List<double> output;
  Object? error;
  Future<void>? gate;
  final List<TypedData> inputs = [];
  int running = 0;
  int mostRunning = 0;
  bool closed = false;

  @override
  Future<List<double>> run(TypedData input) async {
    inputs.add(input);
    running++;
    if (running > mostRunning) mostRunning = running;
    try {
      if (gate case final Future<void> wait) await wait;
      if (error case final Object thrown) throw thrown;
      return output;
    } finally {
      running--;
    }
  }

  @override
  Future<void> close() async => closed = true;
}
