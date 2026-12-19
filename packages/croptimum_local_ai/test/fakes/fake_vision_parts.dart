import 'dart:async';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';

/// Serves one photo, or throws [error].
final class FakeArtifactStore implements ArtifactStore {
  FakeArtifactStore(this.bytes);

  Uint8List bytes;
  Object? error;
  void Function()? onRead;
  int reads = 0;

  @override
  Future<Uint8List> read(ArtifactRef ref) async {
    reads++;
    onRead?.call();
    if (error case final Object thrown) throw thrown;
    return bytes;
  }
}

/// Returns [image] whatever the bytes are.
final class FakeImageDecoder implements ImageDecoder {
  FakeImageDecoder(this.image);

  DecodedImage image;
  bool fails = false;
  Object? error;
  int decodes = 0;

  @override
  Future<DecodedImage> decode(Uint8List bytes, {required int maxSide}) async {
    decodes++;
    if (error case final Object thrown) throw thrown;
    if (fails) throw ImageDecodeException();
    return image;
  }
}

/// Runs work where it is called, except the call numbered [failing], which
/// throws an [Error] instead.
final class FakeOffThread {
  FakeOffThread({required this.failing});

  final int failing;
  int calls = 0;

  Future<R> run<R>(R Function() work) async {
    if (++calls == failing) throw StateError('worker');
    return work();
  }
}

/// Answers with [output], after [gate] if it is set.
final class FakeInferenceEngine implements InferenceEngine {
  FakeInferenceEngine(this.output);

  List<double> output;
  Object? error;
  Future<void>? gate;
  Object? closeError;
  final Completer<void> _started = Completer();

  /// Completes when the first run starts.
  Future<void> get started => _started.future;
  final List<TypedData> inputs = [];
  int running = 0;
  int mostRunning = 0;
  bool closed = false;

  @override
  Future<List<double>> run(TypedData input) async {
    inputs.add(input);
    if (!_started.isCompleted) _started.complete();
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
  Future<void> close() async {
    if (closeError case final Object thrown) throw thrown;
    closed = true;
  }
}
