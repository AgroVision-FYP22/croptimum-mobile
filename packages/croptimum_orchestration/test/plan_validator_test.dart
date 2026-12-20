import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_orchestration/croptimum_orchestration.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

void main() {
  group('PlanValidator', () {
    final validator = PlanValidator();
    final turn = mobileTurn();
    final catalog = catalogFor(turn);

    test(
      'accepts a complete proposal and derives dependencies from bindings',
      () {
        final proposal = PlannerProposal(
          schemaVersion: 1,
          action: PlannerAction.dispatch,
          tasks: [
            ProposedTask(
              id: 'weather',
              operationId: const OperationId('weather.forecast'),
              inputs: {
                'date': InputBinding(
                  sourceKind: InputSourceKind.turnInput,
                  sourceId: 'date',
                  valueType: const ValueType('Date'),
                ),
              },
            ),
            ProposedTask(
              id: 'soil',
              operationId: const OperationId('soil.assess'),
              inputs: {
                'crop': InputBinding(
                  sourceKind: InputSourceKind.turnInput,
                  sourceId: 'crop',
                  valueType: const ValueType('Crop'),
                ),
                'forecast': InputBinding(
                  sourceKind: InputSourceKind.taskOutput,
                  sourceId: 'weather',
                  valueType: const ValueType('Forecast'),
                ),
              },
            ),
          ],
        );

        final result = validator.validate(
          ValidatePlanRequest(
            proposal: proposal,
            turn: turn,
            catalog: catalog,
            inputs: planningInputs(),
          ),
        );

        expect(result.status, PlanValidationStatus.valid);
        expect(result.plan!.tasks.last.dependencies, ['weather']);
        expect(result.plan!.turn.coordinator, TurnCoordinator.mobile);
      },
    );

    test('requests input when a required slot is absent', () {
      final proposal = _weatherProposal();
      final result = validator.validate(
        ValidatePlanRequest(
          proposal: proposal,
          turn: turn,
          catalog: catalog,
          inputs: planningInputs(datePresent: false),
        ),
      );

      expect(result.status, PlanValidationStatus.needsInput);
      expect(result.missingInputs, ['date']);
    });

    test('rejects operations omitted from the turn-scoped catalog', () {
      final result = validator.validate(
        ValidatePlanRequest(
          proposal: PlannerProposal(
            schemaVersion: 1,
            action: PlannerAction.dispatch,
            tasks: [
              ProposedTask(
                id: 'remote',
                operationId: const OperationId('cloud.only'),
                inputs: const {},
              ),
            ],
          ),
          turn: turn,
          catalog: catalog,
          inputs: planningInputs(),
        ),
      );

      expect(result.status, PlanValidationStatus.invalid);
      expect(
        result.issues.map((issue) => issue.code),
        contains(ValidationIssueCode.operationNotAllowed),
      );
    });

    test('rejects missing ports, wrong types and unresolved task outputs', () {
      final proposal = PlannerProposal(
        schemaVersion: 1,
        action: PlannerAction.dispatch,
        tasks: [
          ProposedTask(
            id: 'soil',
            operationId: const OperationId('soil.assess'),
            inputs: {
              'crop': InputBinding(
                sourceKind: InputSourceKind.turnInput,
                sourceId: 'crop',
                valueType: const ValueType('Date'),
              ),
              'forecast': InputBinding(
                sourceKind: InputSourceKind.taskOutput,
                sourceId: 'missing',
                valueType: const ValueType('Forecast'),
              ),
            },
          ),
        ],
      );
      final result = validator.validate(
        ValidatePlanRequest(
          proposal: proposal,
          turn: turn,
          catalog: catalog,
          inputs: planningInputs(),
        ),
      );

      expect(result.status, PlanValidationStatus.invalid);
      expect(
        result.issues.map((issue) => issue.code),
        containsAll([
          ValidationIssueCode.incompatibleInputType,
          ValidationIssueCode.invalidReference,
        ]),
      );
    });

    test('rejects a cycle in an otherwise typed graph', () {
      final cycleCatalog = OperationCatalog(
        turnId: turn.turnId,
        revision: turn.revision,
        mode: turn.mode,
        policyVersion: turn.policyVersion,
        version: 1,
        operations: [
          for (final id in ['a', 'b'])
            OperationSpec(
              id: OperationId('op.$id'),
              summary: 'Transform a value.',
              inputs: const [
                InputPortSpec(
                  name: 'value',
                  type: ValueType('Value'),
                  required: true,
                ),
              ],
              outputType: const ValueType('Value'),
              contractVersion: 1,
            ),
        ],
      );
      final result = validator.validate(
        ValidatePlanRequest(
          proposal: PlannerProposal(
            schemaVersion: 1,
            action: PlannerAction.dispatch,
            tasks: [
              for (final id in ['a', 'b'])
                ProposedTask(
                  id: id,
                  operationId: OperationId('op.$id'),
                  inputs: {
                    'value': InputBinding(
                      sourceKind: InputSourceKind.taskOutput,
                      sourceId: id == 'a' ? 'b' : 'a',
                      valueType: const ValueType('Value'),
                    ),
                  },
                ),
            ],
          ),
          turn: turn,
          catalog: cycleCatalog,
          inputs: planningInputs(),
        ),
      );

      expect(result.status, PlanValidationStatus.invalid);
      expect(
        result.issues.map((issue) => issue.code),
        contains(ValidationIssueCode.dependencyCycle),
      );
    });

    test('rejects duplicate equivalent work and all-optional dispatches', () {
      final result = validator.validate(
        ValidatePlanRequest(
          proposal: PlannerProposal(
            schemaVersion: 1,
            action: PlannerAction.dispatch,
            tasks: [
              for (final id in ['weather1', 'weather2'])
                ProposedTask(
                  id: id,
                  operationId: const OperationId('weather.forecast'),
                  inputs: {
                    'date': InputBinding(
                      sourceKind: InputSourceKind.turnInput,
                      sourceId: 'date',
                      valueType: const ValueType('Date'),
                    ),
                  },
                  optional: true,
                ),
            ],
          ),
          turn: turn,
          catalog: catalog,
          inputs: planningInputs(),
        ),
      );

      expect(result.status, PlanValidationStatus.invalid);
      expect(
        result.issues.map((issue) => issue.code),
        contains(ValidationIssueCode.duplicateEquivalentTask),
      );
      expect(
        result.issues.map((issue) => issue.code),
        contains(ValidationIssueCode.invalidActionShape),
      );
    });

    test('clarification must identify exactly one known missing slot', () {
      final missingResult = validator.validate(
        ValidatePlanRequest(
          proposal: PlannerProposal(
            schemaVersion: 1,
            action: PlannerAction.clarify,
            clarificationSlot: 'date',
          ),
          turn: turn,
          catalog: catalog,
          inputs: planningInputs(datePresent: false),
        ),
      );
      final presentResult = validator.validate(
        ValidatePlanRequest(
          proposal: PlannerProposal(
            schemaVersion: 1,
            action: PlannerAction.clarify,
            clarificationSlot: 'crop',
          ),
          turn: turn,
          catalog: catalog,
          inputs: planningInputs(),
        ),
      );

      expect(missingResult.status, PlanValidationStatus.needsInput);
      expect(presentResult.status, PlanValidationStatus.invalid);
    });

    test('rejects an unsupported schema version', () {
      final result = validator.validate(
        ValidatePlanRequest(
          proposal: _weatherProposal(version: 2),
          turn: turn,
          catalog: catalog,
          inputs: planningInputs(),
        ),
      );

      expect(result.status, PlanValidationStatus.invalid);
      expect(
        result.issues.map((issue) => issue.code),
        contains(ValidationIssueCode.unsupportedVersion),
      );
    });
  });
}

PlannerProposal _weatherProposal({int version = 1}) => PlannerProposal(
  schemaVersion: version,
  action: PlannerAction.dispatch,
  tasks: [
    ProposedTask(
      id: 'weather',
      operationId: const OperationId('weather.forecast'),
      inputs: {
        'date': InputBinding(
          sourceKind: InputSourceKind.turnInput,
          sourceId: 'date',
          valueType: const ValueType('Date'),
        ),
      },
    ),
  ],
);
