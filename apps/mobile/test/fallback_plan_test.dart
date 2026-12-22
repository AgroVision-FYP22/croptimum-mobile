import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/fallback_plan.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_date_reader.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_input_builder.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_location.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_soil_knowledge.dart';

/// The soil slots in the plan made without a language model.
void main() {
  final soil = soilRegistration(knowledge: CropNamesOnly(), map: _NoMap());

  Future<Map<String, Set<String>>> plan(String question) async {
    final inputs = await TurnInputBuilder(
      dates: TurnDateReader(),
      locations: TurnLocationResolver(),
      soil: CropNamesOnly(),
    ).build(question: question);
    final proposal = fallbackProposal(
      registrations: [soil],
      catalog: OperationCatalog(
        turnId: 'turn-1',
        revision: 1,
        mode: ExecutionMode.mobile,
        policyVersion: 'policy-1',
        version: 1,
        operations: soil.specs,
      ),
      question: question,
      locale: 'en-LK',
      inputs: inputs,
    );
    return {
      for (final task in proposal!.tasks)
        task.operationId.value: {
          for (final MapEntry(:key, :value) in task.inputs.entries)
            if (value.sourceKind == InputSourceKind.turnInput) key,
        },
    };
  }

  test('a message without a soil test is not asked for one', () async {
    final tasks = await plan('how much urea for 2 acres of okra?');

    expect(tasks, isNot(contains('soil.test')));
    expect(tasks['soil.fertilizer'], {'crop', 'area'});
  });

  test('a soil test in the message is read by its operation', () async {
    final tasks = await plan('soil test pH 5.2 for my okra');

    expect(tasks['soil.test'], {'crop', 'test'});
  });
}

class _NoMap implements SoilMap {
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
