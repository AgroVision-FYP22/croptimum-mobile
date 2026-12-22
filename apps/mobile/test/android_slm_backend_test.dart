import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/android_slm_backend.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('croptimum/slm');
  final messenger = binding.defaultBinaryMessenger;
  const backend = AndroidSlmBackend();
  const request = SlmRequest(
    role: SlmRole.planner,
    instructions: 'Return JSON.',
    input: 'වැස්ස',
    maxOutputTokens: 16,
    outputConstraint: 'json',
    outputGrammar: 'root ::= "{}"',
  );

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'prepares Unicode inputs and decodes native output and timings',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'prepare':
            expect(utf8.decode(call.arguments['input'] as Uint8List), 'වැස්ස');
            return Int32List.fromList([1, 2, 3]);
          case 'generate':
            expect(call.arguments['tokens'], [1, 2, 3]);
            expect(call.arguments['limit'], 16);
            expect(call.arguments['json'], true);
            expect(
              utf8.decode(call.arguments['grammar'] as Uint8List),
              'root ::= "{}"',
            );
            return {
              'output': utf8.encode('{"v":1}'),
              'metrics': Int64List.fromList([5, 2000, 3000, 2500]),
            };
          default:
            fail('Unexpected call ${call.method}');
        }
      });
      final cancellation = SlmCancellation();
      final prompt = await backend.prepare(request, cancellation);
      final result = await backend.generate(request, prompt, cancellation);
      expect(result.output, '{"v":1}');
      expect(result.outputTokens, 5);
      expect(result.prefill, const Duration(milliseconds: 2));
      expect(result.timeToFirstToken, const Duration(microseconds: 2500));
    },
  );

  test(
    'passes only the shared token prefix to checkpoint generation',
    () async {
      const fixedRequest = SlmRequest(
        role: SlmRole.planner,
        instructions: 'Fixed rules. Dynamic input.',
        fixedInstructionPrefix: 'Fixed rules. ',
        input: 'private question',
        maxOutputTokens: 16,
      );
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'prepare') {
          final instructions = utf8.decode(
            call.arguments['instructions'] as Uint8List,
          );
          if (instructions == 'Fixed rules. A') {
            return Int32List.fromList([1, 2, 3, 8]);
          }
          if (instructions == 'Fixed rules. Z') {
            return Int32List.fromList([1, 2, 3, 9]);
          }
          return Int32List.fromList([1, 2, 3, 4, 5]);
        }
        if (call.method == 'generate') {
          expect(call.arguments['role'], 'planner');
          expect(call.arguments['fixedPrefix'], [1, 2, 3]);
          return {
            'output': utf8.encode('ok'),
            'metrics': Int64List.fromList([1, 2, 3, 4]),
            'cachePath': 'restored',
            'cacheUs': 123,
            'reusedTokens': 3,
          };
        }
        fail('Unexpected call ${call.method}');
      });
      final cancellation = SlmCancellation();
      final prompt = await backend.prepare(fixedRequest, cancellation);
      expect(prompt.fixedPrefixTokens, [1, 2, 3]);
      final result = await backend.generate(fixedRequest, prompt, cancellation);
      expect(result.checkpointPath, 'restored');
      expect(result.checkpointTime, const Duration(microseconds: 123));
      expect(result.reusedPromptTokens, 3);
    },
  );

  test('sends examples as turns and caches through them', () async {
    const withExamples = SlmRequest(
      role: SlmRole.planner,
      instructions: 'Rules.',
      fixedInstructionPrefix: 'Rules.',
      examples: [SlmExample(input: 'Is it windy?', output: 'weather')],
      input: 'Hello',
      maxOutputTokens: 8,
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(
        [
          for (final part in call.arguments['examples'] as List)
            utf8.decode(part as Uint8List),
        ],
        ['Is it windy?', 'weather'],
      );
      expect(
        utf8.decode(call.arguments['instructions'] as Uint8List),
        'Rules.',
      );
      final input = utf8.decode(call.arguments['input'] as Uint8List);
      return Int32List.fromList([1, 2, 3, 4, input.codeUnitAt(0), 9]);
    });
    final prompt = await backend.prepare(withExamples, SlmCancellation());
    expect(prompt.fixedPrefixTokens, [1, 2, 3, 4]);
  });

  test(
    'does not cache a prefix that does not match the instructions',
    () async {
      var prepareCalls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'prepare');
        prepareCalls++;
        return Int32List.fromList([1, 2, 3]);
      });
      const invalid = SlmRequest(
        role: SlmRole.planner,
        instructions: 'Actual instructions',
        fixedInstructionPrefix: 'Different instructions',
        input: 'question',
        maxOutputTokens: 4,
      );
      final prompt = await backend.prepare(invalid, SlmCancellation());
      expect(prompt.fixedPrefixTokens, isEmpty);
      expect(prepareCalls, 1);
    },
  );

  test(
    'forwards cancellation and waits for the native request to settle',
    () async {
      final started = Completer<void>();
      final cancelled = Completer<void>();
      final release = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'load') {
          started.complete();
          await release.future;
        } else {
          expect(call.method, 'cancel');
          cancelled.complete();
        }
        return null;
      });
      final signal = SlmCancellation();
      var finished = false;
      final result = backend.load(signal).whenComplete(() => finished = true);
      await started.future;
      signal.cancel();
      await cancelled.future;
      expect(finished, false);
      release.complete();
      await result;
    },
  );
}
