import 'dart:async';
import 'dart:convert';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_local_ai/croptimum_local_ai.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
// The probe exercises the same prompt and grammar used by LocalSlmPlanner.
// ignore: implementation_imports
import 'package:croptimum_orchestration/src/planner/output_grammar.dart';
// ignore: implementation_imports
import 'package:croptimum_orchestration/src/planner/prompts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/android_slm_backend.dart';

void main() => runApp(
  const Directionality(textDirection: TextDirection.ltr, child: _HostProbe()),
);

class _HostProbe extends StatefulWidget {
  const _HostProbe();
  @override
  State<_HostProbe> createState() => _HostProbeState();
}

class _HostProbeState extends State<_HostProbe> {
  static const channel = MethodChannel('croptimum/slm');
  final host = LocalSlmHost(const AndroidSlmBackend());
  String status = 'Testing host checkpoint integration';

  @override
  void initState() {
    super.initState();
    host.updateActivity((chatOpen: true, turnActive: true));
    _run();
  }

  PlanningRequest _fixture() {
    final turn = ResolvedTurn(
      turnId: 'host-probe',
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
      question: 'Will it rain tomorrow?',
      catalog: catalog,
      inputs: [
        PlanningInput(
          name: 'date',
          type: const ValueType('Date'),
          present: true,
        ),
      ],
      locale: 'en-LK',
      deadline: DateTime.now().add(const Duration(minutes: 10)),
      cancellation: Completer<void>().future,
    );
  }

  Future<void> _run() async {
    try {
      final fixture = _fixture();
      final prompt = const PlannerPromptBuilder().build(fixture);
      SlmRequest request({required bool cache}) => SlmRequest(
        role: SlmRole.planner,
        instructions: prompt.instructions,
        fixedInstructionPrefix: cache
            ? PlannerPromptBuilder.fixedInstructions
            : null,
        input: prompt.input,
        outputConstraint: 'json',
        outputGrammar: plannerOutputGrammar(fixture),
        maxOutputTokens: 128,
        timeout: const Duration(minutes: 5),
      );
      Future<SlmSuccess> infer(bool cache, String expectedPath) async {
        final result = await host.infer(request(cache: cache));
        if (result is! SlmSuccess) {
          throw StateError(
            'Inference failed: ${(result as SlmFailure).reason.name}',
          );
        }
        if (result.metrics.checkpointPath != expectedPath) {
          throw StateError(
            'Expected $expectedPath, got ${result.metrics.checkpointPath}',
          );
        }
        final proposal = const PlannerProposalDecoder().decode(result.output);
        final validated = PlanValidator().validate(
          ValidatePlanRequest(
            proposal: proposal,
            turn: fixture.turn,
            catalog: fixture.catalog,
            inputs: fixture.inputs,
          ),
        );
        if (validated.status == PlanValidationStatus.invalid) {
          throw StateError('Planner output failed deterministic validation');
        }
        return result;
      }

      final cold = await infer(false, 'disabled');
      await channel.invokeMethod<void>('checkpointTestEnable');
      final exists = (await channel.invokeMethod<bool>(
        'checkpointTestExists',
      ))!;
      final first = await infer(true, exists ? 'restored' : 'created');
      if (first.output != cold.output ||
          (first.metrics.reusedPromptTokens ?? 0) <= 0) {
        throw StateError('Checkpoint output differs from full prefill');
      }
      final report = <String, Object?>{
        'stage': exists ? 'restore' : 'create',
        'output': first.output,
        'reusedTokens': first.metrics.reusedPromptTokens,
        'checkpointUs': first.metrics.checkpointTime?.inMicroseconds,
        'prefillUs': first.metrics.prefill?.inMicroseconds,
        'fullPrefillUs': cold.metrics.prefill?.inMicroseconds,
      };
      if (exists) {
        await channel.invokeMethod<void>('checkpointTestDamage');
        final fallback = await infer(true, 'incompatible');
        if (fallback.output != cold.output ||
            fallback.metrics.reusedPromptTokens != 0) {
          throw StateError('Corrupt checkpoint did not safely fall back');
        }
        final rebuilt = await infer(true, 'created');
        if (rebuilt.output != cold.output) {
          throw StateError('Rebuilt checkpoint differs');
        }
        report['corruptFallback'] = true;
        report['recreated'] = true;
      }
      await host.close();
      _emit(report);
      if (mounted) setState(() => status = 'Host checkpoint test complete');
    } catch (error) {
      await host.close();
      _emit({'stage': 'error', 'error': error.toString()});
      if (mounted) setState(() => status = 'Host checkpoint test failed');
    }
  }

  void _emit(Map<String, Object?> result) =>
      debugPrint('KvHostCheckpointProbe ${jsonEncode(result)}');

  @override
  void dispose() {
    host.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(child: Text(status));
}
