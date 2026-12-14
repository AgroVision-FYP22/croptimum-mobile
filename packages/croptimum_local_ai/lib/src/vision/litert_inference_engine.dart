import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:flutter_litert/flutter_litert.dart';

import 'inference_engine.dart';
import 'vision_manifest.dart';

/// Runs the manifest's model with LiteRT, off the calling isolate, one input at
/// a time. The model is loaded on first use and reused.
///
/// The XNNPACK delegate is always on: with it the int8 outputs equal the ones
/// the conversion was verified with; the other kernels differ by several steps.
final class LiteRtInferenceEngine implements InferenceEngine {
  /// [loadModel] supplies the bytes of `manifest.modelFile`.
  LiteRtInferenceEngine({
    required this._manifest,
    required this._loadModel,
    this._threads = 2,
  });

  final VisionManifest _manifest;
  final Future<Uint8List> Function() _loadModel;
  final int _threads;

  Future<_Session>? _session;
  Future<void> _running = Future.value();
  bool _closed = false;

  @override
  Future<List<double>> run(TypedData input) {
    if (_closed) {
      return Future.error(PortException(PortErrorCode.unavailable, 'closed'));
    }
    final result = _running.then((_) => _invoke(input));
    _running = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<List<double>> _invoke(TypedData input) async {
    final session = await (_session ??= _open());
    // The plugin's worker never answers for an input of the wrong size.
    if (input.lengthInBytes != session.inputBytes) {
      throw PortException(PortErrorCode.invalidArgument, 'input size is wrong');
    }
    final output = Uint8List(session.outputBytes);
    try {
      await session.isolate.run(
        input.buffer.asUint8List(input.offsetInBytes, input.lengthInBytes),
        output,
      );
    } catch (error) {
      throw PortException(
        PortErrorCode.unavailable,
        'inference failed: ${error.runtimeType}',
      );
    }
    return switch (_manifest.output.dtype) {
      TensorDtype.int8 => [
        for (final value in Int8List.view(output.buffer)) value.toDouble(),
      ],
      TensorDtype.float32 => [...Float32List.view(output.buffer)],
    };
  }

  @override
  Future<void> close() async {
    _closed = true;
    // Freeing the model under a running inference would crash the app.
    await _running;
    final opening = _session;
    _session = null;
    if (opening == null) return;
    final _Session session;
    try {
      session = await opening;
    } on PortException {
      return; // It never opened; the caller of run was told.
    }
    await session.isolate.close();
    session.interpreter.close();
    session.delegate.delete();
  }

  /// A failed load is forgotten, so a later call can try again.
  Future<_Session> _open() async {
    try {
      return await _load();
    } on PortException {
      _session = null;
      rethrow;
    }
  }

  Future<_Session> _load() async {
    final Uint8List model;
    try {
      model = await _loadModel();
    } catch (error) {
      throw PortException(
        PortErrorCode.unavailable,
        'model not loaded: ${error.runtimeType}',
      );
    }
    if (!_manifest.modelFile.matches(model)) {
      throw PortException(
        PortErrorCode.corrupt,
        'model does not match the manifest',
      );
    }
    XNNPackDelegate? delegate;
    Interpreter? interpreter;
    // The plugin also throws Errors, e.g. when the native library is missing.
    try {
      final xnnpack = XNNPackDelegateOptions(numThreads: _threads);
      delegate = XNNPackDelegate(options: xnnpack);
      xnnpack.delete();
      final options = InterpreterOptions()
        ..threads = _threads
        ..addDelegate(delegate);
      interpreter = Interpreter.fromBuffer(model, options: options);
      options.delete();
      interpreter.allocateTensors();
      _checkTensors(interpreter);
      return _Session(
        interpreter,
        delegate,
        await IsolateInterpreter.create(address: interpreter.address),
        interpreter.getInputTensor(0).numBytes(),
        interpreter.getOutputTensor(0).numBytes(),
      );
    } catch (error) {
      interpreter?.close();
      delegate?.delete();
      if (error is PortException) rethrow;
      throw PortException(
        PortErrorCode.unavailable,
        'model not opened: ${error.runtimeType}',
      );
    }
  }

  void _checkTensors(Interpreter interpreter) {
    final input = _manifest.input;
    final output = _manifest.output;
    final checks = [
      (
        interpreter.getInputTensor(0),
        [1, input.height, input.width, 3],
        input.dtype,
        input.scale,
        input.zeroPoint,
      ),
      (
        interpreter.getOutputTensor(0),
        [1, _manifest.labels.length],
        output.dtype,
        output.scale,
        output.zeroPoint,
      ),
    ];
    for (final (tensor, shape, dtype, scale, zeroPoint) in checks) {
      final type = switch (dtype) {
        TensorDtype.int8 => TensorType.int8,
        TensorDtype.float32 => TensorType.float32,
      };
      final quantised =
          dtype == TensorDtype.float32 ||
          ((tensor.params.scale - scale).abs() < 1e-6 &&
              tensor.params.zeroPoint == zeroPoint);
      if (tensor.type != type ||
          tensor.shape.join('x') != shape.join('x') ||
          !quantised) {
        throw PortException(
          PortErrorCode.corrupt,
          'model tensors do not match the manifest',
        );
      }
    }
  }
}

final class _Session {
  _Session(
    this.interpreter,
    this.delegate,
    this.isolate,
    this.inputBytes,
    this.outputBytes,
  );

  final Interpreter interpreter;
  final XNNPackDelegate delegate;
  final IsolateInterpreter isolate;
  final int inputBytes;
  final int outputBytes;
}
