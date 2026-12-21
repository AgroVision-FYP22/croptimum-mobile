import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
// The probe deliberately exercises the production Planner prompt builder.
// ignore: implementation_imports
import 'package:croptimum_orchestration/src/planner/prompts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

void main() => runApp(
  const Directionality(textDirection: TextDirection.ltr, child: _MultiProbe()),
);

class _Role {
  const _Role(this.name, this.instructions, [this.alternateInstructions]);

  final String name;
  final String instructions;
  final String? alternateInstructions;
}

const _otherRoles = [
  _Role(
    'synthesizer',
    'You compose an agricultural response from supplied specialist findings. '
        'Use only the evidence provided, identify uncertainty and missing data, '
        'and keep the response clear and concise.',
  ),
  _Role(
    'judge',
    'You examine an advisory response against its supporting findings. '
        'Check whether the response follows the evidence, includes relevant '
        'limitations and avoids unsupported claims. Return a concise verdict.',
  ),
];

String _plannerInstructions(bool datePresent) {
  final turn = ResolvedTurn(
    turnId: 'probe',
    revision: 1,
    mode: ExecutionMode.mobile,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local},
    permissions: const ExecutionPermissions(),
    policyVersion: 'probe',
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
          InputPortSpec(name: 'date', type: ValueType('Date'), required: true),
        ],
        outputType: const ValueType('Forecast'),
        contractVersion: 1,
      ),
    ],
  );
  return const PlannerPromptBuilder()
      .build(
        PlanningRequest(
          turn: turn,
          question: 'Synthetic request',
          catalog: catalog,
          inputs: [
            PlanningInput(
              name: 'date',
              type: const ValueType('Date'),
              present: datePresent,
            ),
          ],
          locale: 'en-LK',
          deadline: DateTime.now().add(const Duration(minutes: 5)),
          cancellation: Completer<void>().future,
        ),
      )
      .instructions;
}

class _MultiProbe extends StatefulWidget {
  const _MultiProbe();

  @override
  State<_MultiProbe> createState() => _MultiProbeState();
}

class _MultiProbeState extends State<_MultiProbe> {
  static const channel = MethodChannel('croptimum/slm');
  String status = 'Testing role-cache residency';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<Int32List> _prepare(String instructions, String input) async =>
      (await channel.invokeMethod<Int32List>('prepare', {
        'instructions': utf8.encode(instructions),
        'input': utf8.encode(input),
      }))!;

  Future<void> _snapshot(String phase, {int? capacity}) async {
    final memory = await channel.invokeMapMethod<String, Object?>(
      'multiMemory',
    );
    _emit({
      'event': 'memory',
      'phase': phase,
      'capacity': capacity,
      ...?memory,
    });
  }

  Future<Int32List> _positions(int sequence) async => (await channel
      .invokeMethod<Int32List>('multiPositions', {'sequence': sequence}))!;

  Future<Int32List> _generate(
    int sequence,
    Int32List tokens,
    int prefix, {
    required bool resident,
  }) async => (await channel.invokeMethod<Int32List>('multiGenerate', {
    'sequence': sequence,
    'tokens': tokens,
    'prefix': prefix,
    'resident': resident,
    'limit': 12,
  }))!;

  bool _equal(Int32List a, Int32List b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => a[i] == b[i]).every((x) => x);

  Future<void> _run() async {
    try {
      const copyOnly = bool.fromEnvironment('KV_MULTI_COPY_ONLY');
      await channel.invokeMethod<void>('load');
      await _snapshot('model_loaded_initial_context');
      final roles = [
        _Role(
          'planner',
          _plannerInstructions(true),
          _plannerInstructions(false),
        ),
        ..._otherRoles,
      ];
      final prompts = <Int32List>[];
      final prefixes = <Int32List>[];
      for (final role in roles) {
        final a = await _prepare(
          role.instructions,
          'Alpha request for tomorrow.',
        );
        final b = await _prepare(
          role.alternateInstructions ?? role.instructions,
          'Zulu request for today.',
        );
        var common = 0;
        while (common < a.length - 1 &&
            common < b.length - 1 &&
            a[common] == b[common]) {
          common++;
        }
        if (common == 0) throw StateError('Missing prefix for ${role.name}');
        prompts.add(a);
        prefixes.add(Int32List.fromList(a.sublist(0, common)));
      }
      await channel.invokeMethod<void>('multiRelease');
      await _snapshot('model_loaded_context_released');
      final checks = <bool>[];
      late List<Int32List> copyReference;
      for (final requested in copyOnly ? <int>[] : [2048, 1024]) {
        final config = (await channel.invokeMethod<Int32List>(
          'multiConfigure',
          {'capacity': requested},
        ))!;
        _emit({
          'event': 'context',
          'requestedCapacity': requested,
          'actualCapacity': config[0],
          'perSequenceCapacity': config[1],
          'sequenceLimit': config[2],
          'prefixTokens': prefixes.map((p) => p.length).toList(),
        });
        await _snapshot('context_allocated', capacity: requested);
        final reference = <Int32List>[];
        for (var i = 0; i < roles.length; i++) {
          reference.add(
            await _generate(i, prompts[i], prefixes[i].length, resident: false),
          );
          final removed = await channel.invokeMethod<bool>('multiEvict', {
            'sequence': i,
          });
          if (removed != true) {
            throw StateError('Cannot clear reference sequence $i');
          }
        }
        if (requested == 2048) copyReference = reference;
        await _snapshot('reference_complete', capacity: requested);
        for (var i = 0; i < roles.length; i++) {
          await channel.invokeMethod<void>('multiPrefill', {
            'sequence': i,
            'tokens': prefixes[i],
          });
          final positions = await _positions(i);
          if (positions[1] != prefixes[i].length - 1) {
            throw StateError('Wrong position for ${roles[i].name}');
          }
          await _snapshot('resident_${i + 1}', capacity: requested);
        }
        final before = [
          for (var i = 0; i < roles.length; i++) (await _positions(i)).toList(),
        ];
        final removed = await channel.invokeMethod<bool>('multiEvict', {
          'sequence': 1,
        });
        final after = [
          for (var i = 0; i < roles.length; i++) (await _positions(i)).toList(),
        ];
        await _snapshot('one_evicted', capacity: requested);
        final evicted = removed == true && after[1][1] == -1;
        final untouched =
            before[0][1] == after[0][1] && before[2][1] == after[2][1];
        checks.add(evicted && untouched);
        _emit({
          'event': 'eviction',
          'capacity': requested,
          'removed': evicted,
          'otherPositionsPreserved': untouched,
          'before': before,
          'after': after,
        });
        for (final i in [0, 2]) {
          final actual = await _generate(
            i,
            prompts[i],
            prefixes[i].length,
            resident: true,
          );
          final matches = _equal(actual, reference[i]);
          checks.add(matches);
          _emit({
            'event': 'parity',
            'capacity': requested,
            'role': roles[i].name,
            'matches': matches,
            'referenceTokens': reference[i],
            'residentTokens': actual,
          });
          final trimmed = await channel.invokeMethod<bool>('multiTrim', {
            'sequence': i,
            'prefix': prefixes[i].length,
          });
          bool? trimParity;
          if (trimmed == true) {
            final again = await _generate(
              i,
              prompts[i],
              prefixes[i].length,
              resident: true,
            );
            trimParity = _equal(again, reference[i]);
            checks.add(trimParity);
          }
          _emit({
            'event': 'trim',
            'capacity': requested,
            'role': roles[i].name,
            'supported': trimmed,
            'outputMatches': trimParity,
          });
        }
        await _snapshot('before_planner_eviction', capacity: requested);
        final judgeBefore = await _positions(2);
        final plannerRemoved = await channel.invokeMethod<bool>('multiEvict', {
          'sequence': 0,
        });
        final plannerPosition = await _positions(0);
        final judgeAfter = await _positions(2);
        await _snapshot('planner_evicted', capacity: requested);
        final plannerEvicted =
            plannerRemoved == true && plannerPosition[1] == -1;
        final judgePreserved = judgeBefore[1] == judgeAfter[1];
        checks.add(plannerEvicted && judgePreserved);
        _emit({
          'event': 'planner_eviction',
          'capacity': requested,
          'removed': plannerEvicted,
          'otherPositionPreserved': judgePreserved,
        });
        await channel.invokeMethod<void>('multiRelease');
        await _snapshot('context_released', capacity: requested);
      }
      final copyConfig = (await channel.invokeMethod<Int32List>(
        'multiConfigure',
        {'capacity': 2048, 'sequenceLimit': 4},
      ))!;
      _emit({
        'event': 'copy_context',
        'actualCapacity': copyConfig[0],
        'perSequenceCapacity': copyConfig[1],
        'sequenceLimit': copyConfig[2],
      });
      await _snapshot('copy_context_allocated', capacity: 2048);
      if (copyOnly) {
        copyReference = [];
        for (var i = 0; i < roles.length; i++) {
          copyReference.add(
            await _generate(i, prompts[i], prefixes[i].length, resident: false),
          );
          final removed = await channel.invokeMethod<bool>('multiEvict', {
            'sequence': i,
          });
          if (removed != true) {
            throw StateError('Cannot clear reference sequence $i');
          }
        }
        await _snapshot('copy_reference_complete', capacity: 2048);
      }
      for (var i = 0; i < roles.length; i++) {
        await channel.invokeMethod<void>('multiPrefill', {
          'sequence': i,
          'tokens': prefixes[i],
        });
      }
      await _snapshot('copy_three_resident', capacity: 2048);
      for (final source in [0, 0, 2]) {
        final before = [
          for (var i = 0; i < roles.length; i++) (await _positions(i)).toList(),
        ];
        await channel.invokeMethod<void>('multiCopy', {
          'source': source,
          'target': 3,
        });
        final target = await _positions(3);
        if (target[1] != prefixes[source].length - 1) {
          throw StateError('Copy has an unexpected position');
        }
        await _snapshot('working_copy_ready', capacity: 2048);
        final actual = await _generate(
          3,
          prompts[source],
          prefixes[source].length,
          resident: true,
        );
        final removed = await channel.invokeMethod<bool>('multiEvict', {
          'sequence': 3,
        });
        final after = [
          for (var i = 0; i < roles.length; i++) (await _positions(i)).toList(),
        ];
        final preserved = List.generate(
          roles.length,
          (i) => before[i][0] == after[i][0] && before[i][1] == after[i][1],
        ).every((value) => value);
        final matches = _equal(actual, copyReference[source]);
        checks.add(removed == true && preserved && matches);
        _emit({
          'event': 'working_copy',
          'role': roles[source].name,
          'matchesReference': matches,
          'sourcesPreserved': preserved,
          'workingSequenceRemoved': removed,
          'tokens': actual,
        });
      }
      await channel.invokeMethod<void>('multiRelease');
      await _snapshot('copy_context_released', capacity: 2048);
      await channel.invokeMethod<void>('unload');
      _emit({'event': 'complete', 'passed': checks.every((c) => c)});
      if (mounted) setState(() => status = 'Role-cache probe complete');
    } catch (error) {
      _emit({'event': 'error', 'message': error.toString()});
      if (mounted) setState(() => status = 'Role-cache probe failed');
    }
  }

  void _emit(Map<String, Object?> value) =>
      debugPrint('KvMultiProbe ${jsonEncode(value)}');

  @override
  Widget build(BuildContext context) => Center(child: Text(status));
}
