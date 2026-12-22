import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/services.dart';

import 'turn_timing.dart';

final class AndroidSlmBackend implements SlmBackend {
  const AndroidSlmBackend({this.adapters = const {}});

  /// The adapter each role runs with; a role that is not listed runs without
  /// one. The native side verifies each file when it loads the model, applies
  /// exactly the listed adapter to every call, and fails the calls of a role
  /// whose adapter it could not use.
  final Map<SlmRole, RoleAdapter> adapters;

  static const _channel = MethodChannel('croptimum/slm');

  Future<String?> modelPath() => _channel.invokeMethod<String>('modelPath');

  @override
  int get contextTokens => 2048;

  /// [residency] loads the shared multi-sequence context used by role KV
  /// residency; the default keeps the single-sequence production context.
  @override
  Future<void> load(SlmCancellation cancellation, {bool residency = false}) =>
      _invoke<void>(
        'load',
        cancellation,
        !residency && adapters.isEmpty
            ? null
            : {
                if (residency) 'residency': true,
                if (adapters.isNotEmpty)
                  'adapters': {
                    for (final MapEntry(key: role, value: adapter)
                        in adapters.entries)
                      role.name: ?_arguments(adapter),
                  },
              },
      );

  @override
  Future<SlmPreparedPrompt> prepare(
    SlmRequest request,
    SlmCancellation cancellation,
  ) async {
    final examples = [
      for (final example in request.examples) ...[
        utf8.encode(example.input),
        utf8.encode(example.output),
      ],
    ];
    Future<Int32List> render(String instructions, String input) async =>
        (await _invoke<Int32List>('prepare', cancellation, {
          'instructions': utf8.encode(instructions),
          if (examples.isNotEmpty) 'examples': examples,
          'input': utf8.encode(input),
        }))!;
    final tokens = await render(request.instructions, request.input);
    final fixed = request.fixedInstructionPrefix;
    if (fixed == null ||
        fixed.isEmpty ||
        !request.instructions.startsWith(fixed)) {
      return SlmPreparedPrompt(tokens);
    }
    // With examples and wholly fixed instructions, everything before the input
    // is fixed. Otherwise the fixed part ends inside the instructions.
    final throughExamples =
        examples.isNotEmpty && fixed == request.instructions;
    Future<Int32List> boundary(String mark) =>
        throughExamples ? render(fixed, mark) : render('$fixed$mark', '""');
    final first = await boundary('A');
    final second = await boundary('Z');
    var common = 0;
    while (common < tokens.length - 1 &&
        common < first.length &&
        common < second.length &&
        tokens[common] == first[common] &&
        tokens[common] == second[common]) {
      common++;
    }
    return SlmPreparedPrompt(tokens, fixedPrefixTokens: tokens.take(common));
  }

  @override
  Future<SlmGeneration> generate(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation,
  ) => generateAt(request, prompt, cancellation);

  /// Generate along an explicit cache [path] (`prefill`, `restore` or
  /// `resident`). Without a path the original checkpoint behaviour applies.
  /// [persist] lets a `prefill` call also create the role's disk checkpoint.
  Future<SlmGeneration> generateAt(
    SlmRequest request,
    SlmPreparedPrompt prompt,
    SlmCancellation cancellation, {
    String? path,
    bool persist = false,
  }) async {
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
        if (adapters.isNotEmpty || prompt.fixedPrefixTokens.isNotEmpty) ...{
          'role': request.role.name,
        },
        'adapter': ?_arguments(adapters[request.role]),
        if (prompt.fixedPrefixTokens.isNotEmpty)
          'fixedPrefix': Int32List.fromList(prompt.fixedPrefixTokens),
        if (request.outputGrammar case final grammar?)
          'grammar': utf8.encode(grammar),
        if (path != null) 'path': path,
        if (path != null && persist) 'persist': true,
      },
    ))!;
    final output = utf8.decode(response['output'] as Uint8List);
    final metrics = response['metrics'] as Int64List;
    if (traceTurnTiming && metrics.length >= 6) {
      logTurnTiming('nativeGeneration', {
        'samplingUs': metrics[4],
        'tokenDecodeUs': metrics[5],
      });
      logTurnTiming('checkpoint', {
        'path': response['cachePath'],
        'reusedTokens': response['reusedTokens'],
        'elapsedUs': response['cacheUs'],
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
      checkpointPath: response['cachePath'] as String?,
      checkpointTime: response['cacheUs'] == null
          ? null
          : Duration(microseconds: response['cacheUs'] as int),
      reusedPromptTokens: response['reusedTokens'] as int?,
    );
  }

  static Map<String, Object>? _arguments(RoleAdapter? adapter) =>
      adapter == null
      ? null
      : {'sha256': adapter.sha256, 'scale': adapter.scale};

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
