import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:croptimum_contracts/croptimum_contracts.dart';
// The probe deliberately exercises the production prompt builder directly.
// ignore: implementation_imports
import 'package:croptimum_orchestration/src/planner/prompts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

void main() => runApp(
  const Directionality(textDirection: TextDirection.ltr, child: _Probe()),
);

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  static const channel = MethodChannel('croptimum/slm');
  String status = 'Testing LFM2 checkpoint';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<Int32List> _tokens(PlanningRequest request) async {
    final prompt = const PlannerPromptBuilder().build(request);
    return (await channel.invokeMethod<Int32List>('prepare', {
      'instructions': utf8.encode(prompt.instructions),
      'input': utf8.encode(prompt.input),
    }))!;
  }

  PlanningRequest _request(bool datePresent) {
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
      question: datePresent ? 'Will it rain tomorrow?' : 'Will it rain today?',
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
    );
  }

  Future<void> _run() async {
    try {
      await channel.invokeMethod<void>('load');
      final first = await _tokens(_request(true));
      final second = await _tokens(_request(false));
      var common = 0;
      while (common < first.length - 1 &&
          common < second.length - 1 &&
          first[common] == second[common]) {
        common++;
      }
      if (common == 0) throw StateError('No shared fixed prefix');
      final prefix = Int32List.fromList(first.sublist(0, common));
      final exists = (await channel.invokeMethod<bool>('probeExists'))!;
      if (!exists) {
        final timer = Stopwatch()..start();
        final size = (await channel.invokeMethod<int>('probeSave', {
          'tokens': prefix,
        }))!;
        final saveUs = timer.elapsedMicroseconds;
        if (size <= 0) throw StateError('Checkpoint save failed');
        final cold = await channel.invokeMethod<Int32List>('probeGenerate', {
          'tokens': first,
          'prefix': common,
          'restored': false,
          'limit': 24,
        });
        final secondCold = await channel.invokeMethod<Int32List>(
          'probeGenerate',
          {'tokens': second, 'prefix': common, 'restored': false, 'limit': 24},
        );
        _emit({
          'stage': 'save',
          'prefixTokens': common,
          'promptTokens': first.length,
          'bytes': size,
          'saveUs': saveUs,
          'outputTokens': cold,
          'secondOutputTokens': secondCold,
        });
      } else {
        final timer = Stopwatch()..start();
        final size = (await channel.invokeMethod<int>('probeRestore', {
          'tokens': prefix,
        }))!;
        final restoreUs = timer.elapsedMicroseconds;
        if (size <= 0) throw StateError('Checkpoint restore failed');
        final restored = await channel.invokeMethod<Int32List>(
          'probeGenerate',
          {'tokens': first, 'prefix': common, 'restored': true, 'limit': 24},
        );
        final secondLoad = await channel.invokeMethod<int>('probeRestore', {
          'tokens': prefix,
        });
        if (secondLoad == null || secondLoad <= 0) {
          throw StateError('Second restore failed');
        }
        final secondRestored = await channel.invokeMethod<Int32List>(
          'probeGenerate',
          {'tokens': second, 'prefix': common, 'restored': true, 'limit': 24},
        );
        final changed = Int32List.fromList(prefix);
        changed[changed.length - 1] ^= 1;
        final mismatch = await channel.invokeMethod<int>('probeRestore', {
          'tokens': changed,
        });
        final fallback = await channel.invokeMethod<Int32List>(
          'probeGenerate',
          {'tokens': first, 'prefix': common, 'restored': false, 'limit': 24},
        );
        await channel.invokeMethod<void>('probeCorrupt');
        var corruptRejected = false;
        try {
          final corrupt = await channel.invokeMethod<int>('probeRestore', {
            'tokens': prefix,
          });
          corruptRejected = corrupt == 0;
        } on PlatformException {
          corruptRejected = true;
        }
        final corruptFallback = await channel.invokeMethod<Int32List>(
          'probeGenerate',
          {'tokens': first, 'prefix': common, 'restored': false, 'limit': 24},
        );
        _emit({
          'stage': 'restore',
          'prefixTokens': common,
          'bytes': size,
          'restoreUs': restoreUs,
          'outputTokens': restored,
          'secondOutputTokens': secondRestored,
          'mismatchRejected': mismatch == 0,
          'mismatchFallbackTokens': fallback,
          'corruptRejected': corruptRejected,
          'corruptFallbackTokens': corruptFallback,
        });
      }
      await channel.invokeMethod<void>('unload');
      if (mounted) setState(() => status = 'Checkpoint probe complete');
    } catch (error) {
      _emit({'stage': 'error', 'error': error.toString()});
      if (mounted) setState(() => status = 'Checkpoint probe failed');
    }
  }

  void _emit(Map<String, Object?> result) {
    debugPrint('KvCheckpointProbe ${jsonEncode(result)}');
  }

  @override
  Widget build(BuildContext context) => Center(child: Text(status));
}
