import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_mobile/app/android_residency_backend.dart';
import 'package:croptimum_mobile/app/assistant_composition.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('croptimum/slm');
  final messenger = binding.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  const request = SlmRequest(
    role: SlmRole.planner,
    instructions: 'fixed rest',
    fixedInstructionPrefix: 'fixed',
    input: 'x',
    maxOutputTokens: 8,
  );
  final prompt = SlmPreparedPrompt([1, 2, 3, 4], fixedPrefixTokens: [1, 2]);

  Map<String, Object?> info({
    int sequences = 4,
    bool verified = false,
    List<String> resident = const [],
  }) => {
    'sequenceCapacity': sequences,
    'contextTokens': 2048,
    'supportsSequenceCopy': sequences > 1,
    'stateVerified': verified,
    'identity': 'model:llama:ctx2048:seq$sequences',
    'residentRoles': resident,
  };

  void mock(Map<String, Object? Function(MethodCall)> handlers) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final handler = handlers[call.method];
      if (handler == null) fail('Unexpected call ${call.method}');
      return handler(call);
    });
  }

  Map<String, Object?> generated(String path, {int reused = 0}) => {
    'output': Uint8List.fromList('ok'.codeUnits),
    'metrics': Int64List.fromList([2, 3000, 4000, 3500, 0, 0]),
    'cachePath': path,
    'reusedTokens': reused,
    'cacheUs': 1500,
  };

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('is not residency capable until the native layer says so', () {
    final backend = AndroidResidencyBackend();
    expect(backend.residencyCapabilities.supportsResidency, isFalse);
    expect(backend.residencyCapabilities.residencyBlocker, 'model_not_loaded');
    expect(backend.compatibilityIdentity, isEmpty);
  });

  test(
    'reads the cache identity of each role and the adapter memory',
    () async {
      mock({
        'load': (_) => null,
        'residencyInfo': (_) => {
          ...info(),
          'identities': {
            'planner': 'm:adapter=a@1.0',
            'judge': 'm:adapter=none',
          },
          'adapterBytes': 20212352,
        },
      });
      final backend = AndroidResidencyBackend();
      expect(backend.compatibilityIdentityFor(SlmRole.planner), isEmpty);
      await backend.load(SlmCancellation());
      expect(
        backend.compatibilityIdentityFor(SlmRole.planner),
        'm:adapter=a@1.0',
      );
      expect(backend.compatibilityIdentityFor(SlmRole.judge), 'm:adapter=none');
      expect(backend.residencyCapabilities.adapterBytes, 20212352);
    },
  );

  test('load requests the shared context and reads native capabilities', () async {
    mock({'load': (_) => null, 'residencyInfo': (_) => info()});
    final backend = AndroidResidencyBackend();
    await backend.load(SlmCancellation());
    expect(calls.first.method, 'load');
    expect(calls.first.arguments, {'residency': true});
    final caps = backend.residencyCapabilities;
    expect(caps.sequenceCapacity, 4);
    expect(caps.supportsSequenceCopy, isTrue);
    expect(caps.contextTokens, 2048);
    // Copy support alone is not residency: the native state check is separate.
    expect(caps.stateVerified, isFalse);
    expect(caps.supportsResidency, isFalse);
    expect(caps.residencyBlocker, 'state_copy_not_verified');
    expect(backend.compatibilityIdentity, 'model:llama:ctx2048:seq4');
  });

  test(
    'a verified native marker enables residency and lists resident roles',
    () async {
      mock({
        'load': (_) => null,
        'residencyInfo': (_) =>
            info(verified: true, resident: ['planner', 'judge']),
      });
      final backend = AndroidResidencyBackend();
      await backend.load(SlmCancellation());
      expect(backend.residencyCapabilities.supportsResidency, isTrue);
      expect(backend.residencyCapabilities.residentSlots, 3);
      expect(backend.residentRoles, {SlmRole.planner, SlmRole.judge});
    },
  );

  test('a single-sequence native context reports its blocker', () async {
    mock({'load': (_) => null, 'residencyInfo': (_) => info(sequences: 1)});
    final backend = AndroidResidencyBackend();
    await backend.load(SlmCancellation());
    expect(backend.residencyCapabilities.supportsResidency, isFalse);
    expect(
      backend.residencyCapabilities.residencyBlocker,
      'single_sequence_context',
    );
  });

  test('says why the phone could not hold the resident context', () async {
    mock({
      'load': (_) => null,
      'residencyInfo': (_) => {
        ...info(sequences: 1),
        'limitation': 'low_memory_for_resident_context',
      },
    });
    final backend = AndroidResidencyBackend();
    await backend.load(SlmCancellation());
    expect(backend.contextTokens, 2048);
    expect(backend.residencyCapabilities.supportsResidency, isFalse);
    expect(
      backend.residencyCapabilities.residencyBlocker,
      'low_memory_for_resident_context',
    );
  });

  test('a fixed prompt over the limit fails with the native message', () async {
    const message = 'The fixed planner prompt is too long to cache';
    mock({
      'generate': (_) =>
          throw PlatformException(code: 'inference', message: message),
    });
    await expectLater(
      AndroidResidencyBackend().generateWithPath(
        request,
        prompt,
        SlmCancellation(),
        KvExecutionPath.prefill,
      ),
      throwsA(
        isA<PlatformException>().having((e) => e.message, 'message', message),
      ),
    );
  });

  test('execution paths map to native paths and persistence', () async {
    mock({
      'load': (_) => null,
      'generate': (call) => generated(
        call.arguments['path'] == 'resident' ? 'resident' : 'prefill',
      ),
      'residencyInfo': (_) => info(verified: true),
    });
    final backend = AndroidResidencyBackend();
    await backend.load(SlmCancellation());
    calls.clear();
    await backend.generateWithPath(
      request,
      prompt,
      SlmCancellation(),
      KvExecutionPath.prefill,
    );
    expect(calls.single.arguments['path'], 'prefill');
    expect(calls.single.arguments['persist'], true);
    expect(calls.single.arguments['role'], 'planner');
    calls.clear();
    await backend.generateWithPath(
      request,
      prompt,
      SlmCancellation(),
      KvExecutionPath.resident,
    );
    expect(calls.first.arguments['path'], 'resident');
    expect(calls.first.arguments.containsKey('persist'), isFalse);
    // A resident call reconciles the native resident set afterwards.
    expect(calls.last.method, 'residencyInfo');
    await expectLater(
      backend.generateWithPath(
        request,
        prompt,
        SlmCancellation(),
        KvExecutionPath.unavailable,
      ),
      throwsStateError,
    );
  });

  test(
    'the full-prefill arm never asks for a checkpoint to be written',
    () async {
      mock({'generate': (_) => generated('prefill')});
      final backend = AndroidResidencyBackend(persistCheckpoints: false);
      await backend.generateWithPath(
        request,
        prompt,
        SlmCancellation(),
        KvExecutionPath.prefill,
      );
      expect(calls.single.arguments.containsKey('persist'), isFalse);
    },
  );

  test('only restored and resident states count as reused tokens', () {
    SlmGeneration raw(String path, int reused) => SlmGeneration(
      output: 'x',
      outputTokens: 1,
      prefill: const Duration(milliseconds: 3),
      checkpointPath: path,
      checkpointTime: const Duration(milliseconds: 2),
      reusedPromptTokens: reused,
    );
    expect(
      AndroidResidencyBackend.mapGeneration(raw('restored', 2))
          .reusedPromptTokens,
      2,
    );
    expect(
      AndroidResidencyBackend.mapGeneration(raw('resident', 2))
          .reusedPromptTokens,
      2,
    );
    expect(
      AndroidResidencyBackend.mapGeneration(raw('fallback', 0))
          .reusedPromptTokens,
      0,
    );
    expect(
      AndroidResidencyBackend.mapGeneration(raw('prefill', 0))
          .reusedPromptTokens,
      0,
    );
    // A just-created checkpoint prefilled the prefix: no reuse, time counted.
    final created = AndroidResidencyBackend.mapGeneration(raw('created', 2));
    expect(created.reusedPromptTokens, 0);
    expect(created.prefill, const Duration(milliseconds: 5));
  });

  test('persisted checkpoints need tokens and an identity', () async {
    var response = <String, Object?>{
      'tokens': Int32List.fromList([1, 2]),
      'identity': 'id',
    };
    mock({'persistedCheckpoint': (_) => response});
    final backend = AndroidResidencyBackend();
    final found = await backend.persistedCheckpoint(SlmRole.judge);
    expect(calls.single.arguments, {'role': 'judge'});
    expect(found!.tokenIds, [1, 2]);
    expect(found.compatibilityIdentity, 'id');
    response = {'identity': 'id'};
    expect(await backend.persistedCheckpoint(SlmRole.judge), isNull);
  });

  test(
    'retain and release send the role and update the resident set',
    () async {
      var resident = <String>[];
      mock({
        'retainRole': (_) {
          resident = ['synthesizer'];
          return true;
        },
        'releaseRole': (_) => null,
        'residencyInfo': (_) => info(verified: true, resident: resident),
      });
      final backend = AndroidResidencyBackend();
      final kept = await backend.retainRole(
        SlmRole.synthesizer,
        KvRoleCheckpoint(
          role: SlmRole.synthesizer,
          compatibilityIdentity: 'model:llama:ctx2048:seq4',
          tokenIds: [5, 6, 7],
        ),
      );
      expect(kept, isTrue);
      expect(calls.first.arguments['role'], 'synthesizer');
      expect(calls.first.arguments['tokens'], [5, 6, 7]);
      expect(backend.residentRoles, {SlmRole.synthesizer});
      await backend.releaseRole(SlmRole.synthesizer);
      expect(calls.last.method, 'releaseRole');
      expect(backend.residentRoles, isEmpty);
    },
  );

  test(
    'a retain the native layer refused is not reported as resident',
    () async {
      mock({
        'retainRole': (_) => false,
        'residencyInfo': (_) => info(verified: true),
      });
      final backend = AndroidResidencyBackend();
      expect(
        await backend.retainRole(
          SlmRole.planner,
          KvRoleCheckpoint(
            role: SlmRole.planner,
            compatibilityIdentity: 'i',
            tokenIds: [1],
          ),
        ),
        isFalse,
      );
      expect(backend.residentRoles, isEmpty);
    },
  );

  test('process memory keeps every reported figure separate', () async {
    mock({
      'processMemory': (_) => {
        'pssKiB': 700000,
        'rssKiB': 800000,
        'rssHighWaterKiB': 850000,
        'anonymousRssKiB': 200000,
        'fileRssKiB': 600000,
        'swapKiB': 10,
      },
    });
    final sample = (await AndroidResidencyBackend().sampleProcessMemory())!;
    expect(sample.pssKiB, 700000);
    expect(sample.rssKiB, 800000);
    expect(sample.rssHighWaterKiB, 850000);
    expect(sample.anonymousKiB, 200000);
    expect(sample.fileKiB, 600000);
    expect(sample.swapKiB, 10);
  });

  test('the debug KV mode is off unless a debug build names a mode', () {
    expect(resolveDebugKvMode('adaptive', debug: false), isNull);
    expect(resolveDebugKvMode('', debug: true), isNull);
    expect(resolveDebugKvMode('off', debug: true), isNull);
    expect(resolveDebugKvMode('nonsense', debug: true), isNull);
    expect(resolveDebugKvMode('adaptive', debug: true), KvPolicyMode.adaptive);
    expect(
      resolveDebugKvMode('fullPrefill', debug: true),
      KvPolicyMode.fullPrefill,
    );
  });
}
