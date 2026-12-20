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
