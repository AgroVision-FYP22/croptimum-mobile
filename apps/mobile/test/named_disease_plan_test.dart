import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/named_disease_plan.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:flutter_test/flutter_test.dart';

const _advice = OperationId('test.advice');

void main() {
  OperationCatalog catalog({bool lookup = true}) => OperationCatalog(
    turnId: 'turn-1',
    revision: 1,
    mode: ExecutionMode.mobile,
    policyVersion: 'policy-1',
    version: 1,
    operations: [diseaseIdentifySpec, if (lookup) diseaseLookupSpec],
  );

  TurnInputs inputs({bool photo = false}) => TurnInputs(
    values: {
      turnSlotCrop: const TypedValue(type: cropValueType, value: 'tomato'),
      if (photo)
        turnSlotPhoto: const TypedValue(type: photoValueType, value: 'p1'),
    },
    versions: const {},
  );

  ProposedTask task(String id, OperationId operation, [String? uses]) =>
      ProposedTask(
        id: id,
        operationId: operation,
        inputs: {
          if (uses != null)
            'disease': InputBinding(
              sourceKind: InputSourceKind.taskOutput,
              sourceId: uses,
              valueType: diseaseFindingValueType,
            ),
        },
      );

  Future<PlannerProposal> change(
    List<ProposedTask> tasks, {
    bool photo = false,
    bool lookup = true,
    bool named = true,
    void Function(String? crop)? onCheck,
  }) => lookUpNamedDisease(
    PlannerProposal(
      schemaVersion: 1,
      action: PlannerAction.dispatch,
      tasks: tasks,
    ),
    catalog: catalog(lookup: lookup),
    inputs: inputs(photo: photo),
    question: 'late blight?',
    namesDisease: (_, crop) async {
      onCheck?.call(crop);
      return named;
    },
  );

  test('the lookup takes the question and the crop', () async {
    String? asked;
    final plan = await change([
      task('t1', diseaseIdentifyOperation),
    ], onCheck: (crop) => asked = crop);

    expect(asked, 'tomato');
    expect(plan.tasks.single.operationId, diseaseLookupOperation);
    expect(
      plan.tasks.single.inputs.map(
        (port, from) => MapEntry(port, from.sourceId),
      ),
      {'question': 'question', 'crop': 'crop'},
    );
  });

  test('two disease tasks become one, and its users follow it', () async {
    final plan = await change([
      task('t1', diseaseLookupOperation),
      task('t2', diseaseIdentifyOperation),
      task('t3', _advice, 't2'),
    ]);

    expect(plan.tasks.map((t) => t.id), ['t1', 't3']);
    expect(plan.tasks.last.inputs['disease']!.sourceId, 't1');
  });

  test('the plan stays with a photo, no name, or no lookup', () async {
    final tasks = [task('t1', diseaseIdentifyOperation)];
    for (final plan in [
      await change(tasks, photo: true),
      await change(tasks, named: false),
      await change(tasks, lookup: false),
    ]) {
      expect(plan.tasks.single.operationId, diseaseIdentifyOperation);
    }
  });
}
