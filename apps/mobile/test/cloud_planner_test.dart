import 'dart:async';

import 'package:croptimum_agents/croptimum_agents.dart';
import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/account_composition.dart';
import 'package:croptimum_mobile/app/cloud_planner.dart';
import 'package:croptimum_mobile/app/turn_inputs/turn_inputs.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/cloud_fixtures.dart';

void main() {
  const forecast = OperationId('weather.forecast');
  const identify = OperationId('disease.identify');
  const lookup = OperationId('disease.lookup');

  InputPortSpec port(String name, ValueType type, {bool required = true}) =>
      InputPortSpec(name: name, type: type, required: required);
  OperationSpec spec(
    OperationId id,
    List<InputPortSpec> inputs, [
    ValueType output = const ValueType('Finding'),
  ]) => OperationSpec(
    id: id,
    summary: id.value,
    inputs: inputs,
    outputType: output,
    contractVersion: 1,
  );

  final specs = [
    spec(forecast, [
      port('location', locationValueType),
      port('date', dateValueType),
    ]),
    spec(identify, [
      port('photo', photoValueType),
      port('question', questionValueType, required: false),
    ]),
    spec(lookup, [
      port('question', questionValueType),
      port('crop', cropValueType),
    ]),
  ];

  final turn = ResolvedTurn(
    turnId: 'turn-1',
    revision: 1,
    mode: ExecutionMode.hybrid,
    coordinator: TurnCoordinator.mobile,
    allowedSites: const {ExecutionSite.local, ExecutionSite.cloud},
    permissions: const ExecutionPermissions(
      allowCloudDelegation: true,
      shareCropContext: true,
    ),
    policyVersion: 'policy-1',
  );

  final inputs = TurnInputs(
    values: {
      turnSlotQuestion: TypedValue(type: questionValueType, value: 'all of it'),
      turnSlotCrop: TypedValue(type: cropValueType, value: 'tomato'),
    },
    versions: const {},
  );

  late FakeCloud server;
  setUp(() => server = FakeCloud());

  Future<(PlannerProposal, CloudPlanner)> propose(
    List<Map<String, Object?>> tasks,
  ) async {
    server.onPlan = (call) => plansReply(call, {'tasks': tasks});
    final session = createAccountSession(
      cloudAddress,
      store: MemoryTokens('fake-stored'),
      transport: server.send,
    )!;
    await session.restore();
    final planner = CloudPlanner(
      client: CloudPlanClient(
        transport: server.send,
        baseAddress: Uri.parse(cloudAddress),
        tokens: session,
      ),
      inputs: inputs,
      today: '2026-12-26',
      requestId: 'req-1',
    );
    final proposal = await planner.propose(
      PlanningRequest(
        turn: turn,
        question: 'all of it',
        catalog: OperationCatalog(
          turnId: 'turn-1',
          revision: 1,
          mode: ExecutionMode.hybrid,
          policyVersion: 'policy-1',
          version: 1,
          operations: specs,
        ),
        inputs: inputs.planningInputs,
        locale: 'en-LK',
        deadline: DateTime.now().add(const Duration(seconds: 5)),
        cancellation: Completer<void>().future,
      ),
    );
    return (proposal, planner);
  }

  String? source(ProposedTask task, String name) => task.inputs[name]!.sourceId;

  test('sends the shared crop and the phone date', () async {
    await propose([planTask('t1', 'disease.lookup', 'one')]);

    final sent = server.plans.single.request;
    expect(sent['crop'], 'tomato');
    expect(sent['today'], '2026-12-26');
    expect(sent['inputs'], ['question', 'crop']);
  });

  test('binds a question of its own to each task', () async {
    final (proposal, planner) = await propose([
      planTask('t1', 'disease.lookup', 'one'),
      planTask('t2', 'disease.lookup', 'two'),
    ]);

    expect(
      [for (final task in proposal.tasks) source(task, 'question')],
      ['planQuestion1', 'planQuestion2'],
    );
    expect(planner.inputs.values['planQuestion2']!.value, 'two');
    expect(
      planner.inputs.planningInputs.map((i) => i.name),
      contains('planQuestion1'),
    );
    expect(inputs.planningInputs, hasLength(TurnInputs.slotTypes.length));
  });

  test('binds an absent required input so that it is asked for', () async {
    final (proposal, _) = await propose([
      planTask('t1', 'disease.identify', 'one'),
    ]);

    final photo = proposal.tasks.single.inputs['photo']!;
    expect(photo.sourceKind, InputSourceKind.turnInput);
    expect(photo.sourceId, 'photo');
  });

  test('merges tasks that would do the same work', () async {
    final (proposal, _) = await propose([
      planTask('t1', 'weather.forecast', 'one'),
      planTask('t2', 'weather.forecast', 'two'),
      planTask('t3', 'disease.lookup', 'same'),
      planTask('t4', 'disease.lookup', 'same', dependsOn: ['t2']),
    ]);

    expect([for (final task in proposal.tasks) task.id], ['t1', 't3']);
  });
}
