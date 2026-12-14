import 'dart:typed_data';

/// Runs one model. Failures are `PortException`s.
abstract interface class InferenceEngine {
  /// The raw output values for an input tensor; still quantised for an int8
  /// model.
  Future<List<double>> run(TypedData input);

  /// Releases the model. The engine cannot be used again.
  Future<void> close();
}
