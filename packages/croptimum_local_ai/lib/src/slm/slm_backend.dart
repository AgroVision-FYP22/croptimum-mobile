import 'package:croptimum_contracts/croptimum_contracts.dart';

/// One configured model and runtime. Native adapters own their worker and
/// must cooperate with cancellation during long operations.
abstract interface class SlmBackend {
  int get contextTokens;

  /// A failed load releases any partially acquired resources.
  Future<void> load(SlmCancellation cancellation);

  /// Render the production template and tokenize the complete prompt.
  Future<SlmPreparedPrompt> prepare(
    SlmRequest request,
    SlmCancellation cancellation,
  );

  /// Enforce the output limit during generation, and apply the requested
  /// constraint or report it as unsupported. Complete after native work stops.
  Future<SlmGeneration> generate(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
  );

  /// Clean the active sequence after each attempted generation.
  Future<void> resetSequence();

  Future<void> unload();
}

final class SlmPreparedPrompt {
  SlmPreparedPrompt(
    Iterable<int> tokenIds, {
    Iterable<int> fixedPrefixTokens = const [],
  }) : tokenIds = List.unmodifiable(tokenIds),
       fixedPrefixTokens = List.unmodifiable(fixedPrefixTokens);

  final List<int> tokenIds;
  final List<int> fixedPrefixTokens;
}

final class SlmGeneration {
  const SlmGeneration({
    required this.output,
    required this.outputTokens,
    this.prefill,
    this.decode,
    this.timeToFirstToken,
    this.peakAppMemoryBytes,
    this.checkpointPath,
    this.checkpointTime,
    this.reusedPromptTokens,
  });

  final String output;
  final int outputTokens;
  final Duration? prefill;
  final Duration? decode;
  final Duration? timeToFirstToken;
  final int? peakAppMemoryBytes;
  final String? checkpointPath;
  final Duration? checkpointTime;
  final int? reusedPromptTokens;
}
