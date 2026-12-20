import 'dart:async';

import 'package:croptimum_contracts/croptimum_contracts.dart';

import 'slm_backend.dart';

final class ScriptedSlmBackend implements SlmBackend {
  ScriptedSlmBackend({required this._respond, this.contextTokens = 4096});

  final FutureOr<SlmGeneration> Function(SlmRequest, SlmCancellation) _respond;

  @override
  final int contextTokens;

  bool _loaded = false;
  bool _hasActiveSequence = false;
  int loads = 0;
  int unloads = 0;
  int resets = 0;

  @override
  Future<void> load(SlmCancellation cancellation) async {
    if (_loaded) throw StateError('The scripted model is already loaded.');
    loads++;
    _loaded = true;
  }

  @override
  Future<SlmPreparedPrompt> prepare(
    SlmRequest request,
    SlmCancellation cancellation,
  ) async =>
      SlmPreparedPrompt('${request.instructions}\n${request.input}'.runes);

  @override
  Future<SlmGeneration> generate(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
  ) async {
    if (!_loaded || _hasActiveSequence) {
      throw StateError('Generation requires available model state.');
    }
    _hasActiveSequence = true;
    final result = await _respond(request, cancellation);
    request.onOutput?.call(result.output);
    return result;
  }

  @override
  Future<void> resetSequence() async {
    resets++;
    _hasActiveSequence = false;
  }

  @override
  Future<void> unload() async {
    if (_hasActiveSequence) throw StateError('The sequence is still active.');
    unloads++;
    _loaded = false;
  }
}
