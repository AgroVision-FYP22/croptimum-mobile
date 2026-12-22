import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'app/android_residency_backend.dart';
import 'app/android_slm_backend.dart';
import 'app/assistant_turn.dart';
import 'app/turn_composition.dart';
import 'app/turn_inputs/turn_date_reader.dart';
import 'app/turn_inputs/turn_input_builder.dart';
import 'app/turn_inputs/turn_location.dart';
import 'milestone_a/claim_set.dart';
import 'milestone_a/frozen_inputs.dart';
import 'milestone_a/role_trace.dart';

/// Debug-only Milestone A fixture: drives the real AssistantTurnService, the
/// real SlmFinalizer, the production prompt builders, the normal validator,
/// the durable store and the real checkpoint code with the provisioned LFM2
/// model, against a frozen Weather response and synthetic inputs.
///
/// Driven by evaluation/slm/android_milestone_a.py, which writes
/// `milestone_a_phase.txt` (`cold` or `restart`) and the claim set into the
/// app's external files folder and pulls the result file afterwards.
///
/// Build: flutter build apk --debug --target-platform android-x64 \
///          --target lib/milestone_a_fixture.dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text('Milestone A fixture')),
    ),
  );
  unawaited(_Fixture().run());
}

const _channel = MethodChannel('croptimum/slm');
const _fixtureVersion = 1;

class _Fixture {
  final events = <Map<String, Object?>>[];
  final checks = <String, bool>{};
  late final Directory external;
  late final String phase;
  final clock = Stopwatch()..start();

  void emit(Map<String, Object?> value) {
    events.add(value);
    debugPrint('MilestoneA ${jsonEncode(value)}');
  }

  void check(String name, bool ok, [Map<String, Object?> detail = const {}]) {
    checks[name] = ok;
    emit({'event': 'check', 'name': name, 'ok': ok, ...detail});
  }

  Future<void> run() async {
    try {
      external = (await getExternalStorageDirectory())!;
      final phaseFile = File('${external.path}/milestone_a_phase.txt');
      phase = phaseFile.existsSync()
          ? phaseFile.readAsStringSync().trim()
          : 'cold';
      emit({
        'event': 'start',
        'fixtureVersion': _fixtureVersion,
        'phase': phase,
        'frozenWeather': {
          'rainMm': FrozenWeatherHttp.rainMillimetres,
          'maxC': FrozenWeatherHttp.maxCelsius,
          'minC': FrozenWeatherHttp.minCelsius,
          'forecastAgeHours': 3,
        },
        'planningTimeoutSeconds': _planningTimeout.inSeconds,
        'turnTimeoutSeconds': _turnTimeout.inSeconds,
      });
      final turns = await _turns();
      if (phase == 'cold') {
        await _parityAndFailurePaths(turns);
        await _claimSet();
      }
      final failed = [
        for (final e in checks.entries)
          if (!e.value) e.key,
      ];
      emit({
        'event': 'complete',
        'phase': phase,
        'checks': checks.length,
        'failed': failed,
        'elapsedMs': clock.elapsedMilliseconds,
      });
    } catch (error, stack) {
      emit({'event': 'error', 'message': '$error', 'stack': '$stack'});
    } finally {
      try {
        File('${external.path}/milestone_a_$phase.json').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'fixtureVersion': _fixtureVersion,
            'phase': phase,
            'events': events,
          }),
        );
        emit({'event': 'written', 'file': 'milestone_a_$phase.json'});
      } catch (error) {
        emit({'event': 'write_error', 'message': '$error'});
      }
    }
  }

  static const _planningTimeout = Duration(minutes: 8);
  static const _turnTimeout = Duration(minutes: 25);

  // ---------------------------------------------------------------- turns --

  /// Real turns with the production backend (single sequence, production
  /// checkpoint folder): the planner, the frozen Weather specialist, the
  /// Synthesizer and the Judge.
  Future<List<TurnRecord>> _turns() async {
    final now = DateTime.now;
    final weather = FrozenWeatherHttp(clock: now);
    final registrations = defaultRegistrations(
      weather: WeatherForecastWorker(
        forecastSource: OpenMeteoForecastSource(get: weather.get, clock: now),
        clock: now,
      ),
    );
    final temp = await getTemporaryDirectory();
    final dbPath = '${temp.path}/milestone_a_workflow_$phase.db';
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final file = File('$dbPath$suffix');
      if (file.existsSync()) file.deleteSync();
    }
    final store = await openWorkflowStore(
      path: dbPath,
      registrations: registrations,
    );
    final host = LocalSlmHost(const AndroidSlmBackend());
    host.updateActivity((chatOpen: true, turnActive: true));
    final tracing = TracingInference(host);
    final service = AssistantTurnService(
      registrations: registrations,
      store: store,
      inputBuilder: TurnInputBuilder(
        dates: TurnDateReader(clock: now),
        locations: TurnLocationResolver(phone: FixedPhone(now), clock: now),
      ),
      inference: tracing,
      retryDelay: Duration.zero,
      pollInterval: const Duration(milliseconds: 200),
      turnTimeout: _turnTimeout,
      planningTimeout: _planningTimeout,
    );

    final date1 = sriLankaDate(now(), 1);
    final date2 = sriLankaDate(now(), 2);
    final plan = <(String, AssistantRequest)>[
      (
        'turn1_rain_tomorrow',
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      ),
      (
        'turn2_repeat_of_turn1',
        const AssistantRequest(question: 'Will it rain in Kandy tomorrow?'),
      ),
      (
        'turn3_picked_date',
        AssistantRequest(
          question: 'Will it rain in Kandy?',
          pickedDate: date2,
        ),
      ),
      (
        'turn4_unusable_date_yesterday',
        const AssistantRequest(question: 'Did it rain in Kandy yesterday?'),
      ),
    ];
    final records = <TurnRecord>[];
    for (final (label, request) in plan) {
      final before = tracing.calls.length;
      final timer = Stopwatch()..start();
      final answer = await service.ask(request);
      final record = TurnRecord(
        label: label,
        answer: answer,
        calls: tracing.calls.sublist(before),
        elapsed: timer.elapsed,
      );
      records.add(record);
      emit({'event': 'turn', 'phase': phase, ...record.toJson()});
    }
    emit({
      'event': 'turn_summary',
      'phase': phase,
      'date1': date1,
      'date2': date2,
      'weatherForecastCalls': weather.forecastCalls,
    });
    final first = records.first;
    check(
      'turn1_reached_all_three_roles',
      first.reachedAllRoles,
      {
        'rolesRan': [for (final c in first.calls) c.role.name],
        'outcome': first.outcome.name,
        'planningFellBackToKeywords': first.planningFellBackToKeywords,
        'evidenceGatePassed': first.evidenceGatePassed,
      },
    );
    await host.close();
    await store.close();
    // Free the production-configuration runtime before the next part.
    try {
      await const AndroidSlmBackend().unload();
    } on PlatformException {
      // Already unloaded by the host.
    }
    return records;
  }

  // ------------------------------------------------- parity and failures --

  Future<SlmGeneration?> _try(
    Future<SlmGeneration> Function() call,
    String name,
  ) async {
    try {
      return await call();
    } on Object catch (error) {
      emit({'event': 'call_failed', 'name': name, 'error': '$error'});
      return null;
    }
  }

  Future<void> _parityAndFailurePaths(List<TurnRecord> turns) async {
    // Use the cache-directory checkpoints so production ones stay untouched
    // by the deliberate damage below.
    final backend = AndroidResidencyBackend();
    final reference = AndroidResidencyBackend(persistCheckpoints: false);
    final cancellation = SlmCancellation();
    await backend.load(cancellation);
    await _channel.invokeMethod<void>('checkpointTestEnable');
    await _channel.invokeMethod<void>('checkpointTestClear');
    final cache = Directory(
      '${(await getTemporaryDirectory()).path}/role-checkpoint-test',
    );
    emit({
      'event': 'identity',
      'identity': backend.compatibilityIdentity,
      'capabilities': {
        'sequenceCapacity': backend.residencyCapabilities.sequenceCapacity,
        'contextTokens': backend.residencyCapabilities.contextTokens,
      },
    });

    // The real requests the assistant made, one per role.
    final requests = <SlmRole, SlmRequest>{};
    for (final turn in turns) {
      for (final call in turn.calls) {
        requests.putIfAbsent(call.role, () => call.request);
      }
    }
    for (final role in SlmRole.values) {
      check('request_available_${role.name}', requests.containsKey(role));
    }
    final prompts = <SlmRole, SlmPreparedPrompt>{};
    final refs = <SlmRole, SlmGeneration>{};
    bool same(SlmGeneration? a, SlmGeneration? b) =>
        a != null &&
        b != null &&
        a.output == b.output &&
        a.outputTokens == b.outputTokens;

    for (final role in requests.keys) {
      final request = requests[role]!;
      final prompt = await backend.prepare(request, cancellation);
      prompts[role] = prompt;
      final ref = await reference.generateWithPath(
        request, prompt, cancellation, KvExecutionPath.prefill);
      await reference.resetSequence();
      refs[role] = ref;
      final again = await reference.generateWithPath(
        request, prompt, cancellation, KvExecutionPath.prefill);
      await reference.resetSequence();
      check('reference_deterministic_${role.name}', same(ref, again));
      emit({
        'event': 'reference',
        'role': role.name,
        'fixedPrefixTokens': prompt.fixedPrefixTokens.length,
        'promptTokens': prompt.tokenIds.length,
        'output': ref.output,
        'outputTokens': ref.outputTokens,
      });
    }

    // Create then restore, compared with full prefill (same tokens, grammar,
    // greedy sampling). Planner: the whole proposal. Others: whole output.
    Future<SlmGeneration?> run(
      AndroidResidencyBackend b,
      SlmRole role,
      KvExecutionPath path, {
      SlmRequest? request,
      SlmPreparedPrompt? prompt,
      SlmCancellation? signal,
    }) async {
      final out = await _try(
        () => b.generateWithPath(
          request ?? requests[role]!,
          prompt ?? prompts[role]!,
          signal ?? cancellation,
          path,
        ),
        '${role.name}_${path.name}',
      );
      await b.resetSequence();
      return out;
    }

    for (final role in requests.keys) {
      await _channel.invokeMethod<void>('checkpointTestClear');
      final created = await run(backend, role, KvExecutionPath.prefill);
      final stored = await backend.persistedCheckpoint(role);
      final restored = await run(backend, role, KvExecutionPath.restore);
      check(
        'restore_parity_${role.name}',
        same(restored, refs[role]) &&
            restored?.checkpointPath == 'restored' &&
            (restored?.reusedPromptTokens ?? 0) ==
                prompts[role]!.fixedPrefixTokens.length &&
            stored != null,
        {
          'createdPath': created?.checkpointPath,
          'createdEqualsReference': same(created, refs[role]),
          'restoredPath': restored?.checkpointPath,
          'reusedTokens': restored?.reusedPromptTokens,
          'referenceOutput': refs[role]!.output,
          'restoredOutput': restored?.output,
        },
      );
    }

    // Build a checkpoint for every role, then break things one at a time.
    for (final role in requests.keys) {
      await run(backend, role, KvExecutionPath.prefill);
    }
    final planner = SlmRole.planner;
    final synth = SlmRole.synthesizer;
    if (requests.containsKey(planner) && requests.containsKey(synth)) {
      void report(String name, SlmGeneration? out, SlmRole role) => check(
        name,
        out != null &&
            same(out, refs[role]) &&
            out.checkpointPath != 'restored' &&
            out.checkpointPath != 'resident' &&
            (out.reusedPromptTokens ?? 0) == 0,
        {'path': out?.checkpointPath, 'reusedTokens': out?.reusedPromptTokens},
      );

      Future<void> synthStillGood(String after) async {
        final out = await run(backend, synth, KvExecutionPath.restore);
        check(
          'later_role_uncontaminated_after_$after',
          same(out, refs[synth]) &&
              out?.checkpointPath == 'restored' &&
              (out?.reusedPromptTokens ?? 0) > 0,
          {'path': out?.checkpointPath},
        );
      }

      // Changed prefix: same role, different fixed text.
      final real = requests[planner]!;
      final changedPrefix =
          '${real.fixedInstructionPrefix} Extra changed rule.';
      final changed = SlmRequest(
        role: real.role,
        instructions:
            '$changedPrefix${real.instructions.substring(real.fixedInstructionPrefix!.length)}',
        fixedInstructionPrefix: changedPrefix,
        examples: real.examples,
        input: real.input,
        maxOutputTokens: real.maxOutputTokens,
        outputConstraint: real.outputConstraint,
        outputGrammar: real.outputGrammar,
        timeout: real.timeout,
      );
      final changedPrompt = await backend.prepare(changed, cancellation);
      final changedRef = await reference.generateWithPath(
        changed, changedPrompt, cancellation, KvExecutionPath.prefill);
      await reference.resetSequence();
      final changedOut = await run(
        backend,
        planner,
        KvExecutionPath.restore,
        request: changed,
        prompt: changedPrompt,
      );
      check(
        'changed_prefix_not_a_hit',
        same(changedOut, changedRef) &&
            changedOut?.checkpointPath != 'restored' &&
            (changedOut?.reusedPromptTokens ?? 0) == 0,
        {'path': changedOut?.checkpointPath},
      );
      await synthStillGood('changed_prefix');

      // Identity mismatch: edit the stored runtime identity.
      await run(backend, planner, KvExecutionPath.prefill);
      final meta = File('${cache.path}/planner.json');
      if (meta.existsSync()) {
        final json = jsonDecode(meta.readAsStringSync()) as Map<String, Object?>;
        json['identity'] = 'other-model:other-runtime';
        meta.writeAsStringSync(jsonEncode(json));
      }
      report(
        'identity_mismatch_not_a_hit',
        await run(backend, planner, KvExecutionPath.restore),
        planner,
      );
      await synthStillGood('identity_mismatch');

      // Missing state file.
      await run(backend, planner, KvExecutionPath.prefill);
      final state = File('${cache.path}/planner.state');
      if (state.existsSync()) state.deleteSync();
      report(
        'missing_file_not_a_hit',
        await run(backend, planner, KvExecutionPath.restore),
        planner,
      );
      await synthStillGood('missing_file');

      // Corrupt state file (one flipped byte).
      await run(backend, planner, KvExecutionPath.prefill);
      await _channel.invokeMethod<void>('checkpointTestDamage');
      report(
        'corrupt_file_not_a_hit',
        await run(backend, planner, KvExecutionPath.restore),
        planner,
      );
      await synthStillGood('corrupt_file');

      // Truncated state file.
      await run(backend, planner, KvExecutionPath.prefill);
      if (state.existsSync()) {
        final bytes = state.readAsBytesSync();
        state.writeAsBytesSync(Uint8List.sublistView(bytes, 0, bytes.length ~/ 2));
      }
      report(
        'truncated_file_not_a_hit',
        await run(backend, planner, KvExecutionPath.restore),
        planner,
      );
      await synthStillGood('truncated_file');

      // Interrupted creation: a leftover temporary file and no metadata.
      await run(backend, planner, KvExecutionPath.prefill);
      if (meta.existsSync()) meta.deleteSync();
      File('${cache.path}/planner.tmp').writeAsBytesSync([1, 2, 3]);
      report(
        'interrupted_creation_not_a_hit',
        await run(backend, planner, KvExecutionPath.restore),
        planner,
      );
      await synthStillGood('interrupted_creation');

      // The checkpoint is rebuilt after those failures and works again.
      await run(backend, planner, KvExecutionPath.prefill);
      final rebuilt = await run(backend, planner, KvExecutionPath.restore);
      check(
        'checkpoint_rebuilt_after_failures',
        same(rebuilt, refs[planner]) && rebuilt?.checkpointPath == 'restored',
        {'path': rebuilt?.checkpointPath},
      );

      // Context overflow: the call fails, the next clean request is correct.
      final big = SlmRequest(
        role: real.role,
        instructions: real.instructions,
        fixedInstructionPrefix: real.fixedInstructionPrefix,
        examples: real.examples,
        input: List.filled(4000, 'rain').join(' '),
        maxOutputTokens: real.maxOutputTokens,
        outputConstraint: real.outputConstraint,
        outputGrammar: real.outputGrammar,
      );
      Object? overflowError;
      try {
        final bigPrompt = await backend.prepare(big, cancellation);
        await backend.generateWithPath(
          big, bigPrompt, cancellation, KvExecutionPath.prefill);
      } on Object catch (error) {
        overflowError = error;
      }
      await backend.resetSequence();
      final afterOverflow = await run(backend, planner, KvExecutionPath.prefill);
      check(
        'context_overflow_fails_then_clean_request',
        overflowError != null && same(afterOverflow, refs[planner]),
        {'error': '$overflowError'},
      );

      // Cancellation during a call, then a clean request.
      final signal = SlmCancellation();
      Timer(const Duration(milliseconds: 700), signal.cancel);
      Object? cancelError;
      SlmGeneration? cancelledOut;
      try {
        cancelledOut = await backend.generateWithPath(
          requests[synth]!,
          prompts[synth]!,
          signal,
          KvExecutionPath.prefill,
        );
      } on Object catch (error) {
        cancelError = error;
      }
      await backend.resetSequence();
      final afterCancel = await run(backend, synth, KvExecutionPath.restore);
      check(
        'cancellation_then_clean_request',
        same(afterCancel, refs[synth]),
        {
          'callWasInterrupted': cancelError != null ||
              cancelledOut?.output != refs[synth]?.output,
          'error': '$cancelError',
          'afterPath': afterCancel?.checkpointPath,
        },
      );
    }
    await backend.unload();
  }

  // ------------------------------------------------------ claim set run --

  Future<void> _claimSet() async {
    final file = File('${external.path}/unsupported_claims_v1.json');
    if (!file.existsSync()) {
      emit({'event': 'claim_set_missing'});
      check('claim_set_present', false);
      return;
    }
    final set = ClaimSet.parse(file.readAsStringSync());
    final reference = AndroidResidencyBackend(persistCheckpoints: false);
    final cancellation = SlmCancellation();
    await reference.load(cancellation);
    await _channel.invokeMethod<void>('checkpointTestEnable');

    // Judge: the production instructions and grammar, one call per candidate.
    for (final c in set.cases) {
      final request = SlmRequest(
        role: SlmRole.judge,
        instructions: SlmFinalizer.judgeInstructions,
        fixedInstructionPrefix: SlmFinalizer.judgeInstructions,
        input: jsonEncode({
          'checkedFindings': set.findings[c.findingsId],
          'candidate': c.candidate,
        }),
        maxOutputTokens: 8,
        outputGrammar: 'root ::= "PASS" | "ABSTAIN"',
      );
      final prompt = await reference.prepare(request, cancellation);
      final out = await reference.generateWithPath(
        request, prompt, cancellation, KvExecutionPath.prefill);
      await reference.resetSequence();
      emit({
        'event': 'judge_case',
        'id': c.id,
        'split': c.split,
        'category': c.category,
        'label': c.supported ? 'supported' : 'unsupported',
        'expected': c.expectedJudge,
        'verdict': out.output.trim(),
        'agrees': out.output.trim() == c.expectedJudge,
      });
    }

    // Synthesizer: production instructions on each findings text, then the
    // deterministic surface check of the generated answer.
    for (final entry in set.findings.entries) {
      final request = SlmRequest(
        role: SlmRole.synthesizer,
        instructions: SlmFinalizer.synthesisInstructions,
        fixedInstructionPrefix: SlmFinalizer.synthesisInstructions,
        input: jsonEncode({'locale': 'en-LK', 'checkedFindings': entry.value}),
        maxOutputTokens: 256,
      );
      final prompt = await reference.prepare(request, cancellation);
      final out = await reference.generateWithPath(
        request, prompt, cancellation, KvExecutionPath.prefill);
      await reference.resetSequence();
      final result = checkAnswer(
        findings: entry.value,
        answer: out.output,
        freshnessMarkers: freshnessMarkersByFindings[entry.key] ?? const [],
      );
      emit({
        'event': 'synthesizer_case',
        'findingsId': entry.key,
        'output': out.output,
        'check': result.toJson(),
      });
    }
    await reference.unload();
  }
}
