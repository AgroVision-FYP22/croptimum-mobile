import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/services.dart';

import 'turn_timing.dart';

final class AndroidSlmBackend implements SlmBackend {
  const AndroidSlmBackend();

  static const _channel = MethodChannel('croptimum/slm');

  Future<String?> modelPath() => _channel.invokeMethod<String>('modelPath');

  @override
  int get contextTokens => 2048;

  @override
  Future<void> load(SlmCancellation cancellation) =>
      _invoke<void>('load', cancellation);

  @override
  Future<SlmPreparedPrompt> prepare(
    SlmRequest request,
    SlmCancellation cancellation,
  ) async {
    final tokens = await _invoke<Int32List>('prepare', cancellation, {
      'instructions': utf8.encode(request.instructions),
      'input': utf8.encode(request.input),
    });
    return SlmPreparedPrompt(tokens!);
  }

  @override
  Future<SlmGeneration> generate(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
  ) async {
    final constraint = request.outputConstraint;
    if (constraint != null && constraint != 'json') {
      throw UnsupportedError('Unsupported local output constraint.');
    }
    final response = (await _invoke<Map<Object?, Object?>>(
      'generate',
      cancellation,
      {
        'tokens': Int32List.fromList(prompt.tokenIds),
        'limit': request.maxOutputTokens,
        'json': constraint == 'json',
        if (request.outputGrammar case final grammar?)
          'grammar': utf8.encode(grammar),
      },
    ))!;
    final output = utf8.decode(response['output'] as Uint8List);
    final metrics = response['metrics'] as Int64List;
    if (traceTurnTiming && metrics.length >= 6) {
      logTurnTiming('nativeGeneration', {
        'samplingUs': metrics[4],
        'tokenDecodeUs': metrics[5],
      });
    }
    if (output.isNotEmpty && !cancellation.isCancelled) {
      request.onOutput?.call(output);
    }
    return SlmGeneration(
      output: output,
      outputTokens: metrics[0],
      prefill: Duration(microseconds: metrics[1]),
      decode: Duration(microseconds: metrics[2]),
      timeToFirstToken: metrics[3] < 0
          ? null
          : Duration(microseconds: metrics[3]),
    );
  }

  @override
  Future<void> resetSequence() => _channel.invokeMethod<void>('reset');

  @override
  Future<void> unload() => _channel.invokeMethod<void>('unload');

  Future<T?> _invoke<T>(
    String name,
    SlmCancellation cancellation, [
    Object? arguments,
  ]) async {
    if (cancellation.isCancelled) {
      throw StateError('Local inference was cancelled.');
    }
    final subscription = cancellation.onCancel.listen((_) {
      unawaited(_cancelNative());
    });
    try {
      return await _channel.invokeMethod<T>(name, arguments);
    } finally {
      await subscription.cancel();
    }
  }

  Future<void> _cancelNative() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // A closing Android engine can remove the channel while cancelling.
    } on MissingPluginException {
      // Engine teardown also cancels the native worker.
    }
  }
}
