import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'app/android_residency_backend.dart';
import 'app/android_slm_backend.dart';

/// Debug-only measurements of long role prompts and adapter swaps on the real
/// native runtime. The prompts are neutral filler text, so no output here says
/// anything about answer quality.
///
/// Checkpoints go to the cache folder; the app's own are not touched.
///
/// Build: flutter build apk --debug --target lib/kv_long_prompt_probe.dart
/// Run one phase per process start, with the phase as the initial route:
///   `adb shell am start -n <app>/.MainActivity --es route '/size?ctx=5120&seq=4'`
///
/// Phases:
///   /size?ctx=&seq=&reps=   cost and benefit of one context configuration
///   /limits                 the limit per prompt, shared cells, low memory
///   /swap?second=&a=&b=     two adapters, by the SHA-256 of their files
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text('Long prompt probe')),
    ),
  );
  final route = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  unawaited(_Probe(Uri.parse(route)).run());
}

const _channel = MethodChannel('croptimum/slm');
const _sequences = {
  SlmRole.planner: 1,
  SlmRole.synthesizer: 2,
  SlmRole.judge: 3,
};

/// Target length of each fixed prompt, in tokens.
const _lengths = {
  SlmRole.planner: 1000,
  SlmRole.synthesizer: 1092,
  SlmRole.judge: 878,
};

final class _Probe {
  _Probe(this.phase);

  final Uri phase;
  final cancellation = SlmCancellation();
  AndroidResidencyBackend backend = AndroidResidencyBackend();
  final clock = Stopwatch()..start();
  bool passed = true;

  void emit(String event, Map<String, Object?> value) =>
      debugPrint('KvLongPrompt ${jsonEncode({'event': event, ...value})}');

  void check(String name, bool ok, [Map<String, Object?> detail = const {}]) {
    passed = passed && ok;
    emit('check', {'name': name, 'ok': ok, ...detail});
  }

  Future<void> run() async {
    emit('start', {'phase': '$phase'});
    try {
      switch (phase.path) {
        case '/size':
          await _size();
        case '/limits':
          await _limits();
        case '/swap':
          await _swap();
        default:
          throw ArgumentError('Unknown phase ${phase.path}');
      }
      await backend.unload();
      emit('complete', {'passed': passed});
    } catch (error, stack) {
      emit('error', {'message': '$error', 'stack': '$stack'});
    }
  }

  Future<void> load({
    required bool residency,
    int? contextTokens,
    bool skipMemoryCheck = false,
    Map<SlmRole, RoleAdapter> adapters = const {},
  }) async {
    backend = AndroidResidencyBackend(
      inner: AndroidSlmBackend(adapters: adapters),
    );
    final timer = Stopwatch()..start();
    await _channel.invokeMethod<void>('load', {
      'residency': residency,
      'contextTokens': ?contextTokens,
      'skipMemoryCheck': skipMemoryCheck,
      'adapters': {
        for (final MapEntry(key: role, value: adapter) in adapters.entries)
          role.name: {'sha256': adapter.sha256, 'scale': adapter.scale},
      },
    });
    timer.stop();
    await backend.refreshCapabilities();
    await _channel.invokeMethod<void>('checkpointTestEnable');
    await _channel.invokeMethod<void>('checkpointTestClear');
    final caps = backend.residencyCapabilities;
    emit('loaded', {
      'ms': timer.elapsedMilliseconds,
      'contextTokens': caps.contextTokens,
      'sequences': caps.sequenceCapacity,
      'limitation': caps.unsupportedReason,
      'adapterBytes': caps.adapterBytes,
    });
  }

  /// A request whose fixed prefix has at least [tokens] tokens, by at most one
  /// sentence more.
  Future<(SlmRequest, SlmPreparedPrompt)> filler(
    SlmRole role,
    int tokens, {
    String topic = 'shelf',
    int output = 32,
    String input = 'Describe the next item in the list in plain words.',
  }) async {
    SlmRequest request(int sentences) {
      final text = [
        for (var i = 0; i < sentences; i++)
          'Item $i on the $topic is a plain box with label ${i * 37 % 101}.',
      ].join(' ');
      return SlmRequest(
        role: role,
        instructions: text,
        fixedInstructionPrefix: text,
        input: input,
        maxOutputTokens: output,
      );
    }

    var low = 1, high = tokens;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      final prompt = await backend.prepare(request(middle), cancellation);
      if (prompt.fixedPrefixTokens.length < tokens) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final chosen = request(low);
    return (chosen, await backend.prepare(chosen, cancellation));
  }

  Future<SlmGeneration> generate(
    (SlmRequest, SlmPreparedPrompt) call,
    String path, {
    bool persist = false,
  }) async {
    try {
      return await AndroidSlmBackend(adapters: _adapters).generateAt(
        call.$1,
        call.$2,
        cancellation,
        path: path,
        persist: persist,
      );
    } finally {
      await backend.resetSequence();
    }
  }

  Map<SlmRole, RoleAdapter> _adapters = const {};

  void timing(String what, SlmRole role, int rep, SlmGeneration g, int prompt) {
    final decode = g.decode!.inMicroseconds;
    emit('timing', {
      'what': what,
      'role': role.name,
      'rep': rep,
      'path': g.checkpointPath,
      'promptTokens': prompt,
      'reused': g.reusedPromptTokens,
      'cacheUs': g.checkpointTime!.inMicroseconds,
      'prefillUs': g.prefill!.inMicroseconds,
      'outputTokens': g.outputTokens,
      'decodeUsPerToken': g.outputTokens < 2
          ? null
          : decode ~/ (g.outputTokens - 1),
    });
  }

  Future<int> checkpointBytes(SlmRole role) async => File(
    '${(await getTemporaryDirectory()).path}/role-checkpoint-test/'
    '${role.name}.state',
  ).length();

  /// Runs [work] while sampling the process memory; reports the highest PSS.
  Future<T> sampled<T>(String stage, Future<T> Function() work) async {
    var peak = 0, anonymous = 0, samples = 0;
    var done = false;
    Future<void> sampler() async {
      while (!done) {
        final sample = (await backend.sampleProcessMemory())!;
        samples++;
        if (sample.pssKiB! > peak) peak = sample.pssKiB!;
        if (sample.anonymousKiB! > anonymous) anonymous = sample.anonymousKiB!;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }

    final sampling = sampler();
    try {
      return await work();
    } finally {
      done = true;
      await sampling;
      final last = (await backend.sampleProcessMemory())!;
      emit('memory', {
        'stage': stage,
        'peakPssKiB': peak > last.pssKiB! ? peak : last.pssKiB,
        'peakAnonymousKiB': anonymous,
        'endPssKiB': last.pssKiB,
        'rssHighWaterKiB': last.rssHighWaterKiB,
        'samples': samples,
      });
    }
  }

  Future<void> _size() async {
    final context = int.parse(phase.queryParameters['ctx']!);
    final resident = phase.queryParameters['seq'] != '1';
    final reps = int.parse(phase.queryParameters['reps'] ?? '5');
    await sampled('before_load', () async {});
    await sampled(
      'load',
      () => load(residency: resident, contextTokens: context),
    );
    final calls = <SlmRole, (SlmRequest, SlmPreparedPrompt)>{
      for (final MapEntry(key: role, value: tokens) in _lengths.entries)
        role: await filler(role, tokens, topic: role.name),
    };
    final reference = <SlmRole, String>{};
    await sampled('one_role_at_a_time', () async {
      for (final MapEntry(key: role, value: call) in calls.entries) {
        final length = call.$2.tokenIds.length;
        for (var rep = 0; rep < reps; rep++) {
          await _channel.invokeMethod<void>('checkpointTestClear');
          final full = await generate(call, 'prefill');
          timing('full', role, rep, full, length);
          reference[role] ??= full.output;
          final created = await generate(call, 'prefill', persist: true);
          timing('create', role, rep, created, length);
          final restored = await generate(call, 'restore');
          timing('restore', role, rep, restored, length);
          check(
            'same_output_${role.name}_$rep',
            {
                      full.output,
                      created.output,
                      restored.output,
                      reference[role],
                    }.length ==
                    1 &&
                restored.checkpointPath == 'restored',
          );
        }
        emit('checkpoint', {
          'role': role.name,
          'prefixTokens': call.$2.fixedPrefixTokens.length,
          'bytes': await checkpointBytes(role),
        });
      }
    });
    if (!resident) return;
    await _channel.invokeMethod<void>('checkpointTestClear');
    await sampled('three_roles_resident', () async {
      for (final MapEntry(key: role, value: call) in calls.entries) {
        final timer = Stopwatch()..start();
        final kept = await backend.retainRole(
          role,
          KvRoleCheckpoint(
            role: role,
            compatibilityIdentity: backend.compatibilityIdentityFor(role),
            tokenIds: call.$2.fixedPrefixTokens,
          ),
        );
        emit('retain', {
          'role': role.name,
          'kept': kept,
          'ms': timer.elapsedMilliseconds,
        });
      }
      emit('resident', {
        'roles': [for (final role in backend.residentRoles) role.name],
      });
      for (var rep = 0; rep < reps; rep++) {
        for (final MapEntry(key: role, value: call) in calls.entries) {
          final hot = await generate(call, 'resident');
          timing('resident', role, rep, hot, call.$2.tokenIds.length);
          check(
            'resident_output_${role.name}_$rep',
            hot.output == reference[role],
            {'path': hot.checkpointPath},
          );
        }
      }
    });
    await sampled('after_release', () async {
      for (final role in calls.keys) {
        await backend.releaseRole(role);
      }
    });
  }

  Future<int> _lastPosition(int sequence) async => (await _channel
      .invokeMethod<Int32List>('multiPositions', {'sequence': sequence}))![1];

  Future<void> _limits() async {
    await load(residency: true);
    check('resident_context', backend.contextTokens == 5120);

    // The three largest prompts that fit the limit, resident together.
    const largest = 1360;
    final kept = <SlmRole, (SlmRequest, SlmPreparedPrompt)>{};
    for (final role in SlmRole.values) {
      final call = await filler(role, largest - 20, topic: role.name);
      kept[role] = call;
      final retained = await backend.retainRole(
        role,
        KvRoleCheckpoint(
          role: role,
          compatibilityIdentity: backend.compatibilityIdentityFor(role),
          tokenIds: call.$2.fixedPrefixTokens,
        ),
      );
      check('retains_${role.name}', retained, {
        'tokens': call.$2.fixedPrefixTokens.length,
      });
    }
    // Together with a full second copy of one prompt these would not fit, so a
    // correct run proves that the working sequence shares the resident cells.
    final resident = [
      for (final call in kept.values) call.$2.fixedPrefixTokens.length,
    ].reduce((a, b) => a + b);
    final judge = kept[SlmRole.judge]!;
    final shared = await generate(judge, 'resident');
    check(
      'shares_cells',
      shared.checkpointPath == 'resident' &&
          resident + judge.$2.tokenIds.length > backend.contextTokens,
      {
        'residentTokens': resident,
        'unsharedTotal': resident + judge.$2.tokenIds.length,
        'contextTokens': backend.contextTokens,
        'outputTokens': shared.outputTokens,
      },
    );
    // The same call by full prefill needs that second copy and must fail.
    try {
      await generate(judge, 'prefill');
      check('unshared_copy_does_not_fit', false);
    } on PlatformException catch (error) {
      check('unshared_copy_does_not_fit', true, {'message': error.message});
    }
    check(
      'sources_survive_the_failure',
      [
        for (final MapEntry(key: role, value: call) in kept.entries)
          await _lastPosition(_sequences[role]!) ==
              call.$2.fixedPrefixTokens.length - 1,
      ].every((ok) => ok),
    );
    final after = await generate(judge, 'resident');
    check('works_after_the_failure', after.output == shared.output);
    for (final role in SlmRole.values) {
      await backend.releaseRole(role);
    }

    // Around the limit of one prompt.
    for (final (tokens, fits) in [(1350, true), (1400, false)]) {
      final call = await filler(SlmRole.planner, tokens);
      final length = call.$2.fixedPrefixTokens.length;
      for (final cached in ['create', 'retain']) {
        await _channel.invokeMethod<void>('checkpointTestClear');
        String? message;
        try {
          if (cached == 'create') {
            final made = await generate(call, 'prefill', persist: true);
            if (made.checkpointPath != 'created') message = 'not created';
          } else {
            await backend.retainRole(
              SlmRole.planner,
              KvRoleCheckpoint(
                role: SlmRole.planner,
                compatibilityIdentity: backend.compatibilityIdentityFor(
                  SlmRole.planner,
                ),
                tokenIds: call.$2.fixedPrefixTokens,
              ),
            );
            await backend.releaseRole(SlmRole.planner);
          }
        } on PlatformException catch (error) {
          message = error.message;
        }
        check(
          'limit_${cached}_$length',
          fits
              ? message == null
              : message?.contains('too long to cache') == true,
          {'message': message},
        );
        final stored = await backend.persistedCheckpoint(SlmRole.planner);
        check(
          'stored_${cached}_$length',
          (stored != null) == (fits && cached == 'create'),
          {if (stored != null) 'bytes': await checkpointBytes(SlmRole.planner)},
        );
      }
      final plain = await generate(call, 'prefill');
      check('full_prefill_still_runs_$length', plain.outputTokens > 0);
    }
    await _channel.invokeMethod<void>('checkpointTestClear');

    // A context the phone has no room for, refused before allocating.
    await load(residency: true, contextTokens: 40000);
    check(
      'low_memory_falls_back',
      backend.contextTokens == 2048 &&
          backend.residencyCapabilities.residencyBlocker ==
              'low_memory_for_resident_context',
    );
    // The same past the check: the allocation itself fails.
    await load(residency: true, contextTokens: 1 << 22, skipMemoryCheck: true);
    check(
      'failed_allocation_falls_back',
      backend.contextTokens == 2048 &&
          backend.residencyCapabilities.residencyBlocker ==
              'resident_context_allocation_failed',
    );
    final small = await filler(SlmRole.planner, 200);
    final works = await generate(small, 'prefill');
    check('fallback_context_works', works.outputTokens > 0);
  }

  Future<void> _swap() async {
    final second = SlmRole.values.byName(phase.queryParameters['second']!);
    final adapterA = RoleAdapter(sha256: phase.queryParameters['a']!);
    final adapterB = RoleAdapter(sha256: phase.queryParameters['b']!);
    final both = {SlmRole.planner: adapterA, second: adapterB};
    final bare = SlmRole.values.firstWhere((role) => !both.containsKey(role));
    final roles = [SlmRole.planner, second, bare];

    Future<void> start(Map<SlmRole, RoleAdapter> adapters) async {
      _adapters = adapters;
      await load(residency: true, adapters: adapters);
    }

    // The same prompt for every role, so only the adapter can differ.
    Future<Map<SlmRole, (SlmRequest, SlmPreparedPrompt)>> prompts() async => {
      for (final role in roles) role: await filler(role, 1000, output: 24),
    };

    // Reference: each role alone, straight after loading the model.
    final fresh = <SlmRole, String>{};
    for (final role in roles) {
      await start(both);
      final calls = await prompts();
      fresh[role] = (await generate(calls[role]!, 'prefill')).output;
    }
    check('adapters_change_the_output', fresh.values.toSet().length == 3, {
      'distinct': fresh.values.toSet().length,
    });

    await start(both);
    final calls = await prompts();
    final identities = {
      for (final role in roles) backend.compatibilityIdentityFor(role),
    };
    check('identities_differ', identities.length == 3);
    for (final role in roles) {
      final created = await generate(calls[role]!, 'prefill', persist: true);
      check('create_${role.name}', created.output == fresh[role], {
        'path': created.checkpointPath,
      });
      final checkpoint = KvRoleCheckpoint(
        role: role,
        compatibilityIdentity: backend.compatibilityIdentityFor(role),
        tokenIds: calls[role]!.$2.fixedPrefixTokens,
      );
      check('retain_${role.name}', await backend.retainRole(role, checkpoint));
    }
    final planner = roles[0], other = roles[1];
    final order = [
      planner,
      other,
      planner,
      bare,
      other,
      planner,
      bare,
      planner,
    ];
    for (final path in ['restore', 'resident']) {
      for (final (i, role) in order.indexed) {
        final result = await generate(calls[role]!, path);
        check(
          '${path}_${i}_${role.name}',
          result.output == fresh[role] &&
              result.checkpointPath ==
                  (path == 'restore' ? 'restored' : 'resident'),
          {'path': result.checkpointPath},
        );
      }
    }
    // The three resident prompts occupy most cells, so release them first.
    for (final role in roles) {
      await backend.releaseRole(role);
    }
    for (final (i, role) in order.indexed) {
      final result = await generate(calls[role]!, 'prefill');
      check('prefill_${i}_${role.name}', result.output == fresh[role]);
    }

    // Swap cost: the first small decode after a change of adapter, against
    // the same decode with no change. It includes setting the adapter.
    final short = {
      for (final role in roles)
        role: await filler(role, 24, output: 1, input: 'Go on.'),
    };
    Future<int> decodeAfter(SlmRole before, SlmRole role) async {
      await generate(short[before]!, 'prefill');
      final result = await generate(short[role]!, 'prefill');
      return result.checkpointTime!.inMicroseconds +
          result.prefill!.inMicroseconds;
    }

    for (var rep = 0; rep < 20; rep++) {
      for (final (before, role) in [
        (planner, planner),
        (other, planner),
        (other, other),
        (planner, other),
        (bare, bare),
        (planner, bare),
      ]) {
        emit('swap', {
          'role': role.name,
          'swapped': before != role,
          'rep': rep,
          'us': await decodeAfter(before, role),
        });
      }
    }

    // Another adapter for the second role: its old state must not be used.
    // The files keep their checkpoints because this load does not clear them.
    final secondCheckpoint = File(
      '${(await getTemporaryDirectory()).path}/role-checkpoint-test/'
      '${other.name}.state',
    );
    check('old_state_is_still_stored', await secondCheckpoint.exists());
    _adapters = {planner: adapterA};
    backend = AndroidResidencyBackend(
      inner: AndroidSlmBackend(adapters: _adapters),
    );
    await _channel.invokeMethod<void>('load', {
      'residency': true,
      'adapters': {
        planner.name: {'sha256': adapterA.sha256, 'scale': 1.0},
      },
    });
    await backend.refreshCapabilities();
    check(
      'state_of_another_adapter_is_not_offered',
      await backend.persistedCheckpoint(other) == null &&
          await backend.persistedCheckpoint(planner) != null,
    );
    final refused = await generate(calls[other]!, 'restore');
    check(
      'state_of_another_adapter_is_not_restored',
      refused.checkpointPath == 'incompatible' &&
          refused.reusedPromptTokens == 0 &&
          refused.output == fresh[bare],
      {'path': refused.checkpointPath},
    );
    // Asking for an adapter that is not loaded for the role fails the call.
    _adapters = both;
    try {
      await generate(calls[other]!, 'prefill');
      check('missing_adapter_fails', false);
    } on PlatformException catch (error) {
      check('missing_adapter_fails', true, {'message': error.message});
    }
    await _channel.invokeMethod<void>('checkpointTestClear');
  }
}
