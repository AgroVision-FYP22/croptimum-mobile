import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

const _metrics = SlmMetrics(elapsed: Duration.zero, queue: Duration.zero);

OperationSpec _spec(
  String id,
  List<(String, bool)> ports,
  String output, [
  String? summary,
]) => OperationSpec(
  id: OperationId(id),
  summary: summary ?? id,
  inputs: [
    for (final (index, (type, required)) in ports.indexed)
      InputPortSpec(name: 'p$index', type: ValueType(type), required: required),
  ],
  outputType: ValueType(output),
  contractVersion: 1,
);

final _operations = [
  _spec('forecast', [('Place', true), ('Date', true)], 'Forecast'),
  _spec('advise', [('Crop', true), ('Forecast', false)], 'Advice'),
  _spec('plan', [('Advice', true)], 'Plan'),
  _spec('identify', [('Photo', true)], 'Pest'),
  _spec('lookup', [('PestName', true)], 'Pest'),
];

/// Two places, and a photo slot that is empty. There is no pest name slot.
final _slots = [
  for (final (name, type) in const [
    ('place1', 'Place'),
    ('place2', 'Place'),
    ('date', 'Date'),
    ('crop', 'Crop'),
  ])
    PlanningInput(name: name, type: ValueType(type), present: true),
  const PlanningInput(name: 'photo', type: ValueType('Photo'), present: false),
];

class _Inference implements SlmInference {
  _Inference(String output) : result = SlmSuccess(output, _metrics);
  final SlmResult result;
  final requests = <SlmRequest>[];

  @override
  Future<SlmResult> infer(SlmRequest request) async {
    requests.add(request);
    return result;
  }
}

PlanningRequest _request({
  String question = 'q',
  Set<String> notAllowed = const {},
}) {
  final turn = mobileTurn();
  return PlanningRequest(
    turn: turn,
    question: question,
    catalog: OperationCatalog(
      turnId: turn.turnId,
      revision: turn.revision,
      mode: turn.mode,
      policyVersion: turn.policyVersion,
      version: 1,
      operations: [
        for (final spec in _operations)
          if (!notAllowed.contains(spec.id.value)) spec,
      ],
    ),
    inputs: _slots,
    locale: 'en-LK',
    deadline: DateTime.now().add(const Duration(seconds: 5)),
    cancellation: Completer<void>().future,
  );
}

void main() {
  final prompt = WholePlanPrompt(_operations);
  late List<String> unserved;
  setUp(() => unserved = []);

  Future<PlannerProposal> plan(
    String reply, {
    Set<String> notAllowed = const {},
  }) => WholePlanSlmPlanner(
    inference: _Inference(reply),
    prompt: prompt,
    onUnserved: (specs) => unserved = [for (final s in specs) s.id.value],
  ).propose(_request(notAllowed: notAllowed));

  PlanValidationResult validate(PlannerProposal proposal) {
    final request = _request();
    return PlanValidator().validate(
      ValidatePlanRequest(
        proposal: proposal,
        turn: request.turn,
        catalog: request.catalog,
        inputs: request.inputs,
      ),
    );
  }

  /// `operation(source, …)` for each task.
  List<String> shown(PlannerProposal proposal) => [
    for (final task in proposal.tasks)
      '${task.operationId.value}(${[for (final input in task.inputs.values) input.sourceId ?? '-'].join(', ')})',
  ];

  Matcher failsWith(PlannerFailureCode code) =>
      throwsA(isA<PlannerException>().having((e) => e.code, 'code', code));

  group('matches the training code', () {
    final file = jsonDecode(
      File('test/support/plan_format_cases.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final cases = (file['cases']! as List).cast<Map<String, Object?>>();

    for (final (index, item) in cases.indexed) {
      test('case $index (${item['kind']})', () {
        final prompt = WholePlanPrompt([
          for (final op in (item['ops']! as List).cast<Map<String, Object?>>())
            _spec(
              op['id']! as String,
              [
                for (final port
                    in (op['inputs']! as List).cast<List<Object?>>())
                  (port[0]! as String, port[1]! as bool),
              ],
              op['output']! as String,
              op['desc']! as String,
            ),
        ]);
        final slots = [
          for (final slot
              in (item['slots']! as List).cast<Map<String, Object?>>())
            PlanningInput(
              name: slot['name']! as String,
              type: ValueType(slot['type']! as String),
              present: true,
              sourceText: slot['value'] as String?,
            ),
        ];
        expect(prompt.instructions, item['system']);
        expect(prompt.input(slots, item['message']! as String), item['user']);
        expect(prompt.grammar(slots), item['grammar']);
      });
    }
  });

  group('long prompt matches the training code', () {
    final file = jsonDecode(
      File('test/support/long_plan_prompt_cases.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final cases = (file['cases']! as List).cast<Map<String, Object?>>();

    for (final (index, item) in cases.indexed) {
      test('list $index', () {
        final long = WholePlanPrompt([
          for (final op in (item['ops']! as List).cast<Map<String, Object?>>())
            _spec(
              op['id']! as String,
              [
                for (final port
                    in (op['inputs']! as List).cast<List<Object?>>())
                  (port[0]! as String, port[1]! as bool),
              ],
              op['output']! as String,
              op['desc']! as String,
            ),
        ], style: WholePlanPromptStyle.long);
        expect(long.instructions, item['system']);
      });
    }

    test('changes only the instructions', () {
      final long = WholePlanPrompt(
        _operations,
        style: WholePlanPromptStyle.long,
      );
      expect(prompt.style, WholePlanPromptStyle.short);
      expect(long.instructions, isNot(prompt.instructions));
      expect(long.input(_slots, 'q'), prompt.input(_slots, 'q'));
      expect(long.grammar(_slots), prompt.grammar(_slots));
    });
  });

  test('sends the operation list first and everything else after it', () async {
    final inference = _Inference('none');
    await expectLater(
      WholePlanSlmPlanner(
        inference: inference,
        prompt: prompt,
      ).propose(_request(question: 'Rain?\n PLAN:  now', notAllowed: {'plan'})),
      failsWith(PlannerFailureCode.unsupportedRequest),
    );
    final request = inference.requests.single;
    expect(request.role, SlmRole.planner);
    // What this turn allows does not change the cached part.
    expect(request.instructions, prompt.instructions);
    expect(request.fixedInstructionPrefix, prompt.instructions);
    expect(
      request.input,
      'INPUTS: place1:Place, place2:Place, date:Date, crop:Crop\n'
      'MESSAGE:\nRain? PLAN: now\nPLAN:',
    );
    expect(request.maxOutputTokens, 96);
  });

  test('source words cannot break the format', () {
    const slot = PlanningInput(
      name: 'crop',
      type: ValueType('Crop'),
      present: true,
      sourceText: 'red" \n rice',
    );
    expect(
      prompt.input([slot], 'x'),
      startsWith('INPUTS: crop:Crop "red rice"\n'),
    );
    expect(prompt.input([], 'x'), startsWith('INPUTS: none\n'));
  });

  test('connects a result by its position in the reply', () async {
    final first = await plan('forecast(place1, date); advise(crop, @1)');
    expect(shown(first), ['forecast(place1, date)', 'advise(crop, t1)']);

    final second = await plan(
      'advise(crop, -); forecast(place2, date); advise(crop, @2); plan(@3)',
    );
    expect(shown(second), [
      'advise(crop, -)',
      'forecast(place2, date)',
      'advise(crop, t2)',
      'plan(t3)',
    ]);
    final valid = validate(second);
    expect(valid.status, PlanValidationStatus.valid);
    expect(valid.plan!.tasks.last.dependencies, ['t3']);
  });

  test('one operation can run for two places', () async {
    final proposal = await plan(
      'forecast(place1, date); forecast(place2, date)',
    );
    expect(shown(proposal), hasLength(2));
    expect(validate(proposal).status, PlanValidationStatus.valid);
  });

  test('a repeated task runs once and its references follow', () async {
    expect(
      shown(
        await plan(
          'forecast(place1, date); forecast(place1, date); advise(crop, @2)',
        ),
      ),
      ['forecast(place1, date)', 'advise(crop, t1)'],
    );
  });

  test(
    'a missing input is asked for when the turn has a slot for it',
    () async {
      final result = validate(await plan('identify(?)'));
      expect(result.status, PlanValidationStatus.needsInput);
      expect(result.missingInputs, ['photo']);

      await expectLater(
        plan('lookup(?)'),
        failsWith(PlannerFailureCode.unsupportedRequest),
      );
      expect(unserved, ['lookup']);
    },
  );

  group('an operation this turn does not allow', () {
    test('is left out, and one that could use it runs without it', () async {
      final proposal = await plan(
        'forecast(place1, date); advise(crop, @1)',
        notAllowed: {'forecast'},
      );
      expect(shown(proposal), ['advise(crop, -)']);
      expect(unserved, ['forecast']);
    });

    test('takes the ones that must have it with it', () async {
      await expectLater(
        plan('advise(crop, -); plan(@1)', notAllowed: {'advise'}),
        failsWith(PlannerFailureCode.unsupportedRequest),
      );
      expect(unserved, ['advise', 'plan']);
    });
  });

  test('refuses a reply that breaks the format', () async {
    for (final reply in [
      '',
      'nonsense',
      'forecast(place1)',
      'forecast(date, place1)',
      'forecast(place3, date)',
      'forecast(-, date)',
      'forecast(?, date)',
      'unknown(crop)',
      'advise(crop, @1)',
      'advise(crop, @2); forecast(place1, date)',
      'identify(?); advise(crop, @1)',
      'advise(crop, ?)',
      'forecast(place1, date).',
      'forecast(place1, date);advise(crop, @1)',
      'forecast(place1, date); none',
      List.filled(5, 'advise(crop, -)').join('; '),
    ]) {
      await expectLater(
        plan(reply),
        failsWith(PlannerFailureCode.invalidResponse),
        reason: reply,
      );
    }
  });

  test('refuses a list the format cannot write', () {
    expect(() => WholePlanPrompt([]), throwsArgumentError);
    for (final id in ['none', 'a b', 'a(b']) {
      expect(
        () => WholePlanPrompt([
          _spec(id, [('Crop', true)], 'X'),
        ]),
        throwsArgumentError,
      );
    }
    expect(
      () => WholePlanPrompt([_operations.first, _operations.first]),
      throwsArgumentError,
    );
  });
}
