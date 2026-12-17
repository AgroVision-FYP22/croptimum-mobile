import 'dart:async';

enum SlmRole { planner, synthesizer, judge }

final class SlmRequest {
  const SlmRequest({
    required this.role,
    required this.instructions,
    required this.input,
    required this.maxOutputTokens,
    this.outputConstraint,
    this.timeout,
    this.cancellation,
    this.onOutput,
  });

  final SlmRole role;
  final String instructions;
  final String input;
  final int maxOutputTokens;
  final String? outputConstraint;
  final Duration? timeout;
  final SlmCancellation? cancellation;

  /// Receives streamed text for diagnostics and presentation. The completed
  /// output must still be decoded and validated before use.
  final void Function(String text)? onOutput;
}

/// A one-shot signal. Adapters also check [isCancelled] before starting work.
final class SlmCancellation {
  final _listeners = StreamController<void>.broadcast(sync: true);
  bool _cancelled = false;

  bool get isCancelled => _cancelled;
  Stream<void> get onCancel => _listeners.stream;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _listeners.add(null);
    unawaited(_listeners.close());
  }
}

enum SlmFailureReason {
  invalidRequest,
  contextOverflow,
  cancelled,
  timedOut,
  unavailable,
  runtimeFailure,
}

final class SlmMetrics {
  const SlmMetrics({
    required this.elapsed,
    required this.queue,
    this.modelLoad,
    this.promptTokens,
    this.outputTokens,
    this.prefill,
    this.decode,
    this.timeToFirstToken,
    this.peakAppMemoryBytes,
  });

  final Duration elapsed;
  final Duration queue;
  final Duration? modelLoad;
  final int? promptTokens;
  final int? outputTokens;
  final Duration? prefill;
  final Duration? decode;
  final Duration? timeToFirstToken;
  final int? peakAppMemoryBytes;
}

sealed class SlmResult {
  const SlmResult(this.metrics);

  final SlmMetrics metrics;
}

final class SlmSuccess extends SlmResult {
  const SlmSuccess(this.output, super.metrics);
  final String output;
}

final class SlmFailure extends SlmResult {
  const SlmFailure(this.reason, super.metrics);
  final SlmFailureReason reason;
}

/// Model-independent entry point for local inference callers.
abstract interface class SlmInference {
  Future<SlmResult> infer(SlmRequest request);
}
