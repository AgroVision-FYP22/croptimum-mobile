import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
// Uses the same prompt builder and grammar as the production Planner.
// ignore: implementation_imports
import 'package:croptimum_orchestration/src/planner/output_grammar.dart';
// ignore: implementation_imports
import 'package:croptimum_orchestration/src/planner/prompts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/android_residency_backend.dart';

/// Debug-only validation of native role residency on a real LFM2 model.
///
/// For each role it compares greedy output of full prefill, a persisted-prefix
/// disk restore and a resident sequence copy, using the production prompts and
/// grammar. It also checks that resident source sequences are unchanged after
/// use and after a cancelled call. Only when every check passes does it write
/// the native verification marker that lets `stateVerified` become true.
///
/// Build: flutter build apk --debug --target lib/kv_residency_validation.dart
void main() => runApp(
  const Directionality(
    textDirection: TextDirection.ltr,
    child: _Validation(),
  ),
);

const _sequenceIds = {
  SlmRole.planner: 1,
  SlmRole.synthesizer: 2,
  SlmRole.judge: 3,
};

class _Case {
  _Case(this.role, this.label, this.request);
  final SlmRole role;
  final String label;
  final SlmRequest request;
}

class _Validation extends StatefulWidget {
  const _Validation();
  @override
  State<_Validation> createState() => _ValidationState();
}

class _ValidationState extends State<_Validation> {
  static const channel = MethodChannel('croptimum/slm');
  String status = 'Validating role residency';
  final checks = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _run();
  }

  PlanningRequest _plan(String question, {required bool datePresent}) {
    final turn = ResolvedTurn(
      turnId: 'validation',
      revision: 1,
      mode: ExecutionMode.mobile,
      coordinator: TurnCoordinator.mobile,
      allowedSites: const {ExecutionSite.local},
      permissions: const ExecutionPermissions(),
      policyVersion: 'validation',
    );
    final catalog = OperationCatalog(
      turnId: turn.turnId,
      revision: turn.revision,
      mode: turn.mode,
      policyVersion: turn.policyVersion,
      version: 1,
      operations: [
        OperationSpec(
          id: const OperationId('weather.forecast'),
          summary: 'Forecast rainfall for a date.',
          inputs: const [
            InputPortSpec(
              name: 'date',
              type: ValueType('Date'),
              required: true,
            ),
          ],
          outputType: const ValueType('Forecast'),
          contractVersion: 1,
        ),
      ],
    );
    return PlanningRequest(
      turn: turn,
      question: question,
      catalog: catalog,
      inputs: [
        PlanningInput(
          name: 'date',
          type: const ValueType('Date'),
          present: datePresent,
        ),
      ],
      locale: 'en-LK',
      deadline: DateTime.now().add(const Duration(minutes: 30)),
      cancellation: Completer<void>().future,
    );
  }

  SlmRequest _planner(PlanningRequest fixture) {
    final prompt = const PlannerPromptBuilder().build(fixture);
    return SlmRequest(
      role: SlmRole.planner,
      instructions: prompt.instructions,
      fixedInstructionPrefix: PlannerPromptBuilder.fixedInstructions,
      input: prompt.input,
      maxOutputTokens: 128,
      outputConstraint: 'json',
      outputGrammar: plannerOutputGrammar(fixture),
      timeout: const Duration(minutes: 10),
    );
  }

  SlmRequest _synth(String findings) => SlmRequest(
    role: SlmRole.synthesizer,
    instructions: SlmFinalizer.synthesisInstructions,
    fixedInstructionPrefix: SlmFinalizer.synthesisInstructions,
    input: jsonEncode({'locale': 'en-LK', 'checkedFindings': findings}),
    maxOutputTokens: 256,
    timeout: const Duration(minutes: 10),
  );

  SlmRequest _judge(String findings, String candidate) => SlmRequest(
    role: SlmRole.judge,
    instructions: SlmFinalizer.judgeInstructions,
    fixedInstructionPrefix: SlmFinalizer.judgeInstructions,
    input: jsonEncode({'checkedFindings': findings, 'candidate': candidate}),
    maxOutputTokens: 8,
    outputGrammar: 'root ::= "PASS" | "ABSTAIN"',
    timeout: const Duration(minutes: 10),
  );

  Future<List<int>> _positions(SlmRole role) async => (await channel
      .invokeMethod<Int32List>('multiPositions', {
        'sequence': _sequenceIds[role],
      }))!.toList();

  Future<Map<SlmRole, List<int>>> _allPositions() async => {
    for (final role in _sequenceIds.keys) role: await _positions(role),
  };

  bool _same(Map<SlmRole, List<int>> a, Map<SlmRole, List<int>> b) =>
      a.keys.every((r) => a[r]![0] == b[r]![0] && a[r]![1] == b[r]![1]);

  void _check(String name, bool ok, [Map<String, Object?> detail = const {}]) {
    checks[name] = ok;
    _emit({'event': 'check', 'name': name, 'ok': ok, ...detail});
  }

  Future<void> _run() async {
    try {
      final backend = AndroidResidencyBackend();
      // Reference arm: never creates or reads a checkpoint.
      final reference = AndroidResidencyBackend(persistCheckpoints: false);
      final cancellation = SlmCancellation();
      await backend.load(cancellation);
      _emit({
        'event': 'capabilities',
        'sequenceCapacity': backend.residencyCapabilities.sequenceCapacity,
        'contextTokens': backend.residencyCapabilities.contextTokens,
        'supportsSequenceCopy':
            backend.residencyCapabilities.supportsSequenceCopy,
        'stateVerifiedBefore': backend.residencyCapabilities.stateVerified,
        'identity': backend.compatibilityIdentity,
      });
      // Use the cache-directory checkpoints so production ones stay untouched.
      await channel.invokeMethod<void>('checkpointTestEnable');
      await channel.invokeMethod<void>('checkpointTestClear');
      await backend.refreshCapabilities();

      const findingsA =
          'Forecast rain for 2026-12-19: 3.2 mm. The forecast is dated.';
      const findingsB =
          'Leaf spot on 3 of 20 plants (15 percent). Data is two days old.';
      final cases = <_Case>[
        _Case(
          SlmRole.planner,
          'A',
          _planner(_plan('Will it rain tomorrow?', datePresent: true)),
        ),
        _Case(
          SlmRole.planner,
          'B',
          _planner(_plan('Is rain expected this weekend?', datePresent: false)),
        ),
        _Case(SlmRole.synthesizer, 'A', _synth(findingsA)),
        _Case(SlmRole.synthesizer, 'B', _synth(findingsB)),
        _Case(
          SlmRole.judge,
          'A',
          _judge(findingsA, 'Rain of 3.2 mm is forecast for 2026-12-19.'),
        ),
        _Case(
          SlmRole.judge,
          'B',
          _judge(findingsB, 'No plants are affected and the data is current.'),
        ),
      ];

      final prompts = <_Case, SlmPreparedPrompt>{};
      final refs = <_Case, SlmGeneration>{};
      for (final c in cases) {
        final prompt = await backend.prepare(c.request, cancellation);
        if (prompt.fixedPrefixTokens.isEmpty) {
          throw StateError('No fixed prefix for ${c.role.name}');
        }
        prompts[c] = prompt;
        refs[c] = await reference.generateWithPath(
          c.request,
          prompt,
          cancellation,
          KvExecutionPath.prefill,
        );
        await reference.resetSequence();
        _emit({
          'event': 'reference',
          'role': c.role.name,
          'case': c.label,
          'prefixTokens': prompt.fixedPrefixTokens.length,
          'promptTokens': prompt.tokenIds.length,
          'path': refs[c]!.checkpointPath,
          'output': refs[c]!.output,
          'outputTokens': refs[c]!.outputTokens,
        });
        // The reference itself must be deterministic.
        final again = await reference.generateWithPath(
          c.request,
          prompt,
          cancellation,
          KvExecutionPath.prefill,
        );
        await reference.resetSequence();
        _check(
          'reference_deterministic_${c.role.name}_${c.label}',
          again.output == refs[c]!.output &&
              again.outputTokens == refs[c]!.outputTokens,
        );
      }

      bool equal(SlmGeneration a, SlmGeneration b) =>
          a.output == b.output && a.outputTokens == b.outputTokens;

      // Disk checkpoint arms: create (a prefill that persists), then restore.
      final splitRefs = <_Case, SlmGeneration>{};
      for (final c in cases) {
        final prompt = prompts[c]!;
        // Start from no checkpoint so every case records a created-in-place run
        // (prefix prefilled, then the rest, in the same sequence, no copy).
        await channel.invokeMethod<void>('checkpointTestClear');
        final created = await backend.generateWithPath(
          c.request,
          prompt,
          cancellation,
          KvExecutionPath.prefill,
        );
        await backend.resetSequence();
        splitRefs[c] = created;
        final stored = await backend.persistedCheckpoint(c.role);
        final restored = await backend.generateWithPath(
          c.request,
          prompt,
          cancellation,
          KvExecutionPath.restore,
        );
        await backend.resetSequence();
        _check(
          'restore_parity_${c.role.name}_${c.label}',
          equal(restored, refs[c]!) &&
              restored.checkpointPath == 'restored' &&
              (restored.reusedPromptTokens ?? 0) ==
                  prompt.fixedPrefixTokens.length &&
              stored != null &&
              stored.tokenIds.length == prompt.fixedPrefixTokens.length,
          {
            'createdPath': created.checkpointPath,
            'createdMatches': equal(created, refs[c]!),
            'restoredPath': restored.checkpointPath,
            'reusedTokens': restored.reusedPromptTokens,
            if (!equal(restored, refs[c]!)) ...{
              'referenceOutput': refs[c]!.output,
              'createdOutput': created.output,
              'restoredOutput': restored.output,
            },
          },
        );
      }

      // Resident arm, one role at a time, then all three at once.
      final checkpoints = <SlmRole, KvRoleCheckpoint>{};
      for (final role in _sequenceIds.keys) {
        final first = cases.firstWhere((c) => c.role == role);
        checkpoints[role] = KvRoleCheckpoint(
          role: role,
          compatibilityIdentity: backend.compatibilityIdentityFor(role),
          tokenIds: prompts[first]!.fixedPrefixTokens,
        );
      }
      for (final role in _sequenceIds.keys) {
        final kept = await backend.retainRole(role, checkpoints[role]!);
        final position = await _positions(role);
        _check(
          'retain_${role.name}',
          kept && position[1] == checkpoints[role]!.tokenIds.length - 1,
          {'positions': position},
        );
      }
      final order = [0, 2, 4, 1, 3, 5, 0, 2, 4];
      for (final index in order) {
        final c = cases[index];
        final before = await _allPositions();
        final resident = await backend.generateWithPath(
          c.request,
          prompts[c]!,
          cancellation,
          KvExecutionPath.resident,
        );
        await backend.resetSequence();
        final after = await _allPositions();
        _check(
          'resident_parity_${c.role.name}_${c.label}',
          equal(resident, refs[c]!) &&
              resident.checkpointPath == 'resident' &&
              (resident.reusedPromptTokens ?? 0) ==
                  prompts[c]!.fixedPrefixTokens.length &&
              _same(before, after),
          {
            'path': resident.checkpointPath,
            'sourcesUnchanged': _same(before, after),
            'equalsCreatedInPlace': equal(resident, splitRefs[c]!),
            if (!equal(resident, refs[c]!)) ...{
              'referenceOutput': refs[c]!.output,
              'residentOutput': resident.output,
            },
            'positionsBefore': before.map((k, v) => MapEntry(k.name, v)),
            'positionsAfter': after.map((k, v) => MapEntry(k.name, v)),
          },
        );
      }

      // Cancellation leaves every source valid and the next call correct.
      final longCase = cases[2];
      final beforeCancel = await _allPositions();
      final signal = SlmCancellation();
      Timer(const Duration(milliseconds: 900), signal.cancel);
      var cancelled = false;
      try {
        await backend.generateWithPath(
          longCase.request,
          prompts[longCase]!,
          signal,
          KvExecutionPath.resident,
        );
      } on Object {
        cancelled = true;
      }
      await backend.resetSequence();
      final afterCancel = await _allPositions();
      final recovered = await backend.generateWithPath(
        longCase.request,
        prompts[longCase]!,
        cancellation,
        KvExecutionPath.resident,
      );
      await backend.resetSequence();
      _check(
        'cancel_keeps_sources_valid',
        _same(beforeCancel, afterCancel) &&
            equal(recovered, refs[longCase]!) &&
            recovered.checkpointPath == 'resident',
        {
          'callWasCancelled': cancelled,
          'sourcesUnchanged': _same(beforeCancel, afterCancel),
          'recoveredMatchesReference': equal(recovered, refs[longCase]!),
        },
      );

      // Releasing one role removes only that sequence.
      final memoryBefore = await backend.sampleProcessMemory();
      final beforeRelease = await _allPositions();
      await backend.releaseRole(SlmRole.planner);
      final afterRelease = await _allPositions();
      final memoryAfter = await backend.sampleProcessMemory();
      _check(
        'release_removes_only_that_role',
        afterRelease[SlmRole.planner]![1] == -1 &&
            beforeRelease[SlmRole.synthesizer]![1] ==
                afterRelease[SlmRole.synthesizer]![1] &&
            beforeRelease[SlmRole.judge]![1] == afterRelease[SlmRole.judge]![1],
        {
          'before': beforeRelease.map((k, v) => MapEntry(k.name, v)),
          'after': afterRelease.map((k, v) => MapEntry(k.name, v)),
        },
      );
      _emit({
        'event': 'memory',
        'label': 'emulator-only',
        'phase': 'before_release_planner',
        ..._memory(memoryBefore),
      });
      _emit({
        'event': 'memory',
        'label': 'emulator-only',
        'phase': 'after_release_planner',
        ..._memory(memoryAfter),
      });
      // A released role must fall back, never report a hit.
      final notResident = await backend.generateWithPath(
        cases[0].request,
        prompts[cases[0]]!,
        cancellation,
        KvExecutionPath.resident,
      );
      await backend.resetSequence();
      _check(
        'released_role_falls_back_without_hit',
        equal(notResident, refs[cases[0]]!) &&
            notResident.checkpointPath == 'fallback' &&
            (notResident.reusedPromptTokens ?? 0) == 0,
        {'path': notResident.checkpointPath},
      );

      final passed = checks.values.every((ok) => ok);
      if (passed) {
        await channel.invokeMethod<void>('residencyVerify', {
          'note': 'greedy parity: prefill, restore, resident for 3 roles',
        });
      }
      await backend.refreshCapabilities();
      _emit({
        'event': 'complete',
        'passed': passed,
        'checks': checks.length,
        'failed': [
          for (final e in checks.entries)
            if (!e.value) e.key,
        ],
        'stateVerifiedAfter': backend.residencyCapabilities.stateVerified,
      });
      await backend.unload();
      if (mounted) setState(() => status = 'Validation complete: $passed');
    } catch (error, stack) {
      _emit({'event': 'error', 'message': '$error', 'stack': '$stack'});
      if (mounted) setState(() => status = 'Validation failed');
    }
  }

  Map<String, Object?> _memory(KvMemorySample? s) => {
    'pssKiB': s?.pssKiB,
    'rssKiB': s?.rssKiB,
    'rssHighWaterKiB': s?.rssHighWaterKiB,
    'anonymousKiB': s?.anonymousKiB,
    'fileKiB': s?.fileKiB,
    'swapKiB': s?.swapKiB,
  };

  void _emit(Map<String, Object?> value) =>
      debugPrint('KvResidencyValidation ${jsonEncode(value)}');

  @override
  Widget build(BuildContext context) => Center(child: Text(status));
}
